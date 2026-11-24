import AppKit
import PDFKit
import UniformTypeIdentifiers

/// A window showing one PDF.
@MainActor
final class ReaderWindowController: NSWindowController, NSWindowDelegate {
    let url: URL
    var onClose: (() -> Void)?

    private static let frameName = "ReaderWindow"

    init(url: URL, document: PDFDocument) {
        self.url = url

        let pdfView = ReaderView()
        pdfView.document = document
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = true

        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.setTitleWithRepresentedFilename(url.path)
        window.contentView = pdfView
        window.contentMinSize = NSSize(width: 300, height: 300)

        // Reuse the last window size/position, or pick a page-shaped default.
        if !window.setFrameUsingName(Self.frameName) {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let height = screen.height * 0.9
            window.setContentSize(NSSize(width: min(height * 0.8, screen.width * 0.9), height: height))
            window.center()
        }

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { saveFrame() }

    func windowWillClose(_ notification: Notification) {
        saveFrame()
        onClose?()
    }

    private func saveFrame() {
        window?.saveFrame(usingName: Self.frameName)
    }
}

/// PDFView that also accepts PDFs dragged onto it.
final class ReaderView: PDFView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func droppedPDFs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.pdf.identifier],
        ]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPDFs(sender).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPDFs(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedPDFs(sender)
        guard !urls.isEmpty else { return false }
        (NSApp.delegate as? AppDelegate)?.open(urls)
        return true
    }
}
