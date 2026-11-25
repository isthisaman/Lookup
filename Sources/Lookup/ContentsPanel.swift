import AppKit
import PDFKit

/// What the contents panel keeps for one tab: the PDF's outline (its table of contents), which
/// entries are expanded and where the list was scrolled. Made the first time the panel shows the tab.
@MainActor
final class ContentsState {
    let document: PDFDocument
    /// The outline's root, or nil when the PDF has no table of contents.
    let root: PDFOutline?
    /// Expanded entries, top to bottom. Nil until the panel first shows this tab, which then
    /// follows the PDF's own "initially open" flags.
    var expanded: [PDFOutline]?
    var scrollOffset: CGFloat = 0

    /// Entries in reading order, for finding the chapter on screen. Built when first needed.
    var index: ContentsIndex {
        if let builtIndex { return builtIndex }
        let index = ContentsIndex(root: root, document: document)
        builtIndex = index
        return index
    }
    var hasIndex: Bool { builtIndex != nil }
    private var builtIndex: ContentsIndex?

    init(document: PDFDocument) {
        self.document = document
        let root = document.outlineRoot
        self.root = (root?.numberOfChildren ?? 0) > 0 ? root : nil
    }
}

/// Outline entries sorted by where they start in the document.
struct ContentsIndex {
    private struct Entry {
        let page: Int
        let y: CGFloat       // top of the entry's destination, in page space (y grows upward)
        let item: PDFOutline
    }

    private let entries: [Entry]
    var count: Int { entries.count }

