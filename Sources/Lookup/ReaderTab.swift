import AppKit
import PDFKit

/// One open PDF. Only recently used tabs keep a page view (and its rendered pages) in memory;
/// the others rebuild theirs on demand and return to the same spot.
@MainActor
final class ReaderTab {
    /// The file. It changes only when a PDF in a temporary folder is kept with Save a Copy (`moveFile`).
    private(set) var url: URL
    /// The PDF the file holds. For a scanned book whose text Lookup has read, this is the original (the scan): its
    /// structure (contents, page labels) and the keys of its bookmarks and highlights come from it.
    private(set) var source: PDFDocument
    /// What's displayed: `source`, or a scanned book's text copy (`OCRCopy`), which draws the scan under its text.
    private(set) var document: PDFDocument
    /// Whether the tab shows a scanned book's text copy.
    var isRecognized: Bool { document !== source }
    /// Whether most of the file's pages have no text (then Read Text is offered). Worked out once, when first asked.
    private(set) lazy var isMostlyScanned = ScannedPDF.isMostlyScanned(source)
    private(set) var pdfView: ReaderView?
    /// Where to put the page when the view is (re)made: kept while the tab is unloaded, or given when a
    /// closed tab or a session is reopened.
    private var savedPosition: ReadingPosition?
    /// Back / forward after jumps (⌘[ / ⌘]). Kept here, so it survives the view being unloaded.
    var history = NavigationHistory()
    /// The table of contents and how the panel left it. Made the first time the panel shows this tab.
    var contents: ContentsState {
        if let contentsState { return contentsState }
        let made = ContentsState(document: source, url: url)
        contentsState = made
        return made
    }
    private var contentsState: ContentsState?
    /// When this tab was last used, across all windows (larger = more recent). Orders the ⌘K results.
    var lastUsed: UInt64 = 0
    /// What the find bar last looked for in this tab; ⌘F brings it back.
    var findQuery = ""
    /// Every page's plain text, for the find bar. Read the first time this tab is searched.
    private(set) lazy var pageText = PageText(url: document.documentURL ?? url, document: document)

    var title: String { url.deletingPathExtension().lastPathComponent }

    /// `document`: what to display (a text copy brings its original along as `source`).
    init(url: URL, document: PDFDocument, position: ReadingPosition? = nil) {
        self.url = url
        self.source = document.structure
        self.document = document
        savedPosition = position
    }

    /// Displays `newDocument` instead (the text copy once read, or the original again): a loaded view is let go and
    /// remade by whoever shows the tab, at the same spot. Find reads the new document's text.
    func useDocument(_ newDocument: PDFDocument) {
        guard newDocument !== document, newDocument.structure === source else { return }
        unloadView()
        document = newDocument
        pageText = PageText(url: newDocument.documentURL ?? url, document: newDocument)
    }

    /// Reads `newURL` instead (a kept copy of the same PDF: Save a Copy of a file in a temporary folder), showing
    /// `newDocument` (opened from it, or its text copy). A loaded view is let go and remade by whoever shows the tab,
    /// at the same spot; history, find query and the rest stay, as the pages are the same.
    func moveFile(to newURL: URL, document newDocument: PDFDocument) {
        unloadView()
        url = newURL
        source = newDocument.structure
        document = newDocument
        contentsState = nil
        pageText = PageText(url: newDocument.documentURL ?? newURL, document: newDocument)
    }

    /// Where the reader is in this tab, loaded or not.
    var position: ReadingPosition? { pdfView?.readingPosition ?? savedPosition }

    /// The tab as it's saved with a session or a closed window.
    var saved: SavedTab {
        SavedTab(path: url.path, position: position, bookmark: try? url.bookmarkData(), pageCount: source.pageCount)
    }

    /// The tab's page view, created if it was unloaded.
    func loadView() -> ReaderView {
        if let pdfView { return pdfView }
        let view = ReaderView()
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.autoScales = true
        view.backgroundColor = Theme.content
        view.document = document
        view.onJump = { [weak self] from in self?.history.recordJump(from: from) }
        pdfView = view
        return view
    }

    /// Puts an unloaded tab back where the reader was. Call once the view has its frame.
    func restorePositionIfNeeded() {
        guard let view = pdfView, let saved = savedPosition else { return }
        savedPosition = nil
        view.go(to: saved, applyingScale: true)
    }

    /// Frees the page view and its rendered pages, remembering the reading position.
    func unloadView() {
        guard let view = pdfView else { return }
        if let position = view.readingPosition { savedPosition = position }
        view.removeFromSuperview()
        view.document = nil
        pdfView = nil
    }
}
