import AppKit
import PDFKit

// View ▸ Page Layout: PDFKit's four display modes (the same as the page's right-click menu) and Cover Alone, for the
// tab in the half you're in. Each tab keeps its own: the layout is saved with its reading position, so it survives
// the tab being unloaded, ⇧⌘T and sessions. New tabs open in Single Page Continuous.

enum PageLayout: String, CaseIterable, Sendable {
    case singlePage, singlePageContinuous, twoPages, twoPagesContinuous

    /// What new tabs (and positions saved without a layout) use.
    static let standard = PageLayout.singlePageContinuous

    init(_ mode: PDFDisplayMode) {
        switch mode {
        case .singlePage: self = .singlePage
        case .twoUp: self = .twoPages
        case .twoUpContinuous: self = .twoPagesContinuous
        default: self = .singlePageContinuous
        }
    }

    var mode: PDFDisplayMode {
        switch self {
        case .singlePage: .singlePage
        case .singlePageContinuous: .singlePageContinuous
        case .twoPages: .twoUp
        case .twoPagesContinuous: .twoUpContinuous
        }
    }

    var title: String {
        switch self {
        case .singlePage: "Single Page"
        case .singlePageContinuous: "Single Page Continuous"
        case .twoPages: "Two Pages"
        case .twoPagesContinuous: "Two Pages Continuous"
        }
    }

    var isTwoPages: Bool { self == .twoPages || self == .twoPagesContinuous }
    /// Scrolling runs on from page to page (otherwise one page, or one spread, at a time).
    var isContinuous: Bool { self == .singlePageContinuous || self == .twoPagesContinuous }
}

extension ReaderView {
    var pageLayout: PageLayout { PageLayout(displayMode) }

    /// Another layout, staying at the same spot (a fitted page is fitted again: a spread is wider).
    func setPageLayout(_ layout: PageLayout) {
        guard layout != pageLayout else { return }
        relayOut { displayMode = layout.mode }
    }

    /// Cover Alone: with two pages, the first one on its own, so later pages pair up as in a printed book.
    func setCoverAlone(_ alone: Bool) {
        guard alone != displaysAsBook else { return }
        relayOut { displaysAsBook = alone }
    }

    private func relayOut(_ change: () -> Void) {
        let spot = readingPosition
        endLinkPreview()
        change()
        layoutDocumentView()
        if let spot { go(to: spot, applyingScale: false) }
        if fitsPage { fitPage() }
    }
}
