import Foundation
import PDFKit
import CryptoKit
import AppKit

/// 取り込んだ書類と注文を持ち、~/Library/Application Support/CacaoAmazonReceipt/ に保存する。
///   pdf/<SHA-256>.pdf … 取り込んだ請求書 PDF（元の zip を消しても残る）
///   catalog.json      … 読み取った項目とチェックの状態
@MainActor
final class Store: ObservableObject {
    @Published private(set) var catalog = Catalog()
    @Published var busy: String? = nil
    @Published var progress: Double = 0
    /// 選んでいる年（次に開いたときも同じ年）
    @Published var year: String = UserDefaults.standard.string(forKey: "year") ?? "" {
        didSet { UserDefaults.standard.set(year, forKey: "year") }
    }
    @Published var showGuide = false
    @Published var message: Message? = nil

    struct Message: Identifiable {
        let id = UUID()
        var title: String
        var text: String
        var reveal: URL? = nil
    }

    let baseDir: URL
    var pdfDir: URL { baseDir.appendingPathComponent("pdf", isDirectory: true) }
    var catalogURL: URL { baseDir.appendingPathComponent("catalog.json") }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        baseDir = support.appendingPathComponent("CacaoAmazonReceipt", isDirectory: true)
        try? FileManager.default.createDirectory(at: pdfDir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: catalogURL),
           let c = try? JSONDecoder.iso.decode(Catalog.self, from: data) {
            catalog = c
        }
        fixYear()
    }

    /// 選んでいる年が無ければ、いちばん新しい年にする
    func fixYear() {
        if !years.contains(year) { year = years.first ?? "" }
    }

    var isEmpty: Bool { catalog.docs.isEmpty }

    /// 書類のある年（新しい順）
    var years: [String] {
        Set(catalog.docs.values.map(\.year)).filter { !$0.isEmpty }.sorted(by: >)
    }

    func pdfURL(_ id: String) -> URL { pdfDir.appendingPathComponent(id + ".pdf") }

    // MARK: - 一覧

    func rows(year: String, includeMissing: Bool) -> [Row] {
        let docs = catalog.docs.values.filter { $0.year == year }
        var rows = docs.map { d -> Row in
            let names = catalog.orders[d.orderID]?.names ?? []
            return Row(id: d.id, date: d.date, kind: d.kind, issuer: d.issuer,
                       items: d.items.isEmpty ? names.joined(separator: " / ") : d.items,
                       amount: d.signedAmount, orderID: d.orderID, pages: d.pages,
                       checked: d.checked, hasPDF: true, isRefund: d.isRefund)
        }
        if includeMissing {
            let withPDF = Set(catalog.docs.values.map(\.orderID))
            for o in catalog.orders.values where o.date.hasPrefix(year) && !o.digital
                && !withPDF.contains(o.id) && o.status != "Cancelled" && (o.total ?? 0) > 0 {
                rows.append(Row(id: "order:" + o.id, date: o.date, kind: "PDF なし", issuer: "",
                                items: o.names.joined(separator: " / "), amount: o.total ?? 0,
                                orderID: o.id, pages: 0, checked: false, hasPDF: false, isRefund: false))
            }
        }
        return rows
    }

    func checkedDocs(year: String) -> [Doc] {
        catalog.docs.values.filter { $0.year == year && $0.checked }
            .sorted { ($0.date, $0.orderID, $0.invoiceNo) < ($1.date, $1.orderID, $1.invoiceNo) }
    }

    func setChecked(_ ids: [String], _ on: Bool) {
        var changed = false
        for id in ids where catalog.docs[id] != nil && catalog.docs[id]!.checked != on {
            catalog.docs[id]!.checked = on
            changed = true
        }
        if changed { save() }
    }

    /// 一覧に出す内容（PDF の商品名。なければ CSV の商品名）
    func displayItems(_ d: Doc) -> String {
        let s = d.items.isEmpty ? (catalog.orders[d.orderID]?.names.joined(separator: " / ") ?? "") : d.items
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// ids と同じ内容で、ほかにチェックが付いている書類（年をまたいで探す）
    func sameContentChecked(as ids: [String]) -> [Doc] {
        let idSet = Set(ids)
        let keys = Set(ids.compactMap { catalog.docs[$0] }.map(displayItems).filter { !$0.isEmpty })
        guard !keys.isEmpty else { return [] }
        return catalog.docs.values.filter { d in
            d.checked && !idSet.contains(d.id) && keys.contains(displayItems(d))
        }
    }

    func toggle(_ id: String) {
        guard let d = catalog.docs[id] else { return }
        setChecked([id], !d.checked)
    }

    func save() {
        let snapshot = catalog
        let url = catalogURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder.iso.encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
    }

    func eraseAll() {
        try? FileManager.default.removeItem(at: pdfDir)
        try? FileManager.default.createDirectory(at: pdfDir, withIntermediateDirectories: true)
        catalog = Catalog()
        save()
        fixYear()
    }

    // MARK: - 取り込み

    struct ImportResult {
        var found = 0
        var added = 0
        var orders = 0
        var years: [String] = []
    }

    enum ImportError: LocalizedError {
        case noInvoices
        case unzip(String)
        var errorDescription: String? {
            switch self {
            case .noInvoices:
                return "請求書の PDF が見つかりませんでした。"
            case .unzip(let name):
                return "「\(name)」を展開できませんでした。"
            }
        }
        var recoverySuggestion: String? {
            switch self {
            case .noInvoices:
                return "Amazon の「データのリクエスト」で「Your Orders」（注文）を選んでダウンロードした zip を読み込んでください。\n中の「Additional Data/Retail.TransactionalInvoicing…」というフォルダに PDF が入っています。"
            case .unzip:
                return "ダウンロードが途中で止まっていないか確かめて、もう一度ダウンロードしてください。"
            }
        }
    }

    func importItems(_ urls: [URL]) async throws -> ImportResult {
        busy = "展開しています…"
        progress = 0
        defer { busy = nil }
        let known = Set(catalog.docs.keys)
        let pdfDir = self.pdfDir
        let (docs, orders, found) = try await Task.detached(priority: .userInitiated) {
            try Importer.run(urls: urls, known: known, pdfDir: pdfDir) { msg, p in
                Task { @MainActor in self.busy = msg; self.progress = p }
            }
        }.value
        for d in docs { catalog.docs[d.id] = d }
        for o in orders {
            if var old = catalog.orders[o.id] {
                for n in o.names where !old.names.contains(n) { old.names.append(n) }
                old.total = o.total ?? old.total
                old.status = o.status
                catalog.orders[o.id] = old
            } else {
                catalog.orders[o.id] = o
            }
        }
        catalog.lastImport = Date()
        catalog.lastSource = urls.map(\.lastPathComponent).joined(separator: ", ")
        save()
        return ImportResult(found: found, added: docs.count, orders: orders.count,
                            years: Set(docs.map(\.year)).sorted(by: >))
    }

    // MARK: - PDF を作る

    func makePDF(year: String, to url: URL, withCSV: Bool) async throws -> (docs: Int, pages: Int) {
        let docs = checkedDocs(year: year)
        let files = docs.map { pdfURL($0.id) }
        busy = "PDF を作っています…"
        progress = 0
        defer { busy = nil }
        let pages = try await Task.detached(priority: .userInitiated) { () throws -> Int in
            let out = PDFDocument()
            for (i, f) in files.enumerated() {
                guard let src = PDFDocument(url: f) else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: f.path]) }
                for p in 0..<src.pageCount {
                    if let page = src.page(at: p)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
                }
                let progress = Double(i + 1) / Double(max(files.count, 1))
                Task { @MainActor in self.progress = progress }
            }
            out.documentAttributes = [
                PDFDocumentAttribute.titleAttribute: url.deletingPathExtension().lastPathComponent,
                PDFDocumentAttribute.creatorAttribute: "CacaoAmazonReceipt",
            ]
            guard out.write(to: url) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
            return out.pageCount
        }.value
        if withCSV {
            let csvURL = url.deletingLastPathComponent()
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "一覧.csv")
            try listCSV(docs).write(to: csvURL)
        }
        return (docs.count, pages)
    }

    /// PDF の並び順どおりの一覧（Excel で開けるよう BOM 付き UTF-8）
    func listCSV(_ docs: [Doc]) -> Data {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = ["No,ページ,注文日,注文番号,書類,発行者,内容,合計,請求書番号"]
        var page = 1
        for (i, d) in docs.enumerated() {
            let names = catalog.orders[d.orderID]?.names.joined(separator: " / ") ?? ""
            let items = d.items.isEmpty ? names : d.items
            lines.append([String(i + 1), String(page), d.date, d.orderID, d.kind, q(d.issuer), q(items),
                          String(d.signedAmount), d.invoiceNo].joined(separator: ","))
            page += d.pages
        }
        lines.append(",,,,,,合計,\(docs.reduce(0) { $0 + $1.signedAmount }),")
        return Data([0xEF, 0xBB, 0xBF]) + Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }
}

