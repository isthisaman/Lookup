import AppKit
import PDFKit

/// What the contents panel keeps for one tab: its table of contents (the PDF's outline, or the one Lookup made from
/// the printed Contents: MadeContents.swift), which entries are expanded and where the list was scrolled. Made the
/// first time the panel shows the tab.
@MainActor
final class ContentsState {
    let document: PDFDocument
    /// The table of contents shown: the PDF's own, or Lookup's. Nil when there's neither.
    private(set) var root: PDFOutline?
    /// The PDF's own outline's root (nil when it has none).
    let ownRoot: PDFOutline?
    /// What Lookup made for this PDF, once looked up (`loadMade`), and whether it's what's shown.
    private(set) var made: SavedContents?
    var showsMade: Bool { made != nil && root !== ownRoot }
    /// A scan without text: Lookup can't make it a table of contents (the panel offers no button).
    private(set) lazy var isScan = ScannedPDF.isMostlyScanned(document)
    /// Expanded entries, top to bottom. Nil until the panel first shows this tab, which then
    /// follows the PDF's own "initially open" flags.
    var expanded: [PDFOutline]?
    var scrollOffset: CGFloat = 0
    /// Posted (object: the state) when what it shows changed (Lookup made, removed or switched its table of contents).
    static let changed = Notification.Name("LookupContentsStateChanged")

    /// Entries in reading order, for finding the chapter on screen. Built when first needed.
    var index: ContentsIndex {
        if let builtIndex { return builtIndex }
        let index = ContentsIndex(root: root, document: document)
        builtIndex = index
        return index
    }
    var hasIndex: Bool { builtIndex != nil }
    private var builtIndex: ContentsIndex?

    /// The PDF's file (to find its bookmarks); nil in checks that only need the outline.
    let url: URL?
    private var madeLoaded = false

