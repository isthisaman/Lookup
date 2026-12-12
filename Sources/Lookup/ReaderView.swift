import AppKit
import PDFKit

/// PDFView that also accepts PDFs dragged onto the page, and reports jumps (a click on a link inside the
/// PDF, a table of contents entry) so ⌘[ can go back.
final class ReaderView: PDFView {
    /// PDFKit's own page analysis (a private switch, `documentAnalysisEnabled`, on by default) scans the pages in
    /// view with Vision on PDFKit's queues, looking for form fields to fill in and text in scanned pages. Lookup
    /// uses neither, and it cost dearly: with a scanned book the window froze for minutes (the main thread waited
    /// on a page the scan held), and on pages where it found "fields" it called back into this view off the main
    /// thread, which stopped the app. Off before a PDF is set, so no page is ever scanned.
    private func turnOffPageAnalysis() {
        guard responds(to: NSSelectorFromString("setDocumentAnalysisEnabled:")) else { return }
        setValue(false, forKey: "documentAnalysisEnabled")
    }

    /// Called with where the reader was when a jump moved the page.
    var onJump: ((ReadingPosition) -> Void)?
    /// Set only on the other half of a split: called when it takes keyboard focus (a click into it, or the
    /// window's scroll watcher when a scroll starts over it), which makes it the current half.
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }

    /// A destination on another document's page (contents entries and ⌘;'s chapters come from a scanned book's
    /// original, while the view shows its text copy) goes to the same page and point here: PDFKit itself goes nowhere
    /// with another document's page. (PDFKit's own link following comes through here too.)
    override func go(to destination: PDFDestination) {
        if let page = destination.page, let shown = document, let other = page.document, other !== shown {
            super.go(to: OCRCopy.moved(destination, from: other, to: shown))
        } else {
            super.go(to: destination)
        }
    }

    /// Items the window puts at the top of the page's right-click menu (Open in Split View, Open in New Window).
    var pageMenuItems: (() -> [NSMenuItem])?

    /// PDFKit's own right-click menu (look up, copy, zoom), with the highlight items for what was clicked and the
    /// window's items on top. A copy, so they're never added twice should PDFKit hand out the same menu again.
    override func menu(for event: NSEvent) -> NSMenu? {
        let pdfKitMenu = super.menu(for: event)
        let groups = [pageMenuItems?() ?? [], highlightMenuItems(for: event)].filter { !$0.isEmpty }
        guard pdfKitMenu != nil || !groups.isEmpty else { return nil }
        let menu = (pdfKitMenu?.copy() as? NSMenu) ?? NSMenu()
        Self.dropPageItems(from: menu)
        var index = 0
        for group in groups {
            for item in group { menu.insertItem(item, at: index); index += 1 }
            if menu.numberOfItems > index { menu.insertItem(.separator(), at: index); index += 1 }
        }
        return menu
    }

    /// PDFKit's page layout and next / previous page items: they're in the View menu (the owner's choice, 2026-12-12).
    static let droppedMenuActions: Set<String> = ["_setSinglePage:", "_setSinglePageScrolling:", "_setDoublePage:",
                                                  "_setDoublePageScrolling:", "goToNextPage:", "goToPreviousPage:"]

    /// Takes PDFKit's page layout and next / previous page items out of a menu, and the separators left doubled or
    /// at an end.
    static func dropPageItems(from menu: NSMenu) {
        for item in menu.items where item.action.map({ droppedMenuActions.contains(NSStringFromSelector($0)) }) == true {
            menu.removeItem(item)
        }
        var previousWasSeparator = true   // a separator at the top goes too
        for item in menu.items {
            if item.isSeparatorItem, previousWasSeparator { menu.removeItem(item); continue }
            previousWasSeparator = item.isSeparatorItem
        }
        while let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    }

    // MARK: Highlights and notes (HighlightActions.swift)

    /// The window's marker mode (set by the window on the pages it shows).
    weak var marker: MarkerMode?
    /// The note box, while one is open, and what it edits.
    var noteEditor: NoteEditorView?
    var editorSession: NoteSession?
    var noteSaveTimer: Timer?
    /// A note shown while the pointer rests on a note icon or a pencil.
    var noteBubble: NoteBubbleView?
    var hoveredNote: NoteTarget?
    var noteHoverTimer: Timer?
    /// A free note's icon or a highlight's pencil being dragged.
    var noteDrag: NoteDrag?
    /// Where the last press was (window coordinates), and where the last right-click was (view coordinates).
    var pressPoint: NSPoint?
    /// Note mode: where a plain click will put a free note, once it's clear the click isn't the first of a
    /// double-click (which selects a word).
    var pendingNotePoint: NSPoint?
    var menuPoint: NSPoint?
    /// The highlight colours these pages were last drawn in.
    var drawnPalette = HighlightColors.current

    /// Leaving the window (tab closed, unloaded, moved or switched away from): a note box saves and closes first, a
    /// page number being typed is dropped (no end-of-typing notice comes once the view is gone), and the pointer
    /// counts as off the page box (no exit comes either).
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            endNotesBeforeLeaving()
            finishPageEntry(refocus: false)
            pageBoxHovered = false
        }
        super.viewWillMove(toWindow: newWindow)
    }

    // PDFKit sets its own pointer (arrow, text I-beam, hand) on every mouse move over the page. Where a resize
    // strip lies over the page's edge, show the strip's pointer instead, so the whole strip shows it; over the
    // page box, leave the pointer to the box.
    override func mouseMoved(with event: NSEvent) {
        if let cursor = resizeCursor(for: event) { cursor.set(); linkHover(at: nil); noteHover(atView: nil); return }
        if noteHover(atView: convert(event.locationInWindow, from: nil)) {
            NSCursor.pointingHand.set()   // a click opens the note (a note icon can be dragged)
            linkHover(at: nil)
            return
        }
        if isOverLinkPreview(convert(event.locationInWindow, from: nil)) {
            NSCursor.pointingHand.set()   // a click goes there
            linkHover(at: event.locationInWindow)
            return
        }
        if isOverPageBox(event) { linkHover(at: nil); return }
        linkHover(at: event.locationInWindow)
        // Covered here (a peeking sidebar, the ⌘K backdrop): PDFKit would set its text or link pointer anyway.
        guard isPointerOnPage(event.locationInWindow) else { NSCursor.arrow.set(); return }
        super.mouseMoved(with: event)
    }

    // MARK: Link preview (LinkPreview.swift)

    /// The panel, made the first time the pointer rests on a link (and the address box, for web links).
    var linkPreview: LinkPreviewView?
    var linkAddress: LinkAddressView?
    /// The link the pointer is on (waiting out the delay, or previewed).
    var hoveredLink: LinkHover?
    /// Checks the pointer while it's on a link.
    var hoverTimer: Timer?
    /// Where the pointer is, in window coordinates (nil: the real pointer). Checks put in their own.
    var pointerLocation: (() -> NSPoint)?
    /// Where the pointer is in `window` (checks set `pointerLocation`; otherwise the real pointer).
    func pointerInWindow(_ window: NSWindow) -> NSPoint { pointerLocation?() ?? window.mouseLocationOutsideOfEventStream }
    /// Previews show only in the key window of the active app (checks' quiet windows never are).
    var linkPreviewNeedsKeyWindow = true

    override func keyDown(with event: NSEvent) {
        endLinkPreview()
        endNoteHover()
        if highlightKeyDown(event) { return }
        super.keyDown(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if let cursor = resizeCursor(for: event) { cursor.set(); return }
        if isOverLinkPreview(convert(event.locationInWindow, from: nil)) { NSCursor.pointingHand.set(); return }
        if isOverPageBox(event) { return }
        if noteSpot(atView: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set(); return }
        guard isPointerOnPage(event.locationInWindow) else { NSCursor.arrow.set(); return }   // covered (see mouseMoved)
        super.cursorUpdate(with: event)
    }

    private func isOverPageBox(_ event: NSEvent) -> Bool {
        pageBox.isShown && pageBox.frame.contains(convert(event.locationInWindow, from: nil))
    }

    // MARK: Page box ("10 / 120" at the bottom right; see PageBox.swift)

    let pageBox = PageBoxView()
    /// While a scanned book's text is being read: the progress box at the bottom left (OCRInterface.swift).
    var readingBox: OCRProgressView?
    private var pageBoxHovered = false
    private var watchedClip: NSClipView?
    private var lastScrollOrigin: NSPoint?
    /// The page area's size and the zoom at the last notice. When either changes (the view was resized for a
    /// split, the window, a sidebar; or zoomed), PDFKit re-fits the page over several steps, and that isn't
    /// the reader scrolling: movement until `refitUntil` doesn't show the box.
    private var lastClipSize: NSSize?
    private var lastScale: CGFloat?
    private var refitUntil: CFTimeInterval = 0
    /// How long the box stays after the page stops moving, and after the pointer leaves it.
    private static let pageBoxLinger: TimeInterval = 1.2
    private static let pageBoxHoverLinger: TimeInterval = 0.6

    /// After the PDF changes (or goes): forget what the page box and link preview kept about the old one. A notice,
    /// not an override of `document`: PDFKit reads `document` on its own queues, and a main-actor override stops
    /// the app there (Swift checks where it's called from). A note box has already saved and closed by then: a
    /// view's PDF changes only when its tab is unloaded, after the view has left the window (`viewWillMove`).
    @objc private func documentChanged(_ notification: Notification) {
        endLinkPreview()
        lastScrollOrigin = nil
        lastClipSize = nil
        lastScale = nil
        watchScrolling()
        refreshPageBox()
        ReferenceLinks.shared.viewMoved(self)   // Lookup's own links on the pages in view
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        endLinkPreview()
        watchScrolling()
        refreshPageBox()
        ReferenceLinks.shared.viewMoved(self)
    }

    /// PDFKit adds its own views; keep the box, and the link preview over it, on top of them.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard subview !== pageBox, subview !== linkPreview, subview !== linkAddress, subview !== noteBubble,
              subview !== noteEditor, subview !== readingBox else { return }
        if pageBox.superview === self { addSubview(pageBox) }
        if let readingBox, readingBox.superview === self { addSubview(readingBox) }
        if let linkPreview { addSubview(linkPreview) }
        if let linkAddress { addSubview(linkAddress) }
        if let noteBubble, noteBubble.superview === self { addSubview(noteBubble) }
        if let noteEditor { addSubview(noteEditor) }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placePageBox()
        placeReadingBox()
    }

    private func setUpPageBox() {
        pageBox.onCommit = { [weak self] text in self?.goToTypedPage(text) }
        pageBox.onCancel = { [weak self] in self?.finishPageEntry() }
        pageBox.onLeft = { [weak self] in self?.finishPageEntry(refocus: false) }
        pageBox.onHover = { [weak self] inside in self?.pageBoxHoverChanged(inside) }
        pageBox.onBeginEditing = { [weak self] in
            self?.showPageBox(linger: nil)
            self?.placePageBox()
        }
        addSubview(pageBox)
    }

    /// Bottom right, clear of a legacy scroll bar, like the find bar at the top right.
    private func placePageBox() {
        let scroller = FindLook.legacyScrollerWidth
        let width = min(pageBox.fittingWidth, max(0, bounds.width - 2 * FindLook.margin))
        let height = FindLook.height
        let x = bounds.maxX - scroller - FindLook.margin - width
        let y = isFlipped ? bounds.maxY - FindLook.margin - height : bounds.minY + FindLook.margin
        pageBox.frame = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    private func watchScrolling() {
        guard let clip = clipView, clip !== watchedClip else { return }
        if let watchedClip {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: watchedClip)
        }
        watchedClip = clip
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(pageScrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: clip)
    }

    /// The page moved: show the box with the page now on screen. Only scrolling and jumps count: not the
    /// first layout of a newly shown page, not PDFKit re-fitting the page after a resize or zoom, and not the
    /// sub-point nudges PDFKit makes when a view goes back on screen.
    @objc private func pageScrolled(_ notification: Notification) {
        guard let clip = watchedClip else { return }
        ReferenceLinks.shared.viewMoved(self)   // Lookup's own links follow the pages in view (any move counts)
        let origin = clip.bounds.origin, size = clip.frame.size, scale = scaleFactor
        let now = CACurrentMediaTime()
        if let lastClipSize, let lastScale, lastClipSize != size || lastScale != scale { refitUntil = now + 0.3 }
        let last = lastScrollOrigin
        lastScrollOrigin = origin
        lastClipSize = size
        lastScale = scale
        guard let last, abs(origin.x - last.x) >= 1 || abs(origin.y - last.y) >= 1 else { return }
        reportLinkJumpIfMoved()   // PDFKit following a clicked link, after the click
        endLinkPreview()   // the link moved out from under the pointer
        endNoteHover()
        placeNoteEditor()  // a note box moves with what it belongs to
        refreshPageBox()   // keep the number right either way
        if now >= refitUntil { showPageBox(linger: Self.pageBoxLinger) }
    }

    /// The page last seen by `pageChanged`.
    private var lastNoticedPage: PDFPage?

    /// In the layouts that show one page or spread at a time, turning the page can leave the scroll position where it
    /// was, so the clip view says nothing (`pageScrolled`): the page changing counts as movement too. Not a view's
    /// first page, nor while PDFKit is re-fitting the page.
    @objc private func pageChanged(_ notification: Notification) {
        ReferenceLinks.shared.viewMoved(self)
        let page = currentPage
        defer { lastNoticedPage = page }
        guard displayMode == .singlePage || displayMode == .twoUp, lastScrollOrigin != nil,
              let last = lastNoticedPage, last !== page else { return }
        reportLinkJumpIfMoved()
        endLinkPreview()
        endNoteHover()
        placeNoteEditor()
        refreshPageBox()
        if CACurrentMediaTime() >= refitUntil { showPageBox(linger: Self.pageBoxLinger) }
    }

    /// Puts the page now on screen in the box.
    func refreshPageBox() {
        guard let document, let page = currentPage else { return }
        let index = document.index(for: page)
        guard index != NSNotFound else { return }
        let text = PageNumbers.text(label: document.pageLabel(at: index), index: index, count: document.pageCount)
        pageBox.show(number: text.number, detail: text.detail)
        placePageBox()
    }

    /// Shows the box; with `linger`, it fades that long after (unless the pointer is on it or a page is
    /// being typed).
    private func showPageBox(linger: TimeInterval?) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hidePageBoxIfIdle), object: nil)
        setPageBox(shown: true)
        if let linger { perform(#selector(hidePageBoxIfIdle), with: nil, afterDelay: linger) }
    }

    @objc private func hidePageBoxIfIdle() {
        guard !pageBoxHovered, !pageBox.isEditing else { return }
        setPageBox(shown: false)
    }

    private func setPageBox(shown: Bool) {
        guard pageBox.isShown != shown else { return }
        pageBox.isShown = shown
        pageBox.fade(to: shown ? 1 : 0, duration: 0.15, animated: window != nil)
    }

    private func pageBoxHoverChanged(_ inside: Bool) {
        pageBoxHovered = inside
        if inside {
            refreshPageBox()
            showPageBox(linger: nil)
        } else if !pageBox.isEditing {
            showPageBox(linger: Self.pageBoxHoverLinger)
        }
    }

    /// ⌥⌘G: shows the box with the page number selected, ready to type the page to go to.
    func beginPageEntry() {
        refreshPageBox()
        showPageBox(linger: nil)
        pageBox.beginEditing()
        placePageBox()   // a little wider while typing
    }

    /// Return in the box: goes to the page typed (a printed page number first, else the file's own page).
    /// A jump ⌘[ can undo. A page that doesn't exist beeps and leaves the number to fix.
    func goToTypedPage(_ text: String) {
        guard let document, document.pageCount > 0 else { return }
        let labels = (0..<document.pageCount).map { document.pageLabel(at: $0) ?? "\($0 + 1)" }
        let current = currentPage.map { document.index(for: $0) } ?? 0
        guard let index = PageNumbers.page(for: text, labels: labels, current: current),
              let page = document.page(at: index) else {
            NSSound.beep()
            return
        }
        finishPageEntry()
        recordingJump { go(to: page) }
        refreshPageBox()
        showPageBox(linger: Self.pageBoxLinger)
    }

    /// Stops typing (Esc, or after going): keys go back to the page. Without `refocus`, something else took the
    /// keys (a click elsewhere, the ⌘K bar, the find bar): taking them back mid-way would undo that (in a split, it
    /// even moved the reader into this half).
    func finishPageEntry(refocus: Bool = true) {
        guard pageBox.isEditing else { return }
        pageBox.endEditing()
        if refocus { window?.makeFirstResponder(self) }
        refreshPageBox()
        if !pageBoxHovered { showPageBox(linger: Self.pageBoxHoverLinger) }
    }

    private func resizeCursor(for event: NSEvent) -> NSCursor? {
        (window?.contentView as? ReaderContentView)?.resizeCursor(atWindowPoint: event.locationInWindow)
    }

    // MARK: Copying (CopyText.swift)

    /// Where copied text goes (checks use their own pasteboard, so the owner's clipboard is left alone).
    var copyPasteboard = NSPasteboard.general

    /// ⌘C (and the page's right-click Copy): the selection as clean paragraphs, unless that's turned off.
    override func copy(_ sender: Any?) {
        guard let selection = currentSelection else { super.copy(sender); return }
        if Preferences.copiesCleanText, let text = CleanText.text(of: selection), !text.isEmpty {
            copyPasteboard.clearContents()
            copyPasteboard.setString(text, forType: .string)
            return
        }
        // PDFKit's own Copy crashes on a selection with a line that has no place on its page: such a selection is
        // copied as laid out instead, without those lines.
        guard selection.selectionsByLine().contains(where: CleanText.isUnplaced) else { super.copy(sender); return }
        copyAsLaidOut(sender)
    }

    /// Edit ▸ Copy As Laid Out (⌥⌘C): the selection as PDFKit gives it, line breaks and all.
    @objc func copyAsLaidOut(_ sender: Any?) {
        guard let selection = currentSelection, let text = CleanText.laidOutText(of: selection), !text.isEmpty else {
            NSSound.beep()
            return
        }
        copyPasteboard.clearContents()
        copyPasteboard.setString(text, forType: .string)
    }

    // MARK: Page colours (PageColors.swift)

    /// The page colours this view's pages were last drawn in (the theme, and whether figures are left alone).
    private(set) var drawnColors = PageColors.current

    /// New page colours (another theme, an edited one, figures on or off): draw the pages on screen again (pages
    /// drawn later follow by themselves).
    @objc private func settingsChanged(_ notification: Notification) {
        let newColors = PageColors.current != drawnColors
        // New highlight colours only matter to pages that have highlights.
        let newPalette = HighlightColors.current != drawnPalette && document.map(HighlightMarks.hasMarks) == true
        drawnPalette = HighlightColors.current
        guard newColors || newPalette else { return }
        drawnColors = PageColors.current
        endLinkPreview()   // drawn in the old colours
        needsDisplay = true
    }

    // MARK: Fit page (⌘0)

    /// Whether the zoom keeps the whole page in view. Set by ⌘0; while it's on, a change of the view's size
    /// (the window, a sidebar, a split) fits the page again. Any other zoom (a pinch, PDFKit's own menu) ends it.
    private(set) var fitsPage = false
    /// The zoom the page was last fitted at, to tell it apart from other zooms.
    private var fitScale: CGFloat?
    private var settingFitScale = false

    /// The page in the middle of the view.
    private var middlePage: PDFPage? { page(for: NSPoint(x: bounds.midX, y: bounds.midY), nearest: true) }

    /// ⌘0: zooms so the whole page in the middle of the view fits, and centres it.
    func fitPage() {
        guard let page = middlePage, applyFitPageScale(for: page) else { return }
        layoutDocumentView()
        center(page)
    }

    /// Sets the zoom at which `page` (with the gaps around it) fills the view's height or width, whichever comes
    /// first, and keeps fitting from now on. False if the view has no room yet.
    @discardableResult
    func applyFitPageScale(for page: PDFPage) -> Bool {
        guard let scrollView = documentView?.enclosingScrollView else { return false }
        // The visible area, less a vertical scroll bar when scroll bars are always shown.
        let area = NSScrollView.contentSize(
            forFrameSize: scrollView.frame.size, horizontalScrollerClass: nil,
            verticalScrollerClass: scrollView.hasVerticalScroller ? NSScroller.self : nil,
            borderType: scrollView.borderType, controlSize: .regular, scrollerStyle: scrollView.scrollerStyle)
        var size = page.bounds(for: displayBox).size
        if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }
        // The gaps between pages grow with the zoom, like the page. With two pages, a row is two pages, each
        // with its gaps; one page (or spread) at a time, the document is exactly what's shown.
        let gaps = displaysPageBreaks ? pageBreakMargins : NSEdgeInsetsZero
        var width = size.width + gaps.left + gaps.right, height = size.height + gaps.top + gaps.bottom
        if pageLayout == .twoPagesContinuous { width *= 2 }
        if !pageLayout.isContinuous, let document = documentView?.frame.size, document.width > 0, document.height > 0 {
            (width, height) = (document.width, document.height)
        }
        guard area.width >= 1, area.height >= 1, width > 0, height > 0 else { return false }
        settingFitScale = true
        autoScales = false
        scaleFactor = min(area.width / width, area.height / height)
        settingFitScale = false
        fitScale = scaleFactor   // as PDFKit took it (it keeps the zoom within its limits)
        fitsPage = true
        return true
    }

    /// Scrolls so `page` is in the middle of the view.
    private func center(_ page: PDFPage) {
        guard let documentView, let scrollView = documentView.enclosingScrollView else { return }
        let clip = scrollView.contentView
        let rect = documentView.convert(convert(page.bounds(for: displayBox), from: page), from: self)
        let size = clip.bounds.size
        let wanted = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Centres the page in the middle of the view if all of it is in view (not when the reader had scrolled
    /// part-way to the next page).
    func centerPageIfWhollyInView() {
        guard let page = middlePage, let clip = clipView else { return }
        let rect = convert(page.bounds(for: displayBox), from: page)
        if convert(clip.bounds, from: clip).insetBy(dx: -1, dy: -1).contains(rect) { center(page) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.size
        let page = fitsPage && newSize != old ? middlePage : nil
        if newSize != old { endLinkPreview() }
        super.setFrameSize(newSize)
        guard let page, applyFitPageScale(for: page) else { return }
        layoutDocumentView()
        center(page)
    }

    override var autoScales: Bool {
        didSet { if autoScales { fitsPage = false } }
    }

    @objc private func scaleChanged(_ notification: Notification) {
        endLinkPreview()
        guard fitsPage, !settingFitScale, let fitScale, abs(scaleFactor - fitScale) > 0.0001 else { return }
        fitsPage = false
    }
    /// A click on a link to somewhere in this PDF, until PDFKit follows it: where the reader was, the page the link
    /// goes to, where the button went down, and until when a move of the page counts as following it.
    private struct LinkClick {
        let from: ReadingPosition
        let target: Int
        let downAt: NSPoint
        let until: CFTimeInterval
    }
    private var linkClick: LinkClick?
    /// How long after a click on a link PDFKit may take to follow it.
    static let linkFollowWait: CFTimeInterval = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        turnOffPageAnalysis()
        registerForDraggedTypes([.fileURL])
        setUpPageBox()
        NotificationCenter.default.addObserver(self, selector: #selector(documentChanged(_:)), name: .PDFViewDocumentChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(scaleChanged(_:)), name: .PDFViewScaleChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: Preferences.didChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Runs `move` (which scrolls the page) and, if the page ended up somewhere else, reports a jump.
    func recordingJump(_ move: () -> Void) {
        let from = readingPosition
        move()
        if let from, let now = readingPosition, now.isFar(from: from) { onJump?(from) }
    }

    // A click on a link: PDFKit follows it itself, after the click is over, on a later turn: about 1 ms later in the
    // checks, but ~30 ms later in the owner's Lookup, past the one turn this used to wait, so the jump went
    // unrecorded and ⌘[ had nowhere to go. So: remember where the reader was, and report a jump when the page moves
    // (`pageScrolled` checks each move) to where the link goes, within `linkFollowWait`.
    override func mouseDown(with event: NSEvent) {
        endLinkPreview()
        linkClick = nil
        cancelPendingFreeNote()   // a second click: a double-click, not a note
        if highlightMouseDown(event) { return }   // a note icon or a pencil
        if let link = internalLink(at: convert(event.locationInWindow, from: nil)), let from = readingPosition,
           let document, let target = link.destination.page {
            linkClick = LinkClick(from: from, target: document.index(for: target), downAt: event.locationInWindow,
                                  until: CACurrentMediaTime() + Self.linkFollowWait)
        }
        super.mouseDown(with: event)
        reportLinkJumpIfMoved()
    }

    override func mouseDragged(with event: NSEvent) {
        if highlightMouseDragged(event) { return }   // moving a note
        dropLinkClickIfDragged(event)
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if highlightMouseUp(event) { return }
        dropLinkClickIfDragged(event)
        super.mouseUp(with: event)
        reportLinkJumpIfMoved()
        markerMouseUp(event)   // marker mode: the selection becomes a highlight
    }

    /// A drag that starts on a link selects text and follows nothing, so the page moving while it scrolls isn't a jump.
    private func dropLinkClickIfDragged(_ event: NSEvent) {
        guard let click = linkClick else { return }
        if hypot(event.locationInWindow.x - click.downAt.x, event.locationInWindow.y - click.downAt.y) > 4 { linkClick = nil }
    }

    /// After a click on a link: once the page has moved away from where the reader was and the link's page is in
    /// view, PDFKit has followed it, and that's the jump ⌘[ undoes. Nothing after `linkFollowWait`.
    func reportLinkJumpIfMoved() {
        guard let click = linkClick else { return }
        guard CACurrentMediaTime() <= click.until else { linkClick = nil; return }
        guard let now = readingPosition, now.isFar(from: click.from), pagesInView?.contains(click.target) == true else { return }
        linkClick = nil
        onJump?(click.from)
    }

    /// Whether the event is on a link to a place in this PDF (not a web link).
    func isLinkInsidePDF(at event: NSEvent) -> Bool {
        internalLink(at: convert(event.locationInWindow, from: nil)) != nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { PDFDrop.open(sender, droppedOn: self) }
}

/// Shared drag-and-drop handling: accept PDF files and open them as tabs in the drop window.
