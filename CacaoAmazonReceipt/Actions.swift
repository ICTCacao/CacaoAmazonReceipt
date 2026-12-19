import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// メニューとボタンの両方から呼ぶ操作
@MainActor
enum Actions {
    static let requestURL = URL(string: "https://www.amazon.co.jp/hz/privacy-central/data-requests/preview.html")!

    static func orderURL(_ id: String) -> URL? {
        if id.hasPrefix("D") {
            return URL(string: "https://www.amazon.co.jp/gp/digital/your-account/order-summary.html?orderID=\(id)")
        }
        return URL(string: "https://www.amazon.co.jp/gp/your-account/order-details?orderID=\(id)")
    }

    static func receiptURL(_ id: String) -> URL? {
        if id.hasPrefix("D") {
            return URL(string: "https://www.amazon.co.jp/gp/digital/your-account/order-summary.html?orderID=\(id)&print=1")
        }
        return URL(string: "https://www.amazon.co.jp/gp/css/summary/print.html?orderID=\(id)")
    }

    // ② 読み込む
    static func chooseAndImport(_ store: Store) {
        let panel = NSOpenPanel()
        panel.title = "Amazon のデータ（Your Orders.zip）を選ぶ"
        panel.message = "ダウンロードした zip（いくつでも）か、展開したフォルダを選んでください。"
        panel.prompt = "読み込む"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.zip, .folder]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importURLs(panel.urls, store)
    }

    static func importURLs(_ urls: [URL], _ store: Store) {
        let usable = urls.filter { $0.hasDirectoryPath || $0.pathExtension.lowercased() == "zip" }
        guard !usable.isEmpty else {
            store.message = .init(title: "読み込めないファイルです", text: "Amazon からダウンロードした zip（Your Orders.zip）か、それを展開したフォルダを入れてください。")
            return
        }
        Task {
            do {
                let r = try await store.importItems(usable)
                let years = r.years.map { $0 + "年" }.joined(separator: "・")
                var text = "PDF を \(r.found) 件見つけ、新しい書類 \(r.added) 件を取り込みました。"
                if r.found > r.added { text += "\n（\(r.found - r.added) 件は前に取り込んだものと同じでした）" }
                if r.orders > 0 { text += "\n注文の一覧（CSV）から \(r.orders) 件の注文を読みました。" }
                if !years.isEmpty { text += "\n新しく入った年: \(years)" }
                if let y = r.years.first, r.added > 0, !store.years.contains(store.year) || store.year.isEmpty { store.year = y }
                store.fixYear()
                store.message = .init(title: "読み込みました", text: text)
            } catch {
                let e = error as? LocalizedError
                store.message = .init(title: e?.errorDescription ?? error.localizedDescription,
                                      text: e?.recoverySuggestion ?? "")
            }
        }
    }

    // ④ PDF を作る
    static func makePDF(_ store: Store) {
        let year = store.year
        let docs = store.checkedDocs(year: year)
        guard !docs.isEmpty else {
            store.message = .init(title: "書類が選ばれていません", text: "一覧で、PDF に入れる書類にチェックを付けてください。")
            return
        }
        let panel = NSSavePanel()
        panel.title = "\(year)年の領収書 PDF を保存"
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "amazon\(year)PDF.pdf"
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        let check = NSButton(checkboxWithTitle: "一覧の CSV も一緒に保存する（PDF と同じ名前＋「一覧」）", target: nil, action: nil)
        check.state = UserDefaults.standard.object(forKey: "withCSV") as? Bool ?? true ? .on : .off
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 36))
        check.frame = NSRect(x: 16, y: 8, width: 440, height: 20)
        box.addSubview(check)
        panel.accessoryView = box
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let withCSV = check.state == .on
        UserDefaults.standard.set(withCSV, forKey: "withCSV")
        Task {
            do {
                let r = try await store.makePDF(year: year, to: url, withCSV: withCSV)
                let sum = docs.reduce(0) { $0 + $1.signedAmount }
                store.message = .init(title: "PDF を作りました",
                                      text: "\(url.lastPathComponent)\n書類 \(r.docs) 件・\(r.pages) ページ・合計 \(yen(sum))（注文日の順）",
                                      reveal: url)
            } catch {
                store.message = .init(title: "PDF を作れませんでした", text: error.localizedDescription)
            }
        }
    }

    /// チェックを外す。同じ内容の書類がほかにもチェックされていれば、まとめて外すかを聞く
    static func uncheck(_ ids: [String], _ store: Store) {
        let docIDs = ids.filter { store.catalog.docs[$0]?.checked == true }
        guard !docIDs.isEmpty else { return }
        let others = store.sameContentChecked(as: docIDs)
        if others.isEmpty {
            store.setChecked(docIDs, false)
            return
        }
        let names = Array(Set(docIDs.compactMap { store.catalog.docs[$0] }.map(store.displayItems)).filter { !$0.isEmpty }).sorted()
        let shown = names.prefix(3).map { "「\(String($0.prefix(40)))」" }.joined(separator: "\n")
            + (names.count > 3 ? "\nほか \(names.count - 3) 種類" : "")
        let byYear = Dictionary(grouping: others, by: \.year).sorted { $0.key > $1.key }
            .map { "\($0.key)年 \($0.value.count) 件" }.joined(separator: "・")
        let a = NSAlert()
        a.messageText = "同じ内容の書類が、ほかに \(others.count) 件チェックされています"
        a.informativeText = "\(shown)\n\n（\(byYear)）\nこれらのチェックもすべて外しますか？"
        a.addButton(withTitle: "すべて外す")
        a.addButton(withTitle: "これだけ外す")
        a.addButton(withTitle: "やめる")
        switch a.runModal() {
        case .alertFirstButtonReturn: store.setChecked(docIDs + others.map(\.id), false)
        case .alertSecondButtonReturn: store.setChecked(docIDs, false)
        default: break
        }
    }

    static func confirmErase(_ store: Store) {
        let a = NSAlert()
        a.messageText = "取り込んだデータをすべて消しますか？"
        a.informativeText = "このアプリに取り込んだ PDF と、チェックの状態が消えます。作った PDF や、ダウンロードした zip は消えません。"
        a.addButton(withTitle: "消す")
        a.addButton(withTitle: "やめる")
        a.buttons.first?.hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn { store.eraseAll() }
    }
}
