import AppKit
import PDFKit

// Find in the PDF (⌘F): a small bar over the page's top-right corner. Typing searches the whole PDF,
// every match on the pages in view is highlighted, and Return / ⌘G walk through them.
//
// Searching doesn't use PDFKit's own find: that makes the document build a text layout for every page
// (~300 MB for a 500-page book) and keeps it until the tab closes. Instead `PageText` reads each page's
// plain text once, in the background, from a throwaway copy of the file (reopened every 20 pages, so it
// never holds more than ~20 MB), and `FindMatcher` searches that text, which takes milliseconds. A match
// becomes a `PDFSelection` on the real page only when it's on screen.

// MARK: - Matching

/// One match: which page (0-based), and where in that page's text (`PDFPage.string`, UTF-16).
struct FindMatch: Equatable, Sendable {
    let page: Int
    let range: NSRange
}

/// Finds a query in page text. Case and accents are ignored, and the space between two words of the
/// query matches any run of spaces and line breaks (or none), so a phrase still matches where the PDF
/// breaks it across two lines.
enum FindMatcher {
    /// The query's words; no words means nothing to look for.
    static func words(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Non-overlapping matches of `words` in `text`, in order.
    static func ranges(of words: [String], in text: String) -> [NSRange] {
        guard let first = words.first, !text.isEmpty else { return [] }
        let text = text as NSString
        let length = text.length
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var found: [NSRange] = []
        var location = 0
        while location < length {
            let start = text.range(of: first, options: options, range: NSRange(location: location, length: length - location))
            guard start.location != NSNotFound, start.length > 0 else { break }
            var end = NSMaxRange(start)
            var matched = true
            for word in words.dropFirst() {
                while end < length, isSpace(text.character(at: end)) { end += 1 }
                let next = text.range(of: word, options: options.union(.anchored),
                                      range: NSRange(location: end, length: length - end))
                guard next.location != NSNotFound else { matched = false; break }
                end = NSMaxRange(next)
            }
            if matched {
                found.append(NSRange(location: start.location, length: end - start.location))
                location = end
            } else {
                location = NSMaxRange(text.rangeOfComposedCharacterSequence(at: start.location))
            }
        }
        return found
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isWhitespace
    }

    /// Index of the first match on `page` or later (`matches.count` if none), for matches in page order.
    static func firstIndex(onOrAfter page: Int, in matches: [FindMatch]) -> Int {
        var low = 0, high = matches.count
        while low < high {
            let mid = (low + high) / 2
            if matches[mid].page < page { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// What the bar shows after the field: "3 of 27", "No matches", or nothing for an empty query.
    /// While pages are still being read, the count ends in "…".
    static func countText(current: Int?, total: Int, finished: Bool, hasQuery: Bool) -> String {
        guard hasQuery else { return "" }
        if total == 0 { return finished ? "No matches" : "Searching…" }
        let position = current.map { "\($0 + 1) of \(total)" } ?? "\(total)"
        return finished ? position : position + "…"
    }
}

// MARK: - Page text

/// The plain text of every page of one PDF, read in the background the first time it's needed and then
/// kept with the tab (about 1 byte per character: a few MB for a long book).
@MainActor
final class PageText {
    /// Text of the pages read so far, from the first page on.
    private(set) var pages: [String] = []
    let pageCount: Int
    var isComplete: Bool { pages.count >= pageCount }
    /// Called on the main thread as each batch of pages arrives.
    var onPagesAdded: (() -> Void)?

    private let url: URL
    private weak var document: PDFDocument?
    private var started = false

    init(url: URL, document: PDFDocument) {
        self.url = url
        self.document = document
        pageCount = document.pageCount
    }

    /// Starts reading (once). Pages arrive in order, in batches.
    func load() {
        guard !started, !isComplete else { return }
        started = true
        let url = url, count = pageCount
        let owner = WeakPageText(value: self)   // the tab closing stops the reading
        DispatchQueue.global(qos: .userInitiated).async {
            // A copy of the file, so the tab's own document doesn't build and keep a text layout for
            // every page. Reopened every `reopenEvery` pages: dropping it frees the layouts built so far.
            let reopenEvery = 20, batchSize = 10
            var copy: PDFDocument?
            var batch: [String] = []
            func send(_ texts: [String]) {
                DispatchQueue.main.async { MainActor.assumeIsolated { owner.value?.append(texts) } }
            }
            for index in 0..<count {
                if index % reopenEvery == 0 {
                    copy = nil
                    guard owner.value != nil else { return }   // the tab closed
                    copy = PDFDocument(url: url)
                    guard let copy, copy.pageCount == count else {
                        // The file moved or changed since it was opened: read the tab's own document instead.
                        // (Nothing is waiting in `batch`: every 20th page starts a fresh batch of 10.)
                        DispatchQueue.main.async { MainActor.assumeIsolated { owner.value?.readFromDocument() } }
                        return
                    }
                }
                batch.append(autoreleasepool { copy?.page(at: index)?.string ?? "" })
                if batch.count == batchSize || index == count - 1 {
                    send(batch)
                    batch = []
                }
            }
        }
    }

    private func append(_ texts: [String]) {
        guard !texts.isEmpty, !isComplete else { return }
        pages.append(contentsOf: texts.prefix(pageCount - pages.count))
        onPagesAdded?()
    }

    /// Fallback: reads the rest from the tab's own document on the main thread, a few pages per turn.
    private func readFromDocument() {
        guard !isComplete else { return }
        guard let document else {
            append(Array(repeating: "", count: pageCount - pages.count))   // nothing left to read
            return
        }
        let start = pages.count, end = min(pageCount, start + 5)
        append((start..<end).map { document.page(at: $0)?.string ?? "" })
        DispatchQueue.main.async { MainActor.assumeIsolated { self.readFromDocument() } }
    }
}

/// A weak reference to a `PageText` that the background reader can hold. It only checks whether the
/// object is still there; the object itself is used on the main thread.
private struct WeakPageText: @unchecked Sendable {
    weak var value: PageText?
}

// MARK: - Look

/// Tunable values for the find bar and its highlights.
enum FindLook {
    static let width: CGFloat = 340              // at most; narrower when the page is narrow
    static let height: CGFloat = 34
    static let margin: CGFloat = 12              // from the page's top and right edges
    static let cornerRadius: CGFloat = 9
    static let fontSize: CGFloat = 13
    static let countFontSize: CGFloat = 12
    static let iconSize: CGFloat = 12
    static let buttonSize: CGFloat = 24

    /// Every match on the pages in view, and the current one.
    static let matchColor = NSColor(srgbRed: 1, green: 0.86, blue: 0.2, alpha: 0.45)
    static let currentColor = NSColor(srgbRed: 1, green: 0.55, blue: 0, alpha: 0.75)
}

extension FindLook {
    /// How much a legacy (always shown) scroll bar takes at the page's right edge; 0 with overlay scroll bars.
    @MainActor static var legacyScrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
}

extension NSView {
    /// Fades to `alpha` over `duration`: at once with Reduce Motion, or when not `animated`.
    @MainActor func fade(to alpha: CGFloat, duration: TimeInterval, animated: Bool = true) {
        let animate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? duration : 0
            animator().alphaValue = alpha
        }
    }

    /// The find bar's look, shared by the panels over the page (find bar, page box, title banner, link preview, note
    /// box and bubble, colour palette, reading progress): its background, rounded corners, border and shadow.
    @MainActor func usePanelLook() {
        wantsLayer = true
        layer?.backgroundColor = Theme.searchPanel.cgColor
        layer?.cornerRadius = FindLook.cornerRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.panelBorder.cgColor
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        self.shadow = shadow
    }
}

// MARK: - Bar

/// The find bar: magnifier, field, "3 of 27", previous / next, close.
@MainActor
final class FindBarView: NSView {
    let field = NSTextField()
    let countLabel = NSTextField(labelWithString: "")
    /// "Read Text", offered when nothing is found in a scanned PDF whose text isn't read yet.
    let offerButton = NSButton(title: "Read Text", target: nil, action: nil)
    private let magnifier = NSImageView()
    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let closeButton = NSButton()

    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onClose: (() -> Void)?
    var onOffer: (() -> Void)?
    /// The page under the bar: scrolling over the bar scrolls it.
    weak var pageView: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        usePanelLook()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Find in PDF")

        magnifier.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        magnifier.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: FindLook.iconSize, weight: .regular)
        magnifier.contentTintColor = Theme.dimText
        addSubview(magnifier)

        let font = NSFont.systemFont(ofSize: FindLook.fontSize)
        field.font = font
        field.textColor = Theme.selectedText
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.isAutomaticTextCompletionEnabled = false
        field.placeholderAttributedString = NSAttributedString(
            string: "Find in PDF", attributes: [.font: font, .foregroundColor: Theme.dimText])
        field.setAccessibilityLabel("Find in PDF")
        addSubview(field)

        countLabel.font = .monospacedDigitSystemFont(ofSize: FindLook.countFontSize, weight: .regular)
        countLabel.textColor = Theme.dimText
        countLabel.alignment = .right
        countLabel.lineBreakMode = .byClipping
        addSubview(countLabel)

        offerButton.isBordered = false
        offerButton.font = .systemFont(ofSize: FindLook.countFontSize, weight: .semibold)
        offerButton.contentTintColor = .controlAccentColor
        offerButton.refusesFirstResponder = true
        offerButton.toolTip = "Read the text of this scanned PDF, so Find and copying work"
        offerButton.target = self
        offerButton.action = #selector(offerClicked(_:))
        offerButton.isHidden = true
        addSubview(offerButton)

        for (button, symbol, label, action) in [
            (previousButton, "chevron.left", "Previous Match", #selector(previousClicked(_:))),
            (nextButton, "chevron.right", "Next Match", #selector(nextClicked(_:))),
            (closeButton, "xmark", "Close Find Bar", #selector(closeClicked(_:))),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: FindLook.iconSize, weight: .medium)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.contentTintColor = Theme.text
            button.refusesFirstResponder = true   // typing stays in the field
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            addSubview(button)
        }

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Sets "3 of 27" (or "No matches"); the previous / next buttons work only with matches.
    func setCount(_ text: String, hasMatches: Bool, offersReading: Bool = false) {
        countLabel.stringValue = text
        previousButton.isEnabled = hasMatches
        nextButton.isEnabled = hasMatches
        offerButton.isHidden = !offersReading
        layoutParts()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutParts()
    }

    private func layoutParts() {
        let width = bounds.width, height = bounds.height
        let button = FindLook.buttonSize
        let buttonY = ((height - button) / 2).rounded()
        var x = width - 5 - button
        closeButton.frame = NSRect(x: x, y: buttonY, width: button, height: button)
        x -= button + 4
        nextButton.frame = NSRect(x: x, y: buttonY, width: button, height: button)
        x -= button
        previousButton.frame = NSRect(x: x, y: buttonY, width: button, height: button)

        if !offerButton.isHidden {
            let size = offerButton.intrinsicContentSize
            x -= 4 + ceil(size.width)
            offerButton.frame = NSRect(x: x, y: ((height - size.height) / 2).rounded(), width: ceil(size.width), height: size.height)
        }
        let countHeight = countLabel.intrinsicContentSize.height
        let countWidth = countLabel.stringValue.isEmpty ? 0 : ceil(countLabel.intrinsicContentSize.width) + 2
        let countX = x - 6 - countWidth
        countLabel.frame = NSRect(x: countX, y: ((height - countHeight) / 2).rounded(), width: countWidth, height: countHeight)

        let iconBox = FindLook.iconSize + 4
        magnifier.frame = NSRect(x: 10, y: ((height - iconBox) / 2).rounded(), width: iconBox, height: iconBox)
        let fieldX = 10 + iconBox + 6
        let fieldHeight = field.intrinsicContentSize.height
        field.frame = NSRect(x: fieldX, y: ((height - fieldHeight) / 2).rounded(),
                             width: max(0, countX - 8 - fieldX), height: fieldHeight)
    }

    @objc private func previousClicked(_ sender: Any?) { onPrevious?() }
    @objc private func nextClicked(_ sender: Any?) { onNext?() }
    @objc private func closeClicked(_ sender: Any?) { onClose?() }
    @objc private func offerClicked(_ sender: Any?) { onOffer?() }

    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) {}   // a click on the bar doesn't reach the page
    override func scrollWheel(with event: NSEvent) {
        // The page's own scroll view (a PDFView keeps it inside and never handles scrolling itself).
        if let scroller = (pageView as? PDFView)?.documentView?.enclosingScrollView {
            scroller.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Controller

/// Runs the find bar for one reader window: searches the selected tab and highlights what it finds.
/// The bar shows one tab at a time; each tab remembers its last query (`ReaderTab.findQuery`).
@MainActor
final class FindController: NSObject, NSTextFieldDelegate {
    let bar = FindBarView()
    /// The tab being searched while the bar is open.
    private(set) weak var tab: ReaderTab?
    private weak var pdfView: PDFView?
    private let host: ReaderContentView

    private var words: [String] = []
    /// Matches found so far, in page order, and which one is current.
    private(set) var matches: [FindMatch] = []
    private(set) var current: Int?
    /// How many pages of text the current query has been searched in.
    private var searchedPages = 0
    /// The first match on this page or later becomes current when a search starts.
    private var startPage = 0
    /// What the highlights on screen show: the pages in view and the current match then.
    private var highlighted: (pages: ClosedRange<Int>, current: Int?)?

    var isOpen: Bool { tab != nil }
    /// Whether a search's first match is scrolled to (not when the bar comes back after a document switch).
    private var revealsFirstMatch = true
    private var keepsPlace = false

    init(host: ReaderContentView) {
        self.host = host
        super.init()
        bar.field.delegate = self
        bar.onNext = { [weak self] in self?.step(by: 1) }
        bar.onPrevious = { [weak self] in self?.step(by: -1) }
        bar.onClose = { [weak self] in self?.close(restoreFocus: true) }
        bar.onOffer = { [weak bar] in NSApp.sendAction(#selector(ReaderWindowController.readText(_:)), to: nil, from: bar) }
    }

    /// Shows the bar over `tab`'s page with its last query, and searches it. With `focus`, the cursor
    /// goes to the field with the text selected, ready to type over.
    /// `keepingPlace`: the page doesn't move to the first match (the bar coming back after the tab switched documents).
    func open(_ tab: ReaderTab, focus: Bool, keepingPlace: Bool = false) {
        guard let view = tab.pdfView else { return }
        if self.tab !== tab {
            keepsPlace = keepingPlace
            close(restoreFocus: false)
            self.tab = tab
            pdfView = view
            bar.pageView = view
            host.findBar = bar
            // Scrolling, zooming and resizing all move the clip view's bounds.
            if let clip = view.clipView {
                NotificationCenter.default.addObserver(self, selector: #selector(pageMoved(_:)),
                                                       name: NSView.boundsDidChangeNotification, object: clip)
            }
            tab.pageText.onPagesAdded = { [weak self] in self?.pagesAdded() }
            bar.field.stringValue = tab.findQuery
            search()
        }
        if focus {
            bar.window?.makeFirstResponder(bar.field)
            (bar.field.currentEditor() as? NSTextView)?.inlinePredictionType = .no
            bar.field.currentEditor()?.selectAll(nil)
        }
    }

    /// Takes the bar away and clears the highlights. With `restoreFocus`, keys go back to the page.
    func close(restoreFocus: Bool) {
        guard let tab else { return }
        let fieldHadFocus = bar.field.currentEditor() != nil
        tab.pageText.onPagesAdded = nil
        if let pdfView {
            if let clip = pdfView.clipView {
                NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
            }
            pdfView.highlightedSelections = nil
            if restoreFocus || fieldHadFocus { pdfView.window?.makeFirstResponder(pdfView) }
        }
        self.tab = nil
        pdfView = nil
        bar.pageView = nil
        host.findBar = nil
        words = []
        matches = []
        current = nil
        highlighted = nil
    }

    /// Puts `text` in the field (⌘E) and searches for it.
    func setQuery(_ text: String) {
        bar.field.stringValue = text
        queryChanged()
    }

    /// Next (1) or previous (-1) match, wrapping around the ends.
    func step(by delta: Int) {
        guard !matches.isEmpty else {
            if !words.isEmpty, tab?.pageText.isComplete == true { NSSound.beep() }
            return
        }
        let count = matches.count
        if let current {
            self.current = ((current + delta) % count + count) % count
        } else {
            // Nothing current yet (pages still being read): start from where the reader is.
            let next = FindMatcher.firstIndex(onOrAfter: startPage, in: matches)
            self.current = delta > 0 ? (next < count ? next : 0) : (next > 0 ? next - 1 : count - 1)
        }
        revealCurrent()
        updateCount()
    }

    // MARK: Searching

    private func queryChanged() {
        tab?.findQuery = bar.field.stringValue
        search()
    }

    /// Searches from scratch: the text read so far now, the rest as it arrives.
    private func search() {
        guard let tab else { return }
        revealsFirstMatch = !keepsPlace
        keepsPlace = false
        words = FindMatcher.words(bar.field.stringValue)
        matches = []
        current = nil
        searchedPages = 0
        startPage = currentPageIndex()
        updateHighlights(force: true)   // clears the last query's
        if !words.isEmpty {
            tab.pageText.load()
            searchNewPages()
        } else {
            updateCount()
        }
    }

    private func pagesAdded() {
        guard !words.isEmpty else { return }
        searchNewPages()
    }

    private func searchNewPages() {
        guard let text = tab?.pageText else { return }
        let pages = text.pages
        let firstNew = matches.count
        while searchedPages < pages.count {
            for range in FindMatcher.ranges(of: words, in: pages[searchedPages]) {
                matches.append(FindMatch(page: searchedPages, range: range))
            }
            searchedPages += 1
        }
        if current == nil {
            // The first match from the reader's page on; once every page is read, wrap to the first.
            let index = FindMatcher.firstIndex(onOrAfter: startPage, in: matches)
            if index < matches.count {
                current = index
            } else if text.isComplete, !matches.isEmpty {
                current = 0
            }
            if current != nil, revealsFirstMatch { revealCurrent() }
        }
        // Redraw the highlights only if some of the new matches are on screen.
        if let shown = visiblePages(), matches[firstNew...].contains(where: { shown.contains($0.page) }) {
            updateHighlights(force: true)
        }
        updateCount()
    }

    private func updateCount() {
        let finished = tab?.pageText.isComplete ?? true
        if let tab, matches.isEmpty, let progress = OCRReader.shared.progress(for: tab.url) {
            // A scanned PDF whose text is being read: nothing to find yet.
            bar.setCount("Reading \(progress.done)/\(progress.total)", hasMatches: false)
            return
        }
        // Nothing found in a scanned PDF whose text isn't read: offer to read it.
        let offers = finished && matches.isEmpty && !words.isEmpty && tab.map {
            !$0.isRecognized && $0.isMostlyScanned && !OCRReader.shared.isWaiting($0.url)
        } == true
        bar.setCount(offers ? "No text ·" : FindMatcher.countText(current: current, total: matches.count, finished: finished,
                                                                  hasQuery: !words.isEmpty),
                     hasMatches: !matches.isEmpty, offersReading: offers)
    }

    /// Shows the count again (a scanned PDF's reading moved on, or ended).
    func refreshCount() { if tab != nil { updateCount() } }

    private func currentPageIndex() -> Int {
        guard let view = pdfView, let page = view.currentPage, let document = view.document else { return 0 }
        return document.index(for: page)
    }

    // MARK: Showing matches

    /// Scrolls the current match into view (a third of the way down, clear of the bar) if it isn't
    /// comfortably visible already, and highlights it.
    private func revealCurrent() {
        defer { updateHighlights() }
        guard let current, let view = pdfView, let page = view.document?.page(at: matches[current].page),
              let selection = page.selection(for: matches[current].range) else { return }
        let box = selection.bounds(for: page)
        let shown = view.convert(box, from: page)
        let clear = view.bounds.insetBy(dx: 8, dy: FindLook.margin + FindLook.height + 8)
        guard !clear.contains(shown) else { return }
        let clearSideways = shown.minX >= clear.minX && shown.maxX <= clear.maxX
        guard page.rotation % 360 != 0 else {
            let above = view.bounds.height / 3 / max(view.scaleFactor, 0.01)
            let x = clearSideways ? kPDFDestinationUnspecifiedValue : max(0, box.minX - 20)
            view.go(to: PDFDestination(page: page, at: NSPoint(x: x, y: box.maxY + above)))
            return
        }
        // A turned page: where the view's top-left corner should go is worked out as shown, then taken to the page's
        // own space, whose axes are turned (the match a third of the way down, the view moved sideways only if needed).
        let left = clearSideways ? view.bounds.minX : shown.minX - 20
        view.go(to: PDFDestination(page: page, at: view.convert(NSPoint(x: left, y: shown.maxY + view.bounds.height / 3), to: page)))
    }

    /// The pages from the view's top edge to its bottom edge.
    private func visiblePages() -> ClosedRange<Int>? { pdfView?.pagesInView }

    /// Highlights the matches on the pages in view (only those: making a selection lays out its page's
    /// text, which is what the search avoids doing for the whole PDF). Does nothing if the pages in view
    /// and the current match are what's highlighted already, unless `force`d (the matches changed).
    private func updateHighlights(force: Bool = false) {
        guard let view = pdfView, let document = view.document else { return }
        guard !matches.isEmpty, let pages = visiblePages() else {
            highlighted = nil
            if view.highlightedSelections?.isEmpty == false { view.highlightedSelections = nil }
            return
        }
        if !force, let highlighted, highlighted.pages == pages, highlighted.current == current { return }
        highlighted = (pages, current)
        var selections: [PDFSelection] = []
        for pageIndex in pages {
            guard let page = document.page(at: pageIndex) else { continue }
            var index = FindMatcher.firstIndex(onOrAfter: pageIndex, in: matches)
            while index < matches.count, matches[index].page == pageIndex {
                if let selection = page.selection(for: matches[index].range) {
                    selection.color = index == current ? FindLook.currentColor : FindLook.matchColor
                    selections.append(selection)
                }
                index += 1
            }
        }
        view.highlightedSelections = selections
    }

    @objc private func pageMoved(_ notification: Notification) {
        updateHighlights()
    }

    // MARK: Field

    func controlTextDidChange(_ notification: Notification) {
        queryChanged()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }   // an input method is composing: let it finish
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertLineBreak(_:)):
            step(by: NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)   // ⇧Return goes back
        case #selector(NSResponder.cancelOperation(_:)):
            close(restoreFocus: true)
        default:
            return false
        }
        return true
    }
}