// MARK: - 取り込みの本体（メインスレッドの外で動く）

enum Importer {
    static func run(urls: [URL], known: Set<String>, pdfDir: URL,
                    report: @escaping @Sendable (String, Double) -> Void) throws -> ([Doc], [Order], Int) {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("CacaoAmazonReceipt-" + UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // 1. zip は展開する（zip の中の zip も 1 段まで）。フォルダはそのまま見る
        var roots: [URL] = []
        for (i, u) in urls.enumerated() {
            if u.hasDirectoryPath || (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                roots.append(u)
            } else if u.pathExtension.lowercased() == "zip" {
                let dest = work.appendingPathComponent("\(i)")
                try unzip(u, to: dest)
                for inner in files(in: dest, ext: "zip") {
                    try? unzip(inner, to: inner.deletingPathExtension())
                }
                roots.append(dest)
            }
        }

        // 2. 請求書 PDF と注文の CSV を探す
        var pdfs: [URL] = []
        var orders: [Order] = []
        for r in roots {
            pdfs += files(in: r, ext: "pdf").filter { $0.path.contains("TransactionalInvoicing") }
            for c in files(in: r, ext: "csv") {
                switch c.lastPathComponent {
                case "Order History.csv": orders += OrderCSV.physical(c)
                case "Digital Content Orders.csv": orders += OrderCSV.digital(c)
                default: break
                }
            }
        }
        guard !pdfs.isEmpty else { throw Store.ImportError.noInvoices }

        // 3. 読み取り（並列）。すでにある PDF（同じ中身）は飛ばす
        let lock = NSLock()
        var docs: [String: Doc] = [:]
        var done = 0
        let total = pdfs.count
        DispatchQueue.concurrentPerform(iterations: total) { i in
            let url = pdfs[i]
            defer {
                lock.lock(); done += 1; let d = done; lock.unlock()
                if d % 25 == 0 || d == total { report("読み取っています… \(d) / \(total)", Double(d) / Double(total)) }
            }
            guard let data = try? Data(contentsOf: url) else { return }
            let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            lock.lock(); let skip = known.contains(id) || docs[id] != nil; lock.unlock()
            if skip { return }
            guard let pdf = PDFDocument(data: data) else { return }
            let p = InvoiceParser.parse(pdf.string ?? "")
            let dest = pdfDir.appendingPathComponent(id + ".pdf")
            if !fm.fileExists(atPath: dest.path) { try? data.write(to: dest, options: .atomic) }
            let doc = Doc(id: id, kind: p.kind, issuer: p.issuer, orderID: p.orderID, date: p.date,
                          invoiceNo: p.invoiceNo, amount: p.amount, pages: pdf.pageCount, items: p.items)
            lock.lock(); docs[id] = doc; lock.unlock()
        }

        // 4. PDF から日付が読めなかったものは、CSV の注文日で補う
        let byOrder = Dictionary(orders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (k, d) in docs where d.date.isEmpty {
            if let o = byOrder[d.orderID] { docs[k]!.date = o.date }
        }
        return (Array(docs.values), orders, total)
    }

    static func unzip(_ zip: URL, to dest: URL) throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, dest.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw Store.ImportError.unzip(zip.lastPathComponent) }
    }

    static func files(in dir: URL, ext: String) -> [URL] {
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return en.compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == ext }
    }
}

extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

extension JSONDecoder {
    static let iso: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