    init(root: PDFOutline?, document: PDFDocument) {
        var entries: [Entry] = []
        func collect(_ parent: PDFOutline) {
            for i in 0..<parent.numberOfChildren {
                guard let item = parent.child(at: i) else { continue }
                if let destination = item.target, let page = destination.page {
                    let index = document.index(for: page)
                    if index != NSNotFound {
                        entries.append(Entry(page: index, y: destination.top(on: page), item: item))
                    }
                }
                collect(item)
            }
        }
        if let root { collect(root) }
        // By page, then top to bottom. Ties keep outline order, so the deepest of entries that
        // start at the same spot (a part and its first chapter) comes last and wins.
        self.entries = entries.enumerated().sorted { a, b in
            if a.element.page != b.element.page { return a.element.page < b.element.page }
            if a.element.y != b.element.y { return a.element.y > b.element.y }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// The entry being read at `y` on `page`: the last one that starts at or above that point.
    func entry(page: Int, y: CGFloat) -> PDFOutline? {
        var low = 0, high = entries.count
        while low < high {
            let mid = (low + high) / 2
            let entry = entries[mid]
            if entry.page < page || (entry.page == page && entry.y >= y) { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? entries[low - 1].item : nil
    }
}

extension PDFOutline {
    /// Where the entry points, whether it's stored as a destination or as a go-to action.
    var target: PDFDestination? {
        destination ?? (action as? PDFActionGoTo)?.destination
    }

    /// The label on one line: outline titles sometimes contain line breaks or runs of spaces.
    var displayLabel: String {
        (label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension PDFDestination {
    /// The destination's top edge in page space; "unspecified" means the top of the page.
    func top(on page: PDFPage) -> CGFloat {
        point.y >= kPDFDestinationUnspecifiedValue / 2 ? page.bounds(for: .cropBox).maxY : point.y
    }
}

/// The table of contents panel, between the tab sidebar and the page. Click an entry to go there; the entry
/// for the part of the PDF on screen stays highlighted as you scroll.
@MainActor
final class ContentsPanelView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    /// Space kept clear at the top for the window's title bar.
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { layoutParts() } }
    }

    private let scrollView = NSScrollView()
    private let outlineView = ContentsOutlineView()
    private let emptyLabel = NSTextField(labelWithString: "No table of contents")

    private var state: ContentsState?
    private weak var pdfView: PDFView?
    private var isTracking = false
    /// The entry highlighted for the reading position (or the one last clicked).
    private var currentItem: PDFOutline?
    /// The entry the reading position last pointed at. The highlight moves only when this changes,
    /// so an entry you clicked stays highlighted even if the page can't scroll it to the top.
    private var lastPositionItem: PDFOutline?
    /// A deferred index build is scheduled (see `updateCurrentItem`).
    private var indexPending = false
    /// The list shows `state` (false while a new window waits to fill it in; see `show`).
    private var isLoaded = true

    private static let cellID = NSUserInterfaceItemIdentifier("ContentsCell")
    private static let rowID = NSUserInterfaceItemIdentifier("ContentsRow")
    private static let missing = PDFOutline()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.sidebar.cgColor

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .plain
        outlineView.rowHeight = TabStripView.rowHeight
        outlineView.intercellSpacing = NSSize(width: 0, height: 2)   // 28pt rows on a 30pt pitch, like the tabs
        outlineView.indentationPerLevel = 12
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outlineView.backgroundColor = .clear
        outlineView.selectionHighlightStyle = .regular
        outlineView.refusesFirstResponder = true   // keys keep scrolling the page
        outlineView.focusRingType = .none
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked(_:))
        outlineView.setAccessibilityLabel("Table of Contents")

        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        scrollView.contentView.postsBoundsChangedNotifications = true
        addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = Theme.dimText
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(listScrolled(_:)),
                           name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        // Legacy (always-visible) scroll bars would eat into the panel; keep them overlaid.
        center.addObserver(self, selector: #selector(scrollerStyleChanged),
                           name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutParts()
    }

    private func layoutParts() {
        let list = NSRect(x: 0, y: topInset, width: bounds.width, height: max(0, bounds.height - topInset))
        scrollView.frame = list
        let labelHeight = emptyLabel.intrinsicContentSize.height
        emptyLabel.frame = NSRect(x: 8, y: list.minY + 40, width: max(0, list.width - 16), height: labelHeight)
    }

    @objc private func scrollerStyleChanged() {
        scrollView.scrollerStyle = .overlay
    }

    // MARK: Showing a tab

    /// Shows `state`'s table of contents and follows the reading position in `pdfView`.
    func show(_ state: ContentsState?, in pdfView: PDFView?) {
        if state === self.state, pdfView === self.pdfView, isTracking { return }
        track(pdfView)
        guard state !== self.state else {
            updateCurrentItem(scrollToIt: true)
            return
        }
        saveState()
        self.state = state
        currentItem = nil
        lastPositionItem = nil
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(loadState), object: nil)
        if window?.isVisible == true {
            loadState()
        } else {
            // A window that's opening: let the page draw first and fill in the list right after.
            // Making the rows for a full panel takes ~10 ms; a zero-delay timer fires after the
            // window has drawn.
            isLoaded = false
            scrollView.isHidden = true
            emptyLabel.isHidden = true
            perform(#selector(loadState), with: nil, afterDelay: 0, inModes: [.common])
        }
    }

    /// Fills the list with `state`'s entries, as the panel last left them.
    @objc private func loadState() {
        outlineView.reloadData()
        restoreState()
        isLoaded = true
        let hasContents = state?.root != nil
        scrollView.isHidden = !hasContents
        emptyLabel.isHidden = state == nil || hasContents
        updateCurrentItem(scrollToIt: true)
    }

    /// Stops following the page while the panel is closed. What it shows stays as it is.
    func stopTracking() {
        guard isTracking else { return }
        saveState()
        track(nil)
    }

    private func track(_ newView: PDFView?) {
        let center = NotificationCenter.default
        if let old = pdfView {
            center.removeObserver(self, name: .PDFViewPageChanged, object: old)
            if let clip = old.documentView?.enclosingScrollView?.contentView {
                center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
        pdfView = newView
        isTracking = newView != nil
        guard let newView else { return }
        center.addObserver(self, selector: #selector(readingPositionChanged(_:)), name: .PDFViewPageChanged, object: newView)
        if let clip = newView.documentView?.enclosingScrollView?.contentView {
            center.addObserver(self, selector: #selector(readingPositionChanged(_:)),
                               name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    private func saveState() {
        guard let state, state.root != nil, isLoaded else { return }
        state.expanded = (0..<outlineView.numberOfRows).compactMap { row in
            let item = outlineView.item(atRow: row)
            return outlineView.isItemExpanded(item) ? item as? PDFOutline : nil
        }
        state.scrollOffset = scrollView.contentView.bounds.origin.y
    }

    private func restoreState() {
        guard let state, let root = state.root else { return }
        if let expanded = state.expanded {
            expanded.forEach { outlineView.expandItem($0) }   // parents come before their children
        } else {
            expandOpenItems(in: root)
        }
        var origin = scrollView.contentView.bounds.origin
        origin.y = state.expanded == nil ? -scrollView.contentInsets.top : state.scrollOffset
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Expands the entries the PDF marks as initially open.
    private func expandOpenItems(in parent: PDFOutline) {
        for i in 0..<parent.numberOfChildren {
            guard let child = parent.child(at: i), child.numberOfChildren > 0, child.isOpen else { continue }
            outlineView.expandItem(child)
            expandOpenItems(in: child)
        }
    }

    // MARK: Following the reading position

    @objc private func readingPositionChanged(_ notification: Notification) {
        updateCurrentItem(scrollToIt: true)
    }

    /// Where the reader is: a point a little below the top edge of the page view. At the very end of
    /// the PDF it's the bottom edge instead, since the last pages can't scroll up to the top.
    private func readingPosition() -> (page: Int, y: CGFloat)? {
        guard let pdfView, let document = pdfView.document, pdfView.bounds.height > 0 else { return nil }
        let bounds = pdfView.bounds
        let probeY: CGFloat
        if isScrolledToEnd(pdfView) {
            probeY = pdfView.isFlipped ? bounds.maxY - 1 : bounds.minY + 1
        } else {
            let drop = min(bounds.height * 0.15, 120)
            probeY = pdfView.isFlipped ? bounds.minY + drop : bounds.maxY - drop
        }
        let probe = NSPoint(x: bounds.midX, y: probeY)
        guard let page = pdfView.page(for: probe, nearest: true) else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        return (index, pdfView.convert(probe, to: page).y)
    }

    /// True when the PDF is taller than its view and scrolled all the way down.
    private func isScrolledToEnd(_ pdfView: PDFView) -> Bool {
        guard let scrollView = pdfView.documentView?.enclosingScrollView, let document = scrollView.documentView else { return false }
        let visible = scrollView.documentVisibleRect
        let content = document.bounds
        guard content.height > visible.height + 1 else { return false }
        return document.isFlipped ? visible.maxY >= content.maxY - 1 : visible.minY <= content.minY + 1
    }

    private func updateCurrentItem(scrollToIt: Bool) {
        guard let state, state.root != nil, isLoaded else { return }
        guard state.hasIndex else {
            // Indexing a long outline takes a few milliseconds: do it once the window has drawn.
            // (A zero-delay timer fires after this run-loop pass, which is when the window draws.)
            if !indexPending {
                indexPending = true
                perform(#selector(buildIndexLater), with: nil, afterDelay: 0, inModes: [.common])
            }
            return
        }
        guard let position = readingPosition() else { return }
        let item = state.index.entry(page: position.page, y: position.y)
        guard item !== lastPositionItem else { return }
        lastPositionItem = item
        currentItem = item
        highlight(scrollToIt: scrollToIt)
    }

    @objc private func buildIndexLater() {
        indexPending = false
        guard let state, isTracking else { return }
        _ = state.index
        updateCurrentItem(scrollToIt: true)
    }

    /// Selects the current entry's row, or the row of its closest collapsed parent.
    private func highlight(scrollToIt: Bool) {
        var item = currentItem
        var row = -1
        while let candidate = item {
            row = outlineView.row(forItem: candidate)
            if row >= 0 { break }
            item = candidate.parent
        }
        guard row >= 0 else { outlineView.deselectAll(nil); return }
        if outlineView.selectedRow != row {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        if scrollToIt { outlineView.scrollRowToVisible(row) }
    }

    // MARK: Clicking an entry

    @objc private func rowClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let item = outlineView.item(atRow: row) as? PDFOutline, let pdfView else { return }
        let jump = {
            if let destination = item.target {
                pdfView.go(to: destination)
            } else if let action = item.action {
                pdfView.perform(action)
            }
        }
        // A jump ⌘[ can go back from.
        if let reader = pdfView as? ReaderView { reader.recordingJump(jump) } else { jump() }
        // Keep the clicked entry highlighted (it may share a page with others, or sit too near the end
        // to scroll to the top) until scrolling reaches a different entry.
        if let position = readingPosition() {
            lastPositionItem = state?.index.entry(page: position.page, y: position.y)
        }
        currentItem = item
        highlight(scrollToIt: false)
    }

    // MARK: Hover

    @objc private func listScrolled(_ notification: Notification) {
        outlineView.updateHoverFromMouse()
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? PDFOutline) ?? state?.root)?.numberOfChildren ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? PDFOutline) ?? state?.root)?.child(at: index) ?? Self.missing
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        ((item as? PDFOutline)?.numberOfChildren ?? 0) > 0
    }

    // MARK: NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? PDFOutline else { return nil }
        let cell = outlineView.makeView(withIdentifier: Self.cellID, owner: nil) as? ContentsCellView ?? {
            let cell = ContentsCellView()
            cell.identifier = Self.cellID
            return cell
        }()
        cell.configure(title: item.displayLabel, pageLabel: item.target?.page?.label ?? "")
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        if let row = outlineView.makeView(withIdentifier: Self.rowID, owner: nil) as? ContentsRowView { return row }
        let row = ContentsRowView()
        row.identifier = Self.rowID
        return row
    }

    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? ContentsRowView)?.isHovered = row == self.outlineView.hoveredRow
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        highlight(scrollToIt: false)   // the current entry may now have a row of its own
        outlineView.updateHoverFromMouse()
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        highlight(scrollToIt: false)   // highlight the collapsed parent instead
        outlineView.updateHoverFromMouse()
    }
}

/// Outline view with the tab list's look: rows inset from the panel edges, with hover.
@MainActor
private final class ContentsOutlineView: NSOutlineView {
    static let sideMargin: CGFloat = 10

    private(set) var hoveredRow = -1 {
        didSet {
            guard hoveredRow != oldValue else { return }
            for row in [oldValue, hoveredRow] where row >= 0 && row < numberOfRows {
                (rowView(atRow: row, makeIfNecessary: false) as? ContentsRowView)?.isHovered = row == hoveredRow
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // Inset the rows (and the disclosure triangles) from the panel's edges, like the tabs.
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        frame.origin.x += Self.sideMargin
        frame.size.width = max(0, frame.size.width - 2 * Self.sideMargin)
        return frame
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        if !frame.isEmpty { frame.origin.x += Self.sideMargin }
        return frame
    }

    /// One click jumps even when the window isn't active, like the tabs.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) { updateHoverFromMouse() }
    override func mouseEntered(with event: NSEvent) { updateHoverFromMouse() }
    override func mouseExited(with event: NSEvent) { hoveredRow = -1 }

    /// Re-checks hover after rows move under a still mouse (scrolling, expanding).
    func updateHoverFromMouse() {
        guard let window, !isHiddenOrHasHiddenAncestor else { hoveredRow = -1; return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hoveredRow = visibleRect.contains(point) ? row(at: point) : -1
    }

    override func viewDidHide() { hoveredRow = -1 }
}

/// Row background: the selected-tab gray for the current entry, a lighter gray on hover.
@MainActor
private final class ContentsRowView: NSTableRowView {
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    override var isSelected: Bool {
        didSet { cells.forEach { $0.isSelected = isSelected } }
    }

    private var cells: [ContentsCellView] { subviews.compactMap { $0 as? ContentsCellView } }
    private var rowRect: NSRect { bounds.insetBy(dx: ContentsOutlineView.sideMargin, dy: 1) }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? ContentsCellView)?.isSelected = isSelected
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard isHovered, !isSelected else { return }
        Theme.hoverRow.setFill()
        NSBezierPath(roundedRect: rowRect, xRadius: Theme.rowCornerRadius, yRadius: Theme.rowCornerRadius).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        Theme.selectedRow.setFill()
        NSBezierPath(roundedRect: rowRect, xRadius: Theme.rowCornerRadius, yRadius: Theme.rowCornerRadius).fill()
    }
}

/// One entry: its title, and its page number dimmed on the right.
@MainActor
private final class ContentsCellView: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let page = NSTextField(labelWithString: "")

    var isSelected = false {
        didSet { if isSelected != oldValue { refreshColors() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.cell?.truncatesLastVisibleLine = true
        page.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        page.alignment = .right
        addSubview(title)
        addSubview(page)
        textField = title
        refreshColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title text: String, pageLabel: String) {
        title.stringValue = text
        title.toolTip = text
        page.stringValue = pageLabel
        layoutParts()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutParts()
    }

    private func layoutParts() {
        let height = bounds.height
        // A label exactly as wide as its text clips the last digit, so give it a little room.
        let pageWidth = page.stringValue.isEmpty ? 0 : ceil(page.intrinsicContentSize.width) + 4
        page.frame = NSRect(x: bounds.width - pageWidth - 6, y: (height - page.intrinsicContentSize.height) / 2,
                            width: pageWidth, height: page.intrinsicContentSize.height)
        let titleHeight = title.intrinsicContentSize.height
        let titleEnd = pageWidth > 0 ? page.frame.minX - 6 : bounds.width - 8
        title.frame = NSRect(x: 2, y: (height - titleHeight) / 2, width: max(0, titleEnd - 2), height: titleHeight)
    }

    private func refreshColors() {
        title.textColor = isSelected ? Theme.selectedText : Theme.text
        page.textColor = isSelected ? Theme.text : Theme.dimText
    }
}