    init(document: PDFDocument, url: URL? = nil) {
        self.document = document
        self.url = url
        let root = document.outlineRoot
        ownRoot = (root?.numberOfChildren ?? 0) > 0 ? root : nil
        self.root = ownRoot
        NotificationCenter.default.addObserver(self, selector: #selector(madeChanged(_:)), name: MadeContents.didChange, object: nil)
    }

    /// Looks up what Lookup made for this PDF (the first time; never during a window's first draw: the panel calls it
    /// once the window has drawn, ⌘; and bookmark names when they're used).
    func loadMade() {
        guard !madeLoaded, let url else { return }
        madeLoaded = true
        apply(MadeContents.shared.saved(for: url, document: document))
    }

    @objc private func madeChanged(_ notification: Notification) {
        guard madeLoaded, let url, let path = notification.object as? String, FileRename.samePlace(path, url.path) else { return }
        apply(MadeContents.shared.saved(for: url, document: document))
    }

    /// Shows `saved` (Lookup's, unless it says to use the PDF's own) or the PDF's own.
    private func apply(_ saved: SavedContents?) {
        made = saved
        let newRoot: PDFOutline?
        if let saved, saved.usesOwn != true, !saved.entries.isEmpty {
            newRoot = MadeContents.tree(saved.entries, in: document)
        } else {
            newRoot = ownRoot
        }
        guard newRoot !== root || saved != nil else { return }
        root = newRoot
        builtIndex = nil
        expanded = nil
        scrollOffset = 0
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}

/// Outline entries sorted by where they start in the document.
struct ContentsIndex {
    private struct Entry {
        let page: Int
        let down: Double     // how far down its page the entry starts, as the page is shown (`ReadingPosition.down`)
        let item: PDFOutline
    }

    private let entries: [Entry]
    /// The rotation of each page with entries: a reading line is measured on its page as shown, as the entries are.
    private let rotations: [Int: Int]
    var count: Int { entries.count }

    init(root: PDFOutline?, document: PDFDocument) {
        var entries: [Entry] = []
        var rotations: [Int: Int] = [:]
        func collect(_ parent: PDFOutline) {
            for i in 0..<parent.numberOfChildren {
                guard let item = parent.child(at: i) else { continue }
                if let destination = item.target, let page = destination.page {
                    let index = document.index(for: page)
                    if index != NSNotFound {
                        entries.append(Entry(page: index, down: destination.down(on: page), item: item))
                        rotations[index] = page.rotation
                    }
                }
                collect(item)
            }
        }
        if let root { collect(root) }
        // By page, then top to bottom as shown. Ties keep outline order, so the deepest of entries that
        // start at the same spot (a part and its first chapter) comes last and wins.
        self.entries = entries.enumerated().sorted { a, b in
            if a.element.page != b.element.page { return a.element.page < b.element.page }
            if a.element.down != b.element.down { return a.element.down < b.element.down }
            return a.offset < b.offset
        }.map(\.element)
        self.rotations = rotations
    }

    /// The entry being read at `y` on `page` (an upright page's height; `entry(at:)` for any page).
    func entry(page: Int, y: CGFloat) -> PDFOutline? {
        entry(at: ReadingPosition(page: page, x: 0, y: Double(y), scale: nil))
    }

    /// The entry being read at `position`: the last one that starts at or above it, as its page is shown.
    func entry(at position: ReadingPosition) -> PDFOutline? {
        lastIndex(position).map { entries[$0].item }
    }

    /// The entry being read on a row of pages (`PDFView.readingLines`: the line on each page it crosses, in page
    /// order): on a later page, the last entry starting on that page at or above the line, if there is one; else the
    /// entry being read on the first page. (The first page's entries below the line don't count: they come later.)
    func entry(lines: [ReadingPosition]) -> PDFOutline? {
        guard let first = lines.first else { return nil }
        for line in lines.dropFirst().reversed() {
            if let index = lastIndex(line), entries[index].page == line.page { return entries[index].item }
        }
        return entry(at: first)
    }

    private func lastIndex(_ position: ReadingPosition) -> Int? {
        let page = position.page, down = position.down(rotation: rotations[page] ?? 0)
        var low = 0, high = entries.count
        while low < high {
            let mid = (low + high) / 2
            let entry = entries[mid]
            if entry.page < page || (entry.page == page && entry.down <= down) { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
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
    /// How far down `page` (as shown, turned by its rotation) the destination is (`ReadingPosition.down`); an
    /// unspecified coordinate is the page's top as shown.
    func down(on page: PDFPage) -> Double {
        let box = page.bounds(for: .cropBox), unspecified = kPDFDestinationUnspecifiedValue / 2
        let x = point.x >= unspecified ? nil : Double(point.x), y = point.y >= unspecified ? nil : Double(point.y)
        switch (page.rotation % 360 + 360) % 360 {
        case 90: return x ?? Double(box.minX)
        case 180: return y ?? Double(box.minY)
        case 270: return -(x ?? Double(box.maxX))
        default: return -(y ?? Double(box.maxY))
        }
    }
}

extension NSView {
    /// Gives the keys to the page the panel follows (`tracked`), else to the window's current page (the Bookmarks and
    /// Highlights lists, after a rename, Esc, or the list going away).
    @MainActor func giveKeys(toPage tracked: PDFView?) {
        if let page = tracked ?? (window?.windowController as? ReaderWindowController)?.selectedTab?.pdfView {
            window?.makeFirstResponder(page)
        }
    }

    /// The same, only if the keys are somewhere inside `ancestor` (a list going away: else the window would keep them).
    @MainActor func releaseKeys(within ancestor: NSView, toPage tracked: PDFView?) {
        guard let responder = window?.firstResponder as? NSView, responder.isDescendant(of: ancestor) else { return }
        giveKeys(toPage: tracked)
    }
}

/// The table of contents panel, between the tab sidebar and the page. Click an entry to go there; the entry
/// for the part of the PDF on screen stays highlighted as you scroll. A switch at the top (Contents | Bookmarks |
/// Highlights) shows the PDF's bookmarks, or its highlights and notes, instead (the side last used is remembered), in
/// page order.
@MainActor
final class ContentsPanelView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTableViewDataSource,
                               NSTableViewDelegate, NSTextFieldDelegate {
    /// Space kept clear at the top for the window's title bar.
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { layoutParts() } }
    }

    private let scrollView = NSScrollView()
    private let outlineView = ContentsOutlineView()
    private let emptyLabel = NSTextField(labelWithString: "No table of contents")
    /// Under "No table of contents": makes one from the printed Contents page (MadeContents.swift).
    private(set) lazy var makeButton: NSButton = {
        let button = NSButton(title: "Make Table of Contents", target: self, action: #selector(makeContentsClicked(_:)))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.isHidden = true
        return button
    }()
    /// Under the list, when Lookup made or changed the table of contents: what it did.
    let madeNote = NSTextField(wrappingLabelWithString: "")
    private static let noteHeight: CGFloat = 40

    /// Contents | Bookmarks | Highlights.
    let sideSwitch = NSSegmentedControl(labels: ContentsPanelView.sideNames, trackingMode: .selectOne, target: nil, action: nil)
    static let sideNames = ["Contents", "Bookmarks", "Highlights"]
    private static let sideSymbols = ["list.bullet", "bookmark", "highlighter"]
    /// The Highlights side (HighlightList.swift).
    let highlightList = HighlightListView()
    let bookmarkScroll = NSScrollView()
    let bookmarkTable = BookmarkTableView()
    let bookmarkEmpty = NSTextField(wrappingLabelWithString: "")
    private(set) lazy var bookmarkClearButton = makeClearAllButton(target: self, action: #selector(clearAllBookmarks(_:)),
                                                                   label: "Clear all bookmarks in this PDF")
    /// The tab's bookmarks, in page order, as listed.
    private(set) var bookmarks: [Bookmark] = []
    /// The bookmark highlighted for the reading position (or the one last clicked), and the one the reading position
    /// last pointed at (as with the contents entries).
    private var currentBookmark: String?
    private var lastPositionBookmark: String?
    /// The bookmark being renamed (its row's title is a text field for now).
    private var renaming: (id: String, cell: ContentsCellView)?
    /// The list must be read again before it's shown: the tab changed, or bookmarks changed while the Contents side
    /// showed or the panel was closed (only the Bookmarks side reads the file).
    private var bookmarksStale = true
    /// Bookmarks changed during a rename: the list is read again once it ends.
    private var reloadAfterRename = false
    /// A rename just ended because a click took the keys: reloads wait until that click is done, so it acts on the
    /// rows it was aimed at (`releaseHeldReloads`).
    private var holdsReloads = false
    static let headerHeight: CGFloat = 36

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
        addSubview(makeButton)
        madeNote.font = .systemFont(ofSize: 11)
        madeNote.textColor = Theme.dimText
        madeNote.maximumNumberOfLines = 2
        madeNote.isHidden = true
        addSubview(madeNote)
        let menu = NSMenu()   // right-click: make it again, switch to the PDF's own or Lookup's (titles follow validation)
        menu.addItem(withTitle: "Make Table of Contents", action: #selector(ReaderWindowController.makeContents(_:)), keyEquivalent: "")
        menu.addItem(withTitle: Commands.useOwnContents.title, action: #selector(ReaderWindowController.toggleOwnContents(_:)), keyEquivalent: "")
        outlineView.menu = menu
        NotificationCenter.default.addObserver(self, selector: #selector(contentsStateChanged(_:)), name: ContentsState.changed, object: nil)

        sideSwitch.segmentStyle = .rounded
        sideSwitch.controlSize = .small
        sideSwitch.target = self
        sideSwitch.action = #selector(sideChanged(_:))
        sideSwitch.setAccessibilityLabel("Show contents, bookmarks or highlights")
        for (segment, name) in Self.sideNames.enumerated() { sideSwitch.setToolTip(name, forSegment: segment) }
        addSubview(sideSwitch)
        addSubview(highlightList)

        let bookmarkColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bookmark"))
        bookmarkColumn.resizingMask = .autoresizingMask
        bookmarkTable.addTableColumn(bookmarkColumn)
        bookmarkTable.headerView = nil
        bookmarkTable.style = .plain
        bookmarkTable.rowHeight = TabStripView.rowHeight
        bookmarkTable.intercellSpacing = NSSize(width: 0, height: 2)
        bookmarkTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        bookmarkTable.backgroundColor = .clear
        bookmarkTable.focusRingType = .none
        bookmarkTable.allowsMultipleSelection = true   // ⌘-click, ⇧-click, ⌘A; ⌫ deletes them all
        bookmarkTable.dataSource = self
        bookmarkTable.delegate = self
        bookmarkTable.target = self
        bookmarkTable.action = #selector(bookmarkClicked(_:))
        bookmarkTable.doubleAction = #selector(bookmarkDoubleClicked(_:))
        bookmarkTable.onRename = { [weak self] row in self?.beginRenaming(row) }
        bookmarkTable.onDelete = { [weak self] rows in self?.deleteBookmarks(rows) }
        bookmarkTable.onDone = { [weak self] in self?.giveKeysToPage() }
        bookmarkTable.setAccessibilityLabel("Bookmarks")
        bookmarkScroll.documentView = bookmarkTable
        bookmarkScroll.drawsBackground = false
        bookmarkScroll.hasVerticalScroller = true
        bookmarkScroll.autohidesScrollers = true
        bookmarkScroll.scrollerStyle = .overlay
        bookmarkScroll.automaticallyAdjustsContentInsets = false
        bookmarkScroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 8, right: 0)
        addSubview(bookmarkScroll)

        bookmarkEmpty.font = .systemFont(ofSize: 13)
        bookmarkEmpty.textColor = Theme.dimText
        bookmarkEmpty.alignment = .center
        addSubview(bookmarkEmpty)
        addSubview(bookmarkClearButton)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(listScrolled(_:)),
                           name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        // Legacy (always-visible) scroll bars would eat into the panel; keep them overlaid.
        center.addObserver(self, selector: #selector(scrollerStyleChanged),
                           name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(bookmarksChanged), name: BookmarkStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(settingsChanged), name: Preferences.didChange, object: nil)
        center.addObserver(self, selector: #selector(shortcutsChanged), name: ShortcutStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(mathChanged), name: MathText.didChange, object: nil)
        sideSwitch.selectedSegment = selectedSide
        updateVisibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Closing (hidden at once, or at the end of the slide): if the bookmark list has the keys, they go back to the
    /// page first. Once hidden, AppKit would give them to the window, and the page would ignore keys until clicked.
    override var isHidden: Bool {
        willSet { if newValue, !isHidden { highlightList.releaseKeys(); releaseKeys() } }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutParts()
    }

    private func layoutParts() {
        let switchHeight = sideSwitch.intrinsicContentSize.height
        sideSwitch.frame = NSRect(x: 10, y: topInset + ((Self.headerHeight - switchHeight) / 2).rounded(),
                                  width: max(0, bounds.width - 20), height: switchHeight)
        let top = topInset + Self.headerHeight
        let list = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        let noted = !madeNote.isHidden
        scrollView.frame = NSRect(x: list.minX, y: list.minY, width: list.width, height: max(0, list.height - (noted ? Self.noteHeight : 0)))
        madeNote.preferredMaxLayoutWidth = max(0, list.width - 28)
        madeNote.frame = NSRect(x: 14, y: list.maxY - Self.noteHeight + 6, width: max(0, list.width - 28), height: Self.noteHeight - 10)
        bookmarkScroll.frame = NSRect(x: list.minX, y: list.minY, width: list.width, height: max(0, list.height - clearAllFooterHeight))
        let buttonSize = bookmarkClearButton.intrinsicContentSize
        bookmarkClearButton.frame = NSRect(x: 14, y: list.maxY - clearAllFooterHeight + (clearAllFooterHeight - buttonSize.height) / 2,
                                           width: buttonSize.width, height: buttonSize.height)
        highlightList.frame = list
        // Too narrow for three words: the switch shows symbols (their names as tooltips and for VoiceOver).
        let narrow = bounds.width < 236
        for (segment, name) in Self.sideNames.enumerated() {
            if narrow {
                sideSwitch.setLabel("", forSegment: segment)
                sideSwitch.setImage(NSImage(systemSymbolName: Self.sideSymbols[segment], accessibilityDescription: name), forSegment: segment)
            } else {
                sideSwitch.setImage(nil, forSegment: segment)
                sideSwitch.setLabel(name, forSegment: segment)
            }
        }
        let labelHeight = emptyLabel.intrinsicContentSize.height
        emptyLabel.frame = NSRect(x: 8, y: list.minY + 32, width: max(0, list.width - 16), height: labelHeight)
        let makeSize = makeButton.intrinsicContentSize
        makeButton.frame = NSRect(x: ((list.width - makeSize.width) / 2).rounded(), y: emptyLabel.frame.maxY + 10,
                                  width: makeSize.width, height: makeSize.height)
        bookmarkEmpty.preferredMaxLayoutWidth = max(0, list.width - 32)
        let emptyHeight = bookmarkEmpty.intrinsicContentSize.height
        bookmarkEmpty.frame = NSRect(x: 16, y: list.minY + 32, width: max(0, list.width - 32), height: emptyHeight)
    }

    @objc private func scrollerStyleChanged() {
        scrollView.scrollerStyle = .overlay
        bookmarkScroll.scrollerStyle = .overlay
    }

    // MARK: Contents | Bookmarks

    var showsBookmarks: Bool { Preferences.contentsShowsBookmarks && !Preferences.contentsShowsHighlights }
    var showsHighlights: Bool { Preferences.contentsShowsHighlights }
    private var selectedSide: Int { showsHighlights ? 2 : showsBookmarks ? 1 : 0 }

    @objc private func sideChanged(_ sender: Any?) {
        let side = sideSwitch.selectedSegment
        // The Bookmarks choice first: Highlights wins over it, so the panel changes once. (Leaving Highlights first
        // showed Bookmarks for a moment on the way to Contents, reading the bookmarks file for nothing.)
        if side != 2, (side == 1) != Preferences.contentsShowsBookmarks { Preferences.contentsShowsBookmarks = side == 1 }
        if (side == 2) != Preferences.contentsShowsHighlights { Preferences.contentsShowsHighlights = side == 2 }
    }

    @objc private func settingsChanged() {
        sideSwitch.selectedSegment = selectedSide
        if showsBookmarks {
            if bookmarksStale, isTracking, isLoaded { reloadBookmarks() } else { updateCurrentBookmark() }
        }
        updateVisibility()
        updateBookmarkEmptyText()
    }

    @objc private func shortcutsChanged() {
        updateBookmarkEmptyText()   // it names ⌘D's current shortcut
    }

    /// Bookmark names' math draws differently (a TeX picture arrived, the math settings changed).
    @objc private func mathChanged() {
        if showsBookmarks, isTracking, isLoaded { reloadBookmarks() } else { bookmarksStale = true }
    }

    /// Shows the side chosen: the contents (or its "No table of contents") or the bookmarks (or how to make one).
    private func updateVisibility() {
        let hasContents = state?.root != nil
        let otherSide = showsBookmarks || showsHighlights
        scrollView.isHidden = otherSide || !isLoaded || !hasContents
        emptyLabel.isHidden = otherSide || !isLoaded || state == nil || hasContents
        makeButton.isHidden = emptyLabel.isHidden || state?.isScan != false
        let note = (state?.made).map(\.note) ?? ""
        let noteHidden = otherSide || !isLoaded || !hasContents || note.isEmpty
        if madeNote.stringValue != note { madeNote.stringValue = note }
        if madeNote.isHidden != noteHidden {
            madeNote.isHidden = noteHidden
            layoutParts()
        }
        highlightList.isHidden = !showsHighlights || !isLoaded || state == nil
        highlightList.setActive(showsHighlights && isTracking && isLoaded && state != nil)
        let listsBookmarks = showsBookmarks && isLoaded && state != nil && !bookmarksStale
        let listHidden = !listsBookmarks || bookmarks.isEmpty
        if listHidden { releaseKeys() }
        bookmarkScroll.isHidden = listHidden
        bookmarkClearButton.isHidden = listHidden
        bookmarkEmpty.isHidden = !listsBookmarks || !bookmarks.isEmpty
    }

    private func updateBookmarkEmptyText() {
        let key = ShortcutStore.shared.shortcut(for: Commands.addBookmark)?.displayString
        let text = "No bookmarks yet. " + (key.map { "Press \($0) to mark this spot." } ?? "Choose Go ▸ Add Bookmark to mark this spot.")
        guard bookmarkEmpty.stringValue != text else { return }
        bookmarkEmpty.stringValue = text
        layoutParts()
    }

    // MARK: Bookmarks

    /// What the store needs to find this tab's bookmarks.
    private var bookmarkKey: BookmarkKey? {
        state.flatMap { state in state.url.map { BookmarkKey(document: state.document, url: $0) } }
    }

    @objc private func bookmarksChanged() {
        if holdsReloads { reloadAfterRename = true; return }
        if showsBookmarks, isTracking, isLoaded { reloadBookmarks() } else { bookmarksStale = true }
    }

    @objc private func releaseHeldReloads() {
        holdsReloads = false
        guard reloadAfterRename else { return }
        reloadAfterRename = false
        bookmarksChanged()
    }

    /// Reads the tab's bookmarks afresh. A rename in progress carries on (the list is read again when it ends),
    /// unless its bookmark is gone.
    private func reloadBookmarks() {
        guard let state else { return }
        let fresh = bookmarkKey.map { state.document.inPageOrder(BookmarkStore.shared.bookmarks(for: $0)) } ?? []
        if let renaming {
            if fresh.contains(where: { $0.id == renaming.id }) { reloadAfterRename = true; return }
            finishRenaming(renaming, save: false, refocus: renaming.cell.textField?.currentEditor() != nil)   // it's gone
        }
        reloadAfterRename = false
        bookmarksStale = false
        let chosen = Self.chosenIDs(bookmarkTable.selectedRowIndexes, of: bookmarks.map(\.id))
        bookmarks = fresh
        bookmarkTable.reloadData()
        Self.keepChosen(chosen, ids: bookmarks.map(\.id), in: bookmarkTable)
        if let current = currentBookmark, !bookmarks.contains(where: { $0.id == current }) {
            currentBookmark = nil
            lastPositionBookmark = nil   // so the one at the reading line is highlighted again
        }
        if let last = lastPositionBookmark, !bookmarks.contains(where: { $0.id == last }) { lastPositionBookmark = nil }
        updateBookmarkEmptyText()
        updateVisibility()
        updateCurrentBookmark()
    }

    /// The ids of several chosen rows (none for one or no row: the reading position decides that one).
    static func chosenIDs(_ rows: IndexSet, of ids: [String]) -> Set<String> {
        rows.count > 1 ? Set(rows.compactMap { ids.indices.contains($0) ? ids[$0] : nil }) : []
    }

    /// After a reload: reloadData keeps row numbers, not items, so rows chosen to delete would now point at others.
    /// They're chosen again where their items now are; if fewer than two are left, none is, and the reading position
    /// picks the row again.
    static func keepChosen(_ chosen: Set<String>, ids: [String], in table: NSTableView) {
        guard !chosen.isEmpty else { return }
        let rows = IndexSet(ids.indices.filter { chosen.contains(ids[$0]) })
        if rows.count > 1 { table.selectRowIndexes(rows, byExtendingSelection: false) } else { table.deselectAll(nil) }
    }

    /// The last bookmark at or above the line being read (as the page is shown, turned or not; on a row of pages,
    /// as with the contents entries).
    private func bookmarkAtReadingLine() -> String? {
        guard let lines = pdfView?.readingLines, let document = state?.document else { return nil }
        return document.bookmark(in: bookmarks, at: lines)?.id
    }

    /// Highlights the last bookmark at or above the reading line, or keeps the one just clicked until the reading
    /// line reaches another. Left alone during a rename.
    private func updateCurrentBookmark() {
        guard renaming == nil, showsBookmarks, !bookmarksStale else { return }
        guard !bookmarks.isEmpty, pdfView != nil else {
            if bookmarks.isEmpty { bookmarkTable.deselectAll(nil) }
            return
        }
        let here = bookmarkAtReadingLine()
        if here != lastPositionBookmark {
            lastPositionBookmark = here
            currentBookmark = here
        }
        highlightBookmark()
    }

    private func highlightBookmark() {
        guard bookmarkTable.selectedRowIndexes.count <= 1 else { return }   // several chosen to delete: left alone
        guard let row = bookmarks.firstIndex(where: { $0.id == currentBookmark }) else { bookmarkTable.deselectAll(nil); return }
        if bookmarkTable.selectedRow != row { bookmarkTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        bookmarkTable.scrollRowToVisible(row)
    }

    @objc private func bookmarkClicked(_ sender: Any?) {
        // ⌘- or ⇧-click only selects (several, to delete them); a plain click goes there.
        if let flags = NSApp.currentEvent?.modifierFlags, !flags.intersection([.command, .shift]).isEmpty { return }
        let row = bookmarkTable.clickedRow
        guard bookmarks.indices.contains(row), let reader = pdfView as? ReaderView else { return }
        let bookmark = bookmarks[row]
        reader.recordingJump { reader.go(to: bookmark.position, applyingScale: false) }   // ⌘[ comes back
        lastPositionBookmark = bookmarkAtReadingLine()
        currentBookmark = bookmark.id
        highlightBookmark()
    }

    @objc private func bookmarkDoubleClicked(_ sender: Any?) {
        beginRenaming(bookmarkTable.clickedRow)
    }

    /// The row's name becomes a text field; Return saves, Esc leaves it as it was.
    func beginRenaming(_ row: Int) {
        guard bookmarks.indices.contains(row), renaming == nil else { return }
        bookmarkTable.scrollRowToVisible(row)   // a row scrolled out of view has no cell in the window to type in
        guard let cell = bookmarkTable.view(atColumn: 0, row: row, makeIfNecessary: true) as? ContentsCellView else { return }
        renaming = (bookmarks[row].id, cell)
        cell.beginEditing(delegate: self)
        if cell.textField?.currentEditor() == nil {   // the field couldn't take the keys: no rename, or it would never end
            renaming = nil
            _ = cell.endEditing()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let renaming, control === renaming.cell.textField else { return false }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            finishRenaming(renaming, save: false, refocus: true)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            finishRenaming(renaming, save: true, refocus: true)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let renaming, (notification.object as? NSTextField) === renaming.cell.textField else { return }
        // Tab / ⇧Tab: ended from the keyboard, so the keys stay in the list (nothing else would take them). Otherwise
        // a click elsewhere took them: what's typed is kept, and the keys go there.
        let movement = (notification.userInfo?["NSTextMovement"] as? Int).flatMap(NSTextMovement.init(rawValue:))
        finishRenaming(renaming, save: true, refocus: movement == .tab || movement == .backtab)
    }

    /// Ends a rename. With `refocus` (Return, Esc), the keys go back to the list; without it, something else is
    /// taking them (a click on the page, a tab switch, the list going away) and they go there. (While the keys are
    /// moving, AppKit still names the field as first responder, so this can't be read from the window.)
    private func finishRenaming(_ editing: (id: String, cell: ContentsCellView), save: Bool, refocus: Bool) {
        renaming = nil
        if !refocus, !holdsReloads {
            holdsReloads = true   // let the click that took the keys finish on the rows it was aimed at
            perform(#selector(releaseHeldReloads), with: nil, afterDelay: 0)
        }
        let typed = editing.cell.endEditing()
        if save, let key = bookmarkKey {
            BookmarkStore.shared.rename(editing.id, to: typed, for: key)
        }
        // The row shows the name as saved (spaces and line breaks around it trimmed; the old one if nothing was left).
        let saved = bookmarkKey.flatMap { key in BookmarkStore.shared.bookmarks(for: key).first { $0.id == editing.id }?.name }
        if let name = saved ?? bookmarks.first(where: { $0.id == editing.id })?.name {
            editing.cell.configure(title: name, pageLabel: editing.cell.pageLabel, typesetsMath: true)
        }
        if refocus { window?.makeFirstResponder(bookmarkTable) }
        if !holdsReloads, reloadAfterRename { reloadBookmarks() }
    }

    /// ⌫: deletes the selected bookmarks; several at once are one undo step (⌘Z puts them back).
    func deleteBookmarks(_ rows: IndexSet) {
        guard rows.count > 1 else {
            if let row = rows.first { deleteBookmark(row) }
            return
        }
        guard let key = bookmarkKey else { return }
        let removed = rows.filter { bookmarks.indices.contains($0) }.map { bookmarks[$0] }
            .compactMap { BookmarkStore.shared.delete($0.id, for: key) }
        guard !removed.isEmpty else { return }
        BookmarkClearUndo.shared.registerPuttingBack(ClearedBookmarks(removed, key: key, name: "Delete Bookmarks",
                                                                      undoManager: window?.undoManager))
    }

    /// Deletes one bookmark (⌘Z puts it back).
    func deleteBookmark(_ row: Int) {
        guard bookmarks.indices.contains(row), let key = bookmarkKey,
              let removed = BookmarkStore.shared.delete(bookmarks[row].id, for: key) else { return }
        registerUndo(#selector(restoreBookmark(_:)), DeletedBookmark(bookmark: removed, key: key))
    }

    /// Undo of a delete: puts the bookmark back, name and all, even if its spot was marked again meanwhile.
    @objc private func restoreBookmark(_ deleted: DeletedBookmark) {
        deleted.displaced = BookmarkStore.shared.restore(deleted.bookmark, for: deleted.key)
        registerUndo(#selector(deleteRestoredBookmark(_:)), deleted)
    }

    /// Redo of a delete: deletes it again, and puts back any bookmark that gave way to it.
    @objc private func deleteRestoredBookmark(_ deleted: DeletedBookmark) {
        BookmarkStore.shared.delete(deleted.bookmark.id, for: deleted.key)
        for bookmark in deleted.displaced { BookmarkStore.shared.add(bookmark, for: deleted.key) }
        deleted.displaced = []
        registerUndo(#selector(restoreBookmark(_:)), deleted)
    }

    private func registerUndo(_ selector: Selector, _ deleted: DeletedBookmark) {
        guard let undo = window?.undoManager else { return }
        undo.registerUndo(withTarget: self, selector: selector, object: deleted)
        undo.setActionName("Delete Bookmark")
    }

    /// Clear All… under the list: the window asks first (Go ▸ Clear All Bookmarks…).
    @objc private func clearAllBookmarks(_ sender: Any?) {
        NSApp.sendAction(#selector(ReaderWindowController.clearAllBookmarks(_:)), to: nil, from: sender)
    }

    /// Esc in the list: keys go back to the page. The window's current page when the panel no longer follows one
    /// (closing: a click during its slide away still put the keys in the list).
    private func giveKeysToPage() { giveKeys(toPage: pdfView) }

    /// The bookmark list is going away (hidden, or the panel closing): if it has the keys, or a rename's field does,
    /// they go back to the page (a rename keeps what's typed). Otherwise the window itself would get them, and the
    /// page would ignore keys until clicked.
    private func releaseKeys() { releaseKeys(within: bookmarkScroll, toPage: pdfView) }

    // MARK: NSTableViewDataSource / Delegate (bookmarks)

    func numberOfRows(in tableView: NSTableView) -> Int { bookmarks.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? ContentsCellView ?? {
            let cell = ContentsCellView()
            cell.identifier = Self.cellID
            return cell
        }()
        let bookmark = bookmarks[row]
        cell.configure(title: bookmark.name, pageLabel: state?.document.page(at: bookmark.position.page)?.label ?? "", typesetsMath: true)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let rowView = tableView.makeView(withIdentifier: Self.rowID, owner: nil) as? ContentsRowView { return rowView }
        let rowView = ContentsRowView()
        rowView.identifier = Self.rowID
        return rowView
    }

    // MARK: Showing a tab

    /// Shows `state`'s table of contents and follows the reading position in `pdfView`.
    func show(_ state: ContentsState?, in pdfView: PDFView?) {
        if state === self.state, pdfView === self.pdfView, isTracking { return }
        track(pdfView)
        highlightList.show(document: state?.document, url: state?.url, in: pdfView as? ReaderView)
        guard state !== self.state else {
            updateVisibility()   // the Highlights side follows only while tracking: reopened on the same tab, it's on again
            updateCurrentItem()
            if showsBookmarks, bookmarksStale, isLoaded { reloadBookmarks() } else { updateCurrentBookmark() }
            return
        }
        if let renaming { finishRenaming(renaming, save: true, refocus: false) }   // into the tab it belongs to
        saveState()
        self.state = state
        clearShownItems()
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(loadState), object: nil)
        if window?.isVisible == true {
            loadState()
        } else {
            // A window that's opening: let the page draw first and fill in the list right after.
            // Making the rows for a full panel takes ~10 ms; a zero-delay timer fires after the
            // window has drawn.
            isLoaded = false
            updateVisibility()
            perform(#selector(loadState), with: nil, afterDelay: 0, inModes: [.common])
        }
    }

    /// Fills the list with `state`'s entries, as the panel last left them.
    @objc private func loadState() {
        state?.loadMade()   // Lookup's table of contents, if it made one (never before the window's first draw)
        outlineView.reloadData()
        restoreState()
        isLoaded = true
        if showsBookmarks { reloadBookmarks() }   // the bookmarks file is read only for the Bookmarks side
        updateVisibility()   // (the Highlights side reads its PDF's highlights when it becomes active)
        updateCurrentItem()
    }

    /// The tab's table of contents changed (Lookup made, removed or switched one): show it.
    @objc private func contentsStateChanged(_ notification: Notification) {
        guard let state, notification.object as AnyObject? === state, isLoaded else { return }
        currentItem = nil
        lastPositionItem = nil
        outlineView.reloadData()
        restoreState()
        updateVisibility()
        updateCurrentItem()
    }

    @objc private func makeContentsClicked(_ sender: Any?) {
        NSApp.sendAction(#selector(ReaderWindowController.makeContents(_:)), to: nil, from: self)
    }

    /// A tab left the window (closed, or moved to another window) while the panel was closed and still showing its
    /// PDF: let go of it, or the panel would keep that PDF (and its pages) until it's next shown.
    func forget(_ document: PDFDocument) {
        guard !isTracking, state?.document === document else { return }
        if let renaming { finishRenaming(renaming, save: true, refocus: false) }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(loadState), object: nil)
        state = nil
        clearShownItems()
        outlineView.reloadData()
        highlightList.show(document: nil, url: nil, in: nil)
        updateVisibility()
    }

    /// What the panel knew about the PDF it showed is gone (another PDF comes, or none): the entry and bookmark being
    /// read, and the bookmark list (read again when next needed).
    private func clearShownItems() {
        currentItem = nil
        lastPositionItem = nil
        currentBookmark = nil
        lastPositionBookmark = nil
        bookmarks = []
        bookmarkTable.reloadData()
        bookmarksStale = true
    }

    /// Stops following the page while the panel is closed. What it shows stays as it is.
    func stopTracking() {
        guard isTracking else { return }
        highlightList.releaseKeys()   // the panel is closing
        releaseKeys()
        saveState()
        track(nil)
        highlightList.setActive(false)
    }

    private func track(_ newView: PDFView?) {
        let center = NotificationCenter.default
        if let old = pdfView {
            center.removeObserver(self, name: .PDFViewPageChanged, object: old)
            if let clip = old.clipView {
                center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
        pdfView = newView
        isTracking = newView != nil
        guard let newView else { return }
        center.addObserver(self, selector: #selector(readingPositionChanged(_:)), name: .PDFViewPageChanged, object: newView)
        if let clip = newView.clipView {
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
        updateCurrentItem()
        updateCurrentBookmark()
        highlightList.updateCurrent()
    }

    /// The contents entry being read (`PDFView.readingLines`: a little below the top edge of the page view, or the
    /// bottom edge at the very end of the PDF; with two pages side by side, the right one's entry if it starts there).
    private func entryBeingRead() -> PDFOutline? {
        guard let state, let lines = pdfView?.readingLines, !lines.isEmpty else { return nil }
        return state.index.entry(lines: lines)
    }

    private func updateCurrentItem() {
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
        guard pdfView?.readingLines.isEmpty == false else { return }
        let item = entryBeingRead()
        guard item !== lastPositionItem else { return }
        lastPositionItem = item
        currentItem = item
        highlight(scrollToIt: true)
    }

    @objc private func buildIndexLater() {
        indexPending = false
        guard let state, isTracking else { return }
        _ = state.index
        updateCurrentItem()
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
                pdfView.goKeepingSideways(to: destination)
            } else if let action = item.action {
                pdfView.perform(action)
            }
        }
        // A jump ⌘[ can go back from.
        if let reader = pdfView as? ReaderView { reader.recordingJump(jump) } else { jump() }
        // Keep the clicked entry highlighted (it may share a page with others, or sit too near the end
        // to scroll to the top) until scrolling reaches a different entry.
        if !pdfView.readingLines.isEmpty { lastPositionItem = entryBeingRead() }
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

/// The bookmarks list: the contents rows' look. It takes keys once clicked: Return renames, ⌫ deletes, Esc gives the
/// keys back to the page.
@MainActor
final class BookmarkTableView: NSTableView {
    var onRename: ((Int) -> Void)?
    var onDelete: ((IndexSet) -> Void)?
    var onDone: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Inset the rows from the panel's edges, like the contents.
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        frame.origin.x += ContentsOutlineView.sideMargin
        frame.size.width = max(0, frame.size.width - 2 * ContentsOutlineView.sideMargin)
        return frame
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: if selectedRowIndexes.count == 1 { onRename?(selectedRow) }   // Return, Enter (one at a time)
        case 51, 117: if !selectedRowIndexes.isEmpty { onDelete?(selectedRowIndexes) }   // ⌫, ⌦: all selected
        case 53: onDone?()                                            // Esc
        default: super.keyDown(with: event)
        }
    }
}

/// What Undo needs to put a deleted bookmark back: the bookmark and how to find its PDF's entry, not the PDFDocument
/// (the undo list would keep a closed tab's pages in memory).
final class DeletedBookmark: NSObject {
    let bookmark: Bookmark
    let key: BookmarkKey
    /// Bookmarks made at the same spot that gave way when Undo put this one back (Redo brings them back).
    var displaced: [Bookmark] = []

    init(bookmark: Bookmark, key: BookmarkKey) {
        self.bookmark = bookmark
        self.key = key
    }
}

/// Outline view with the tab list's look: rows inset from the panel edges, with hover.
@MainActor
final class ContentsOutlineView: NSOutlineView {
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

/// A row's cell that shows whether the row is selected (contents entries, bookmarks, highlights).
@MainActor
protocol SelectableRowCell: AnyObject {
    var isSelected: Bool { get set }
}

/// Row background: the selected-tab gray for the current entry, a lighter gray on hover.
@MainActor
final class ContentsRowView: NSTableRowView {
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    override var isSelected: Bool {
        didSet { cells.forEach { $0.isSelected = isSelected } }
    }

    private var cells: [SelectableRowCell] { subviews.compactMap { $0 as? SelectableRowCell } }
    private var rowRect: NSRect { bounds.insetBy(dx: ContentsOutlineView.sideMargin, dy: 1) }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? SelectableRowCell)?.isSelected = isSelected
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
final class ContentsCellView: NSTableCellView, SelectableRowCell {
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

    /// `typesetsMath`: a bookmark's name, whose `$…$` math is typeset (contents entries are the PDF's own titles).
    func configure(title text: String, pageLabel: String, typesetsMath: Bool = false) {
        mathSource = typesetsMath ? text : nil
        title.stringValue = text
        title.toolTip = text
        page.stringValue = pageLabel
        refreshColors()
        layoutParts()
    }

    /// The name as typed, when its math is shown typeset.
    private var mathSource: String?
    private static let titleFont = NSFont.systemFont(ofSize: 13)

    var pageLabel: String { page.stringValue }

    /// The title becomes a text field (renaming a bookmark), all of it selected.
    func beginEditing(delegate: NSTextFieldDelegate) {
        if let mathSource { title.stringValue = mathSource }   // renaming shows the math as typed
        title.isEditable = true
        title.isSelectable = true
        title.drawsBackground = true
        title.backgroundColor = Theme.searchPanel
        title.textColor = Theme.selectedText
        title.delegate = delegate
        window?.makeFirstResponder(title)
        title.currentEditor()?.selectAll(nil)
    }

    /// Back to a plain title; returns what was typed.
    @discardableResult
    func endEditing() -> String {
        let typed = title.stringValue
        if mathSource != nil {
            mathSource = typed
            title.abortEditing()   // so the typeset name set next isn't replaced by the field editor's plain text
        }
        title.delegate = nil
        title.isEditable = false
        title.isSelectable = false
        title.drawsBackground = false
        refreshColors()
        return typed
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
        let titleHeight = min(height, title.intrinsicContentSize.height)
        let titleEnd = pageWidth > 0 ? page.frame.minX - 6 : bounds.width - 8
        title.frame = NSRect(x: 2, y: (height - titleHeight) / 2, width: max(0, titleEnd - 2), height: titleHeight)
    }

    private func refreshColors() {
        let color = isSelected ? Theme.selectedText : Theme.text
        if let mathSource, !title.isEditable, MathText.hasMath(mathSource) {
            let shown = NSMutableAttributedString(attributedString: MathText.attributed(
                mathSource, font: Self.titleFont, color: color, failedColor: Theme.dimText, oneLine: true,
                maxHeight: TabStripView.rowHeight - 2))
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail   // cut with "…", as a plain name is
            shown.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: shown.length))
            title.attributedStringValue = shown
        } else {
            title.textColor = color
        }
        page.textColor = isSelected ? Theme.text : Theme.dimText
    }
}
