import AppKit
import PDFKit

/// 一覧で選んだ行の PDF を見せる別窓。
/// 一覧のキーボード操作（↑↓・スペース）を邪魔しないよう、出しても前に置くだけで、フォーカスは一覧に残す。
@MainActor
final class PDFPreview: NSObject, NSWindowDelegate {
    static let shared = PDFPreview()

    private var panel: NSPanel?
    private let pdfView = PDFView()
    private let note = NSTextField(labelWithString: "")
    private var currentURL: URL?

    var isVisible: Bool { panel?.isVisible == true }

    /// PDF を見せる。窓が閉じていれば開く
    func show(_ url: URL, title: String) {
        let p = panel ?? makePanel()
        p.title = title
        if url != currentURL {
            currentURL = url
            if let doc = PDFDocument(url: url) {
                pdfView.document = doc
                pdfView.isHidden = false
                note.isHidden = true
            } else {
                showNote("PDF を読めませんでした")
            }
        }
        if !p.isVisible { p.orderFront(nil) }
    }

    /// PDF のない行など。窓が開いているときだけ書き換える
    func showMessage(_ text: String, title: String) {
        guard let p = panel, p.isVisible else { return }
        p.title = title
        currentURL = nil
        showNote(text)
    }

    func close() { panel?.orderOut(nil) }

    private func showNote(_ text: String) {
        pdfView.document = nil
        pdfView.isHidden = true
        note.stringValue = text
        note.isHidden = false
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 820),
                        styleMask: [.titled, .closable, .resizable, .miniaturizable],
                        backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.minSize = NSSize(width: 320, height: 360)
        p.delegate = self

        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = .underPageBackgroundColor
        pdfView.translatesAutoresizingMaskIntoConstraints = false

        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 15)
        note.alignment = .center
        note.isHidden = true
        note.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(pdfView)
        content.addSubview(note)
        NSLayoutConstraint.activate([
            pdfView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: content.topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            note.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            note.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            note.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -40),
        ])
        p.contentView = content

        // 前に置いた場所と大きさを覚える。初めてのときは本体の窓の右に並べる
        if !p.setFrameUsingName("PDFPreview") {
            if let main = NSApp.windows.first(where: { $0 !== p && $0.isVisible && $0.canBecomeMain }),
               let screen = main.screen ?? NSScreen.main {
                let vis = screen.visibleFrame
                let h = min(vis.height - 40, 900)
                let w = min(h * 0.75, 680)
                let x = min(main.frame.maxX + 8, vis.maxX - w)
                p.setFrame(NSRect(x: x, y: vis.maxY - h - 20, width: w, height: h), display: false)
            } else {
                p.center()
            }
        }
        p.setFrameAutosaveName("PDFPreview")
        panel = p
        return p
    }

    func windowWillClose(_ notification: Notification) {
        currentURL = nil
        pdfView.document = nil
    }
}
