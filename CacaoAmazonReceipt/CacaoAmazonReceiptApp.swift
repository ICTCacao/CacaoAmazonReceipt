import SwiftUI
import AppKit

@main
struct CacaoAmazonReceiptApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        Window("CacaoAmazonReceipt", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1000, minHeight: 520)
        }
        .defaultSize(width: 1400, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("zip を読み込む…") { Actions.chooseAndImport(store) }
                    .keyboardShortcut("o")
                    .disabled(store.busy != nil)
                Button("領収書 PDF を作る…") { Actions.makePDF(store) }
                    .keyboardShortcut("s")
                    .disabled(store.busy != nil || store.checkedDocs(year: store.year).isEmpty)
                Divider()
                Button("取り込んだデータの場所を Finder で開く") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.catalogURL])
                }
                Button("取り込んだデータをすべて消す…") { Actions.confirmErase(store) }
                    .disabled(store.isEmpty || store.busy != nil)
            }
            CommandGroup(replacing: .help) {
                Button("データの取り寄せ方") { store.showGuide = true }
                    .keyboardShortcut("?")
                Button("Amazon のデータのリクエストを開く") { NSWorkspace.shared.open(Actions.requestURL) }
            }
        }
    }
}
