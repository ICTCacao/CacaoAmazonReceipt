import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var selection = Set<Row.ID>()
    @State private var sortOrder = [KeyPathComparator(\Row.date)]
    @State private var search = ""
    @State private var show: Show = .all
    @AppStorage("includeMissing") private var includeMissing = true
    @State private var dropTargeted = false

    enum Show: String, CaseIterable, Identifiable {
        case all = "すべて", checked = "チェックあり", unchecked = "チェックなし"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            StepBar()
                .background(Color("CacaoBar"))
            Divider()
            if store.isEmpty {
                EmptyDropView(targeted: dropTargeted)
            } else {
                filterBar
                Divider()
                table
                Divider()
                summaryBar
                    .background(Color("CacaoBar"))
            }
        }
        .background(Color("CacaoBackground"))
        .tint(.accentColor)
        .overlay {
            if dropTargeted && !store.isEmpty {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 4, dash: [10, 6]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let busy = store.busy {
                VStack(spacing: 12) {
                    ProgressView(value: store.progress)
                        .frame(width: 280)
                    Text(busy).monospacedDigit()
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Actions.importURLs(urls, store)
            return true
        } isTargeted: { dropTargeted = $0 }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            Actions.importURLs([url], store)
        }
        .sheet(isPresented: $store.showGuide) { GuideView() }
        .alert(item: $store.message) { m in
            if let url = m.reveal {
                return Alert(title: Text(m.title), message: Text(m.text),
                             primaryButton: .default(Text("Finder で表示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) },
                             secondaryButton: .cancel(Text("OK")))
            }
            return Alert(title: Text(m.title), message: Text(m.text))
        }
        .onChange(of: store.year) { selection.removeAll() }
        .disabled(store.busy != nil)
    }

    // MARK: - 一覧

    var rows: [Row] {
        var r = store.rows(year: store.year, includeMissing: includeMissing)
        switch show {
        case .all: break
        case .checked: r = r.filter(\.checked)
        case .unchecked: r = r.filter { !$0.checked }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let words = q.split(separator: " ").map(String.init)
            r = r.filter { row in
                let hay = [row.items, row.issuer, row.orderID, row.kind, row.date, row.amountText].joined(separator: " ")
                return words.allSatisfy { hay.localizedCaseInsensitiveContains($0) }
            }
        }
        return r.sorted(using: sortOrder)
    }

    var filterBar: some View {
        HStack(spacing: 12) {
            Text("③").font(.title3.bold()).foregroundStyle(Color.accentColor)
            Picker("年", selection: $store.year) {
                ForEach(store.years, id: \.self) { y in
                    let n = store.catalog.docs.values.filter { $0.year == y }
                    Text("\(y)年（\(n.count)件・チェック \(n.filter(\.checked).count)）").tag(y)
                }
            }
            .frame(width: 260)
            Picker("", selection: $show) {
                ForEach(Show.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)
            Toggle("PDF のない注文も出す", isOn: $includeMissing)
            Spacer()
            TextField("絞り込む（商品名・発行者・注文番号）", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    var table: some View {
        let rows = self.rows
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("", value: \.checkedSort) { row in
                if row.hasPDF {
                    Toggle("", isOn: Binding(get: { row.checked }, set: { on in
                        let ids = targets(for: row.id)
                        // 外すときは、同じ内容のほかの書類もまとめて外すか聞く（ダイアログはこの操作が終わってから出す）
                        if on { store.setChecked(ids, true) } else { DispatchQueue.main.async { Actions.uncheck(ids, store) } }
                    }))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                } else {
                    Image(systemName: "minus").foregroundStyle(.tertiary)
                }
            }
            .width(28)
            TableColumn("注文日", value: \.date) { row in
                Text(row.date).monospacedDigit().foregroundStyle(row.hasPDF ? .primary : .secondary)
            }
            .width(min: 84, ideal: 90, max: 110)
            TableColumn("書類", value: \.kind) { row in
                Text(row.kind)
                    .foregroundStyle(!row.hasPDF ? Color.orange : row.isRefund ? Color.red : Color.primary)
            }
            .width(min: 70, ideal: 96, max: 140)
            TableColumn("発行者", value: \.issuer) { row in
                Text(row.issuer).foregroundStyle(row.hasPDF ? .primary : .secondary).help(row.issuer)
            }
            .width(min: 80, ideal: 170)
            TableColumn("内容", value: \.items) { row in
                Text(row.items).foregroundStyle(row.hasPDF ? .primary : .secondary).help(row.items)
            }
            .width(min: 160, ideal: 460)
            TableColumn("合計", value: \.amount) { row in
                Text(row.amountText)
                    .monospacedDigit()
                    .foregroundStyle(!row.hasPDF ? Color.secondary : row.isRefund ? Color.red : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 90, max: 120)
            TableColumn("注文番号", value: \.orderID) { row in
                Text(row.orderID).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 160, max: 180)
        }
        .contextMenu(forSelectionType: Row.ID.self) { ids in
            contextMenu(ids)
        } primaryAction: { ids in
            openPDFs(ids)
        }
        .onKeyPress(.space) {
            let ids = selection.filter { store.catalog.docs[$0] != nil }
            guard !ids.isEmpty else { return .ignored }
            let allOn = ids.allSatisfy { store.catalog.docs[$0]?.checked == true }
            if allOn { DispatchQueue.main.async { Actions.uncheck(Array(ids), store) } } else { store.setChecked(Array(ids), true) }
            return .handled
        }
    }

    /// 選んでいる行のチェックを押したときは、選んでいる行すべてに効かせる
    func targets(for id: String) -> [String] {
        selection.contains(id) && selection.count > 1 ? Array(selection) : [id]
    }

    @ViewBuilder
    func contextMenu(_ ids: Set<Row.ID>) -> some View {
        let docIDs = ids.filter { store.catalog.docs[$0] != nil }
        let orderIDs = Set(ids.compactMap { id -> String? in
            store.catalog.docs[id]?.orderID ?? (id.hasPrefix("order:") ? String(id.dropFirst(6)) : nil)
        }).filter { !$0.isEmpty }
        if !docIDs.isEmpty {
            Button("チェックを付ける") { store.setChecked(Array(docIDs), true) }
            Button("チェックを外す") { Actions.uncheck(Array(docIDs), store) }
            Divider()
            Button("PDF を開く") { openPDFs(ids) }
        }
        if orderIDs.count == 1, let o = orderIDs.first {
            Divider()
            Button("Amazon で注文を開く") { if let u = Actions.orderURL(o) { NSWorkspace.shared.open(u) } }
            Button("Amazon の領収書を開く") { if let u = Actions.receiptURL(o) { NSWorkspace.shared.open(u) } }
            Button("注文番号をコピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(o, forType: .string)
            }
        }
    }

    func openPDFs(_ ids: Set<Row.ID>) {
        let urls = ids.filter { store.catalog.docs[$0] != nil }.prefix(20).map { store.pdfURL($0) }
        for u in urls { NSWorkspace.shared.open(u) }
    }

    // MARK: - 下の帯

    var summaryBar: some View {
        let all = store.catalog.docs.values.filter { $0.year == store.year }
        let on = all.filter(\.checked)
        let shown = rows.filter(\.hasPDF).map(\.id)
        let missing = includeMissing ? store.rows(year: store.year, includeMissing: true).filter { !$0.hasPDF }.count : 0
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                (Text("\(store.year)年: 書類 \(all.count) 件のうち ")
                 + Text("チェック \(on.count) 件").bold().foregroundColor(.accentColor)
                 + Text("・\(on.reduce(0) { $0 + $1.pages }) ページ・合計 ")
                 + Text(yen(on.reduce(0) { $0 + $1.signedAmount })).bold().foregroundColor(.accentColor))
                    .monospacedDigit()
                if missing > 0 {
                    Text("PDF のない注文が \(missing) 件あります（灰色の行。右クリックで Amazon の領収書を開けます）")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("表示中をすべてチェック") { store.setChecked(shown, true) }
                .disabled(shown.isEmpty)
            Button("表示中のチェックを外す") { store.setChecked(shown, false) }
                .disabled(shown.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - 上の手順の帯（① 取り寄せ方 ② 読み込む ③ 選ぶ ④ 作る）

struct StepBar: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 10) {
            stepButton("①", "データの取り寄せ方", "questionmark.circle") { store.showGuide = true }
            arrow
            stepButton("②", "zip を読み込む…", "square.and.arrow.down") { Actions.chooseAndImport(store) }
            arrow
            HStack(spacing: 6) {
                Text("③").font(.title3.bold()).foregroundStyle(Color.accentColor)
                Text("年と書類を選ぶ").foregroundStyle(store.isEmpty ? .secondary : .primary)
            }
            arrow
            let n = store.checkedDocs(year: store.year).count
            Button {
                Actions.makePDF(store)
            } label: {
                HStack(spacing: 6) {
                    Text("④").font(.title3.bold())
                    Label(store.year.isEmpty ? "領収書 PDF を作る…" : "\(store.year)年の領収書 PDF を作る…（\(n)件）", systemImage: "doc.on.doc")
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(n == 0)
            Spacer()
            if let src = store.catalog.lastSource, let d = store.catalog.lastImport {
                Text("最後の読み込み: \(d.formatted(date: .numeric, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                    .help(src)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    var arrow: some View {
        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
    }

    func stepButton(_ n: String, _ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(n).font(.title3.bold()).foregroundStyle(Color.accentColor)
                Label(title, systemImage: icon)
            }
            .padding(.horizontal, 4)
        }
        .controlSize(.large)
    }
}

// MARK: - まだ何も読み込んでいないとき

struct EmptyDropView: View {
    @EnvironmentObject var store: Store
    var targeted: Bool

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "doc.zipper")
                .font(.system(size: 64))
                .foregroundStyle(targeted ? Color.accentColor : .secondary)
            Text("Amazon からダウンロードした Your Orders.zip を、ここにドラッグしてください")
                .font(.title3)
            Text("zip はいくつでもまとめて入れられます。展開したフォルダでもかまいません。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button {
                    Actions.chooseAndImport(store)
                } label: {
                    Label("zip を選ぶ…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button {
                    store.showGuide = true
                } label: {
                    Label("zip の取り寄せ方", systemImage: "questionmark.circle")
                }
                .controlSize(.large)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.35),
                              style: StrokeStyle(lineWidth: targeted ? 4 : 2, dash: [10, 6]))
                .padding(24)
        )
    }
}
