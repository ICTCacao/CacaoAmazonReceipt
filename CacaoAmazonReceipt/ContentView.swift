import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var selection = Set<Row.ID>()
    @State private var sortOrder = [KeyPathComparator(\Row.date)]
    @State private var search = ""
    @State private var show: Show = .all
    @AppStorage("includeMissing") private var includeMissing = true
    /// 行を選んだら、その PDF を別窓に出す
    @AppStorage("previewOnClick") private var previewOnClick = true
    @State private var dropTargeted = false
    /// チェックを切り替えた行が絞り込みで消えたときに、次に選ぶ行
    @State private var pendingNext: Row.ID?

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
                    .background { headerCheck }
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
        .onChange(of: store.year) { selection.removeAll(); pendingNext = nil }
        .onChange(of: show) { pendingNext = nil }
        .onChange(of: search) { pendingNext = nil }
        .onChange(of: selection) { if previewOnClick { updatePreview(open: true) } }
        .onChange(of: previewOnClick) { _, on in if on { updatePreview(open: true) } else { PDFPreview.shared.close() } }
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
            Toggle("選んだ行の PDF を別窓に出す", isOn: $previewOnClick)
            Spacer()
            TextField("絞り込む（商品名・発行者・注文番号）", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// 表の見出しのチェック（表示中の行をすべてチェック／すべて外す。一部だけなら「－」）
    var headerCheck: some View {
        let ids = rows.filter(\.hasPDF).map(\.id)
        let on = ids.filter { store.catalog.docs[$0]?.checked == true }.count
        let state: NSControl.StateValue = ids.isEmpty || on == 0 ? .off : (on == ids.count ? .on : .mixed)
        return HeaderCheckbox(state: state, enabled: !ids.isEmpty,
                              help: on == ids.count && !ids.isEmpty ? "表示中のチェックをすべて外す" : "表示中をすべてチェック") {
            store.setChecked(ids, on != ids.count)
        }
        .frame(width: 0, height: 0)
    }

    var table: some View {
        let rows = self.rows
        return ScrollViewReader { proxy in
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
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
            TableColumn("", value: \.checkedSort) { row in
                if row.hasPDF {
                    Toggle("", isOn: Binding(get: { row.checked }, set: { on in
                        let ids = targets(for: row.id)
                        if selection.contains(row.id) { rememberNext(ids) }
                        // 外すときは、同じ内容のほかの書類もまとめて外すか聞く（ダイアログはこの操作が終わってから出す）
                        if on { store.setChecked(ids, true) } else { DispatchQueue.main.async { Actions.uncheck(ids, store) } }
                    }))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    Image(systemName: "minus").foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .width(28)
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
            rememberNext(Array(ids))
            if allOn { DispatchQueue.main.async { Actions.uncheck(Array(ids), store) } } else { store.setChecked(Array(ids), true) }
            return .handled
        }
        // 「チェックあり」「チェックなし」で、切り替えた行が一覧から消えたら、その次の行を選ぶ
        .onChange(of: rows.map(\.id)) { _, ids in
            guard let next = pendingNext else { return }
            pendingNext = nil
            guard selection.isDisjoint(with: ids), ids.contains(next) else { return }
            selection = [next]
            proxy.scrollTo(next)
        }
        }
    }

    /// 切り替える行の次（なければ前）の行を覚えておく
    func rememberNext(_ ids: [String]) {
        let set = Set(ids)
        let r = rows
        let idx = r.indices.filter { set.contains(r[$0].id) }
        guard let lo = idx.min(), let hi = idx.max() else { pendingNext = nil; return }
        pendingNext = (r[(hi + 1)...].first { !set.contains($0.id) } ?? r[..<lo].last { !set.contains($0.id) })?.id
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
            Button("PDF を別窓で見る") { updatePreview(ids, open: true) }
            Button("PDF をプレビューで開く") { openPDFs(ids) }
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

    /// 選んだ 1 行の PDF を別窓に出す。open が false なら、窓が開いているときだけ書き換える
    func updatePreview(_ ids: Set<Row.ID>? = nil, open: Bool) {
        let ids = ids ?? selection
        guard ids.count == 1, let id = ids.first else { return }
        if let d = store.catalog.docs[id] {
            let title = "\(d.date)　\(d.kind)　\(d.issuer)　\(yen(d.signedAmount))"
            if open || PDFPreview.shared.isVisible { PDFPreview.shared.show(store.pdfURL(id), title: title) }
        } else {
            PDFPreview.shared.showMessage("この注文には PDF がありません。\n右クリックで Amazon の領収書を開けます。",
                                          title: "PDF のない注文")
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
        let total = on.reduce(0) { $0 + $1.signedAmount }
        let missing = includeMissing ? store.rows(year: store.year, includeMissing: true).filter { !$0.hasPDF }.count : 0
        return HStack(alignment: .center, spacing: 0) {
            SummaryTile(label: "\(store.year)年・チェックした合計", value: yen(total), big: true)
            SummaryTile(label: "書類", value: "\(on.count)", unit: "/ \(all.count) 件")
            SummaryTile(label: "PDF", value: "\(on.reduce(0) { $0 + $1.pages })", unit: "ページ")
            Divider().frame(height: 44).padding(.horizontal, 14)
            detailComment(on: on, missing: missing)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// 下の帯の右側: 選んだ行の詳しい内容。選んでいなければ、チェックした書類の内訳
    @ViewBuilder
    func detailComment(on: [Doc], missing: Int) -> some View {
        let picked = rows.filter { selection.contains($0.id) }
        VStack(alignment: .leading, spacing: 3) {
            if picked.count == 1, let r = picked.first {
                let d = store.catalog.docs[r.id]
                HStack(spacing: 8) {
                    Text(r.hasPDF ? r.kind : "PDF のない注文").font(.caption).bold()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .foregroundStyle(r.isRefund ? Color.red : Color.accentColor)
                    Text(r.date).monospacedDigit()
                    Text(r.issuer).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(r.amountText).font(.title3).bold().monospacedDigit()
                        .foregroundStyle(r.isRefund ? Color.red : Color.primary)
                }
                Text(r.items.isEmpty ? "（商品名を読み取れませんでした）" : r.items)
                    .lineLimit(2).textSelection(.enabled)
                Text(["注文番号 \(r.orderID)",
                      (d?.invoiceNo ?? "").isEmpty ? nil : "請求書番号 \(d!.invoiceNo)",
                      r.hasPDF ? "\(r.pages) ページ" : "右クリックで Amazon の領収書を開けます",
                      r.hasPDF ? "スペースキーでチェックを付ける／外す" : nil]
                        .compactMap { $0 }.joined(separator: "・"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled)
            } else if picked.count > 1 {
                let docs = picked.compactMap { store.catalog.docs[$0.id] }
                (Text("選んだ \(picked.count) 行").bold()
                 + Text("　合計 ") + Text(yen(docs.reduce(0) { $0 + $1.signedAmount })).bold().foregroundColor(.accentColor)
                 + Text("　うちチェックあり \(docs.filter(\.checked).count) 件"))
                    .monospacedDigit()
                Text("スペースキーでチェックを切り替えます。1 行だけ選ぶと PDF を別窓に出します。右クリックで Amazon の注文も開けます。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                let refunds = on.filter(\.isRefund)
                let byKind = Dictionary(grouping: on.filter { !$0.isRefund }, by: \.kind)
                    .sorted { $0.value.count > $1.value.count }
                    .map { "\($0.key) \($0.value.count) 件 \(yen($0.value.reduce(0) { $0 + $1.signedAmount }))" }
                Text(on.isEmpty ? "チェックした書類はまだありません。見出しのチェックで、表に出ている行をすべてチェックできます。"
                     : "内訳: " + (byKind + (refunds.isEmpty ? [] : ["返金 \(refunds.count) 件 −\(yen(refunds.reduce(0) { $0 + abs($1.amount ?? 0) }))"])).joined(separator: "・"))
                    .monospacedDigit().lineLimit(2)
                Text("行を選ぶと、ここに商品名や請求書番号を出します。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if missing > 0 {
                Text("PDF のない注文が \(missing) 件あります（灰色の行。右クリックで Amazon の領収書を開けます）")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// 下の帯の数字のかたまり（見出しは小さく、数字は大きく）
struct SummaryTile: View {
    var label: String
    var value: String
    var unit: String = ""
    var big = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: big ? 26 : 20, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(big ? Color.accentColor : Color.primary)
                if !unit.isEmpty { Text(unit).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .frame(minWidth: big ? 200 : 96, alignment: .leading)
        .padding(.trailing, 22)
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


// MARK: - 見出しのチェック
// SwiftUI の Toggle では「一部だけ」の表示ができず、Table の見出しにも部品を置けないので、
// 表の見出し（NSTableHeaderView）の中に NSButton を差し込み、チェックの列（見出しが空の列）に合わせて動かす。
struct HeaderCheckbox: NSViewRepresentable {
    var state: NSControl.StateValue
    var enabled: Bool
    var help: String
    var action: () -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { context.coordinator.attach(from: v) }
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        let c = context.coordinator
        c.action = action
        c.button.state = state
        c.button.isEnabled = enabled
        c.button.toolTip = help
        if c.table == nil { DispatchQueue.main.async { c.attach(from: v) } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    final class Coordinator: NSObject {
        var action: () -> Void
        let button: NSButton
        weak var table: NSTableView?

        init(action: @escaping () -> Void) {
            self.action = action
            button = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            super.init()
            button.allowsMixedState = true
            button.target = self
            button.action = #selector(clicked)
        }

        @objc func clicked() { action() }

        /// 同じ窓の中の表を探して、その見出しにボタンを入れる
        func attach(from v: NSView) {
            guard table == nil, let root = v.window?.contentView,
                  let t = Self.findTable(in: root), let header = t.headerView else { return }
            table = t
            header.addSubview(button)
            let nc = NotificationCenter.default
            for name in [NSTableView.columnDidResizeNotification, NSTableView.columnDidMoveNotification] {
                nc.addObserver(self, selector: #selector(place), name: name, object: t)
            }
            header.postsFrameChangedNotifications = true
            nc.addObserver(self, selector: #selector(place), name: NSView.frameDidChangeNotification, object: header)
            place()
        }

        @objc func place() {
            guard let t = table, let header = t.headerView,
                  let i = t.tableColumns.firstIndex(where: { $0.title.isEmpty }) else { return }
            let r = header.headerRect(ofColumn: i)
            let size = button.fittingSize
            button.frame = NSRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2,
                                  width: size.width, height: size.height).integral
        }

        static func findTable(in v: NSView) -> NSTableView? {
            if let t = v as? NSTableView, t.headerView != nil { return t }
            for s in v.subviews { if let t = findTable(in: s) { return t } }
            return nil
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}
