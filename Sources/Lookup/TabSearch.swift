import AppKit

// MARK: - Matching

/// Something the search bar can find: an open tab, a recently opened PDF, a PDF in a search folder, or (⌘L) a
/// reader window.
struct TabSearchCandidate: Sendable {
    /// ⌘K lists tabs, recent and folder PDFs; ⌘L windows; ⌘; this PDF's bookmarks, highlights and notes, and contents
    /// entries.
    enum Kind: Sendable { case tab, recent, folder, window, bookmark, highlight, note, chapter }
    let title: String
    /// Matched like a folder (word starts), and shown dimmed after the title unless there's a `detail`, e.g.
    /// "~/Downloads/Books". For a window: the names of its tabs.
    let folder: String
    let kind: Kind
    let recency: UInt64      // larger = used more recently
    let isCurrent: Bool      // the tab on screen (or, for ⌘L, the window) where the search was opened
    /// Shown dimmed instead of `folder` (only shown, never matched): a window's tab count and tabs, or a tab's
    /// folder and the window it's in.
    var detail: String? = nil
    /// Shown dimmed at the row's right end (⌘;: the printed page).
    var trailing: String? = nil

    /// Whether `other` is the same PDF (or window) in a newer list of candidates.
    func isSame(as other: TabSearchCandidate) -> Bool {
        kind == other.kind && title == other.title && folder == other.folder
    }

    /// The folder holding `url`, with the home folder written as "~".
    static func folder(of url: URL) -> String {
        let path = url.deletingLastPathComponent().path
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

/// One line of results: which candidate, and which characters of its title matched (for bold).
struct TabSearchResult: Sendable, Equatable {
    let index: Int
    let titleRanges: [NSRange]
}

/// Ranks candidates for a query. Every space-separated word must match the title or the folder.
enum TabSearchMatcher {
    static func rank(_ query: String, _ candidates: [TabSearchCandidate]) -> [TabSearchResult] {
        let words = query.split(whereSeparator: \.isWhitespace).map { FoldedText(String($0)).chars }
        guard !words.isEmpty else {
            return candidates.indices.sorted { comesFirst(candidates, $0, $1) }
                .map { TabSearchResult(index: $0, titleRanges: []) }
        }
        let phrase = FoldedText(words.map { String($0) }.joined(separator: " ")).chars

        var scored: [(result: TabSearchResult, score: Int)] = []
        for (index, candidate) in candidates.enumerated() {
            let title = FoldedText(candidate.title)
            let folder = FoldedText(candidate.folder)
            var total = 0
            var ranges: [NSRange] = []
            var matchedAll = true
            for word in words {
                let inTitle = title.match(word, scattered: true)
                let inFolder = folder.match(word, scattered: false)
                let titleScore = inTitle.map { titleScoreFor($0.tier) } ?? 0
                let folderScore = inFolder.map { folderScoreFor($0.tier) } ?? 0
                guard titleScore > 0 || folderScore > 0 else { matchedAll = false; break }
                if let inTitle, titleScore >= folderScore {
                    total += titleScore
                    ranges += inTitle.ranges
                } else {
                    total += folderScore
                }
            }
            guard matchedAll else { continue }
            // Several words typed in order, as in the title: a little extra.
            if words.count > 1, let whole = title.match(phrase, scattered: false) {
                total += 20
                ranges += whole.ranges
            }
            scored.append((TabSearchResult(index: index, titleRanges: FoldedText.merged(ranges)), total))
        }
        return scored.sorted { a, b in
            a.score != b.score ? a.score > b.score : comesFirst(candidates, a.result.index, b.result.index)
        }.map(\.result)
    }

    private static func titleScoreFor(_ tier: FoldedText.Tier) -> Int {
        switch tier {
        case .prefix: 100
        case .wordStart: 80
        case .contiguous: 60
        case .scattered(let score): score
        }
    }

    private static func folderScoreFor(_ tier: FoldedText.Tier) -> Int {
        switch tier {
        case .prefix, .wordStart: 25
        case .contiguous: 15
        case .scattered: 0   // never used for folders: it would match nearly anything
        }
    }

    /// Order without a better reason: tabs, then recent PDFs, then PDFs from the search folders; within each,
    /// most recently used (or, for folder PDFs, most recently changed) first. The tab already on screen goes last
    /// among the tabs.
    private static func comesFirst(_ candidates: [TabSearchCandidate], _ a: Int, _ b: Int) -> Bool {
        let x = candidates[a], y = candidates[b]
        if x.kind != y.kind { return rank(x.kind) < rank(y.kind) }
        if x.isCurrent != y.isCurrent { return !x.isCurrent }
        if x.recency != y.recency { return x.recency > y.recency }
        return a < b
    }

    private static func rank(_ kind: TabSearchCandidate.Kind) -> Int {
        switch kind {
        case .tab: 0
        case .recent: 1
        case .folder: 2
        case .window: 3
        case .bookmark: 4   // ⌘;: bookmarks first, then highlights and notes, then the contents (in book order:
        case .highlight, .note: 5   // `recency` counts down)
        case .chapter: 6
        }
    }
}

/// Text folded for matching (case, accents and width ignored), one character at a time so every
/// folded character still knows where it came from in the original string.
struct FoldedText {
    enum Tier: Equatable {
        case prefix, wordStart, contiguous
        case scattered(Int)
    }

    private(set) var chars: [Character] = []
    private var source: [NSRange] = []      // the original character (UTF-16 range) each folded one came from
    private var wordStart: [Bool] = []

    init(_ string: String) {
        var previous: Character?
        for index in string.indices {
            let character = string[index]
            let range = NSRange(index..<string.index(after: index), in: string)
            let startsWord = previous.map { Self.isBoundary($0, character) } ?? true
            let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                                   locale: nil)
            for (offset, piece) in folded.enumerated() {
                chars.append(piece)
                source.append(range)
                wordStart.append(offset == 0 && startsWord)
            }
            previous = character
        }
    }

    /// A word starts after a non-alphanumeric character, at a lower-to-upper case change
    /// ("pdfReader"), or where letters meet digits ("chapter3").
    private static func isBoundary(_ previous: Character, _ current: Character) -> Bool {
        let previousIsAlnum = previous.isLetter || previous.isNumber
        let currentIsAlnum = current.isLetter || current.isNumber
        if !previousIsAlnum { return currentIsAlnum }
        if previous.isLowercase && current.isUppercase { return true }
        return (previous.isLetter && current.isNumber) || (previous.isNumber && current.isLetter)
    }

    /// Finds `word` (already folded): as a prefix, at a word start, anywhere contiguous, or (if
    /// `scattered`) as letters in order with gaps. Returns the best tier and the matched ranges.
    func match(_ word: [Character], scattered: Bool) -> (tier: Tier, ranges: [NSRange])? {
        guard !word.isEmpty, word.count <= chars.count else { return nil }
        var firstContiguous: Int?
        for start in 0...(chars.count - word.count) where chars[start..<(start + word.count)].elementsEqual(word) {
            let found = ranges(Array(start..<(start + word.count)))
            if start == 0 { return (.prefix, found) }
            if wordStart[start] { return (.wordStart, found) }
            if firstContiguous == nil { firstContiguous = start }
        }
        if let start = firstContiguous { return (.contiguous, ranges(Array(start..<(start + word.count)))) }
        guard scattered else { return nil }

        var positions: [Int] = []
        var next = 0
        for (index, character) in chars.enumerated() where next < word.count && character == word[next] {
            positions.append(index)
            next += 1
        }
        guard next == word.count else { return nil }
        let wordStarts = positions.filter { wordStart[$0] }.count
        let adjacent = zip(positions, positions.dropFirst()).filter { $1 == $0 + 1 }.count
        return (.scattered(min(55, 30 + 4 * wordStarts + 2 * adjacent)), ranges(positions))
    }

    private func ranges(_ positions: [Int]) -> [NSRange] {
        Self.merged(positions.map { source[$0] })
    }

    /// Sorted, with duplicates dropped and touching ranges joined.
    static func merged(_ ranges: [NSRange]) -> [NSRange] {
        var result: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = result.last, range.location <= NSMaxRange(last) {
                result[result.count - 1] = NSUnionRange(last, range)
            } else {
                result.append(range)
            }
        }
        return result
    }
}

// MARK: - The search bar

/// How the search bar looks: tune by eye here, then `./build.sh` and reopen Lookup.
/// (The panels' color, border and corner roundness are `Theme.searchPanel`, `panelBorder`, `searchCornerRadius`.)
@MainActor
private enum Look {
    // Window behind the bar
    static let blurMaterial: NSVisualEffectView.Material = .fullScreenUI
    static let blurAlpha: CGFloat = 0.7          // how much blur: 0 = none, 1 = full
    static let dim: CGFloat = 0.30               // darkening: 0 = none, 1 = black
    // Darkening used instead when Reduce Transparency is on: pure white behind becomes #575757 (≈ 0.659).
    static let dimWithoutBlur: CGFloat = 1 - CGFloat(0x57) / 255

    // Glow around the search field
    static let glowColor = NSColor.white
    static let glowOpacity: CGFloat = 0.1       // strength: 0 = none, 1 = bright
    static let glowRadius: CGFloat = 14          // how far it spreads, in points

    // Size
    static let widthFraction: CGFloat = 0.5      // share of the window's width…
    static let minWidth: CGFloat = 360           // …but at least this
    static let maxWidth: CGFloat = 640           // …and at most this
    static let sideMargin: CGFloat = 24          // never closer than this to the window's sides
    static let fieldHeight: CGFloat = 50         // the search field's height, in points
    static let gap: CGFloat = 8                  // between the field and the results

    // Where the middle of the search field sits, as a share of the window's height: 0.5 = the window's
    // center, smaller = higher. The results hang below it; the field stays put as they grow or shrink.
    static let verticalPosition: CGFloat = 0.5
    static let edgeMargin: CGFloat = 16          // never closer than this to the title bar or the bottom

    // Text and icons
    static let fieldFontSize: CGFloat = 18
    static let magnifierSize: CGFloat = 16
    static let titleFontSize: CGFloat = 13       // result titles (and "No matches")
    static let detailFontSize: CGFloat = 12      // the folder after each title
    static let rowIconSize: CGFloat = 14

    // Results list
    static let rowHeight: CGFloat = 36
    static let maxRows = 8                       // more results than this scroll
    static let listPadding: CGFloat = 6          // above the first row and below the last
}

/// The ⌘K search bar (and ⌘L, the same bar listing windows): a field at `Look.verticalPosition` of the window's
/// height (its middle, by default) with the results below, over a darkened, slightly blurred window. Lives on top of `ReaderContentView` while open.
@MainActor
final class TabSearchView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    /// Called with the index (into the candidates given to `begin`) of the chosen result.
    var onChoose: ((Int) -> Void)?
    var onDismiss: (() -> Void)?

    /// Space at the top taken by the window's title bar.
    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { layoutPanels() } }
    }

    let field = NSTextField()
    private let fieldPanel = NSView()
    private let magnifier = NSImageView()
    private let listPanel = NSView()
    private let scrollView = NSScrollView()
    private let table = TabSearchTableView()
    private let emptyLabel = NSTextField(labelWithString: "No matches")
    private var backdrop: NSView?
    private let dim = ColorView(color: .black)

    private var candidates: [TabSearchCandidate] = []
    private(set) var results: [TabSearchResult] = []
    /// What the list says when there's nothing to search at all (nil: "No matches").
    private var nothingToSearch: String?

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Blur and dim everything behind. The panels are siblings above the effect view, not inside
        // it, so its vibrancy doesn't wash out their text.
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(Look.dimWithoutBlur).cgColor
        } else {
            let blur = NSVisualEffectView()
            blur.blendingMode = .withinWindow
            blur.material = Look.blurMaterial
            blur.state = .active
            blur.alphaValue = Look.blurAlpha
            addSubview(blur)
            backdrop = blur
            dim.layer?.backgroundColor = NSColor.black.withAlphaComponent(Look.dim).cgColor
        }
        addSubview(dim)

        configurePanel(fieldPanel)
        // The soft glow around the search field. It goes through the view's `shadow`: AppKit manages the
        // layer of a layer-backed view and keeps its shadow opacity at 0 unless the view has a shadow, so
        // setting the layer's shadow directly draws nothing. The glow lies outside the panel, so the panel
        // mustn't clip to its bounds either.
        let glow = NSShadow()
        glow.shadowColor = Look.glowColor.withAlphaComponent(Look.glowOpacity)
        glow.shadowBlurRadius = Look.glowRadius
        glow.shadowOffset = .zero
        fieldPanel.shadow = glow
        fieldPanel.clipsToBounds = false
        addSubview(fieldPanel)

        magnifier.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        magnifier.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: Look.magnifierSize, weight: .regular)
        magnifier.contentTintColor = Theme.dimText
        fieldPanel.addSubview(magnifier)

        let font = NSFont.systemFont(ofSize: Look.fieldFontSize)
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
            string: "Search tabs and recent PDFs", attributes: [.font: font, .foregroundColor: Theme.dimText])
        field.setAccessibilityLabel("Search tabs and recent PDFs")
        field.delegate = self
        fieldPanel.addSubview(field)

        configurePanel(listPanel)
        addSubview(listPanel)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Look.rowHeight
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.refusesFirstResponder = true      // typing stays in the field
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.setAccessibilityLabel("Results")

        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScrollElasticity = .none
        listPanel.addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: Look.titleFontSize)
        emptyLabel.textColor = Theme.dimText
        listPanel.addSubview(emptyLabel)

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func configurePanel(_ panel: NSView) {
        panel.wantsLayer = true
        panel.layer?.backgroundColor = Theme.searchPanel.cgColor
        panel.layer?.cornerRadius = Theme.searchCornerRadius
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = Theme.panelBorder.cgColor
    }

    // MARK: Showing

    /// Swaps in a new list of candidates (a folder scan finished) while keeping what's typed, and the highlight on
    /// the same PDF if it's still listed (it mustn't jump to the top under the reader, who may be about to press
    /// Return).
    func replaceCandidates(_ candidates: [TabSearchCandidate]) {
        let chosen = highlighted
        self.candidates = candidates
        updateResults(keeping: chosen)
    }

    /// Starts a search over `candidates`, with an empty field: `selecting` is the candidate highlighted first (else
    /// the top one), `nothingToSearch` what the list says if there are no candidates at all.
    func begin(_ candidates: [TabSearchCandidate], selecting: Int? = nil, nothingToSearch: String? = nil) {
        self.candidates = candidates
        self.nothingToSearch = nothingToSearch
        field.stringValue = ""
        updateResults()
        if let selecting, let row = results.firstIndex(where: { $0.index == selecting }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
    }

    /// The row highlighted now, what's listed and what the empty list says (checks).
    var highlightedRow: Int { table.selectedRow }
    var listed: [TabSearchCandidate] { candidates }
    var emptyText: String { emptyLabel.stringValue }

    /// The grey hint in the empty field (and its accessibility label).
    func setPlaceholder(_ text: String) {
        field.placeholderAttributedString = NSAttributedString(
            string: text, attributes: [.font: NSFont.systemFont(ofSize: Look.fieldFontSize), .foregroundColor: Theme.dimText])
        field.setAccessibilityLabel(text)
    }

    /// Puts the cursor in the field. Call once the view is in its window.
    func focusField() {
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.inlinePredictionType = .no
    }

    /// Drops what it was showing (it keeps no references to tabs).
    func reset() {
        candidates = []
        results = []
        table.reloadData()
    }

    /// Ranks the candidates for what's typed and highlights the best match, or `keeping` if it's still listed.
    private func updateResults(keeping kept: TabSearchCandidate? = nil) {
        results = TabSearchMatcher.rank(field.stringValue, candidates)
        table.reloadData()
        if !results.isEmpty {
            let row = kept.flatMap { kept in results.firstIndex { candidates[$0.index].isSame(as: kept) } } ?? 0
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        layoutPanels()
    }

    /// The highlighted result's candidate.
    var highlighted: TabSearchCandidate? {
        results.indices.contains(table.selectedRow) ? candidates[results[table.selectedRow].index] : nil
    }

    // MARK: Layout

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutPanels()
    }

    private func layoutPanels() {
        let bounds = self.bounds
        backdrop?.frame = bounds
        dim.frame = bounds

        let width = min(min(Look.maxWidth, max(Look.minWidth, bounds.width * Look.widthFraction)),
                        bounds.width - 2 * Look.sideMargin)
        let x = ((bounds.width - width) / 2).rounded()
        // The field's middle goes at `verticalPosition` of the window's height (kept clear of the title bar
        // and the bottom); the results hang below it, so the field doesn't move as they change.
        let highest = topInset + Look.edgeMargin
        let lowest = max(highest, bounds.height - Look.edgeMargin - Look.fieldHeight)
        let fieldY = min(max(highest, (bounds.height * Look.verticalPosition - Look.fieldHeight / 2).rounded()), lowest)
        fieldPanel.frame = NSRect(x: x, y: fieldY, width: width, height: Look.fieldHeight)
        fieldPanel.layer?.shadowPath = CGPath(roundedRect: fieldPanel.bounds, cornerWidth: Theme.searchCornerRadius,
                                              cornerHeight: Theme.searchCornerRadius, transform: nil)
        let iconBox = Look.magnifierSize + 2, inset: CGFloat = 18
        magnifier.frame = NSRect(x: inset, y: (Look.fieldHeight - iconBox) / 2, width: iconBox, height: iconBox)
        let textX = inset + iconBox + 10
        let fieldHeight = field.intrinsicContentSize.height
        field.frame = NSRect(x: textX, y: ((Look.fieldHeight - fieldHeight) / 2).rounded(), width: max(0, width - textX - inset),
                             height: fieldHeight)

        let rows = max(results.count, 1)   // one row's worth for "No matches"
        let listY = fieldY + Look.fieldHeight + Look.gap
        // Whole rows only: as many as fit above the bottom margin; the rest scroll.
        let roomForRows = Int((bounds.height - listY - Look.edgeMargin - 2 * Look.listPadding) / Look.rowHeight)
        let shownRows = max(0, min(rows, Look.maxRows, roomForRows))
        let listHeight = shownRows == 0 ? 0 : CGFloat(shownRows) * Look.rowHeight + 2 * Look.listPadding
        listPanel.frame = NSRect(x: x, y: listY, width: width, height: listHeight)
        listPanel.isHidden = shownRows == 0
        scrollView.frame = NSRect(x: 0, y: Look.listPadding, width: width, height: max(0, listHeight - 2 * Look.listPadding))
        emptyLabel.isHidden = !results.isEmpty
        emptyLabel.stringValue = candidates.isEmpty ? (nothingToSearch ?? "No matches") : "No matches"
        let labelHeight = emptyLabel.intrinsicContentSize.height
        emptyLabel.frame = NSRect(x: 20, y: (listHeight - labelHeight) / 2, width: max(0, width - 40), height: labelHeight)
    }

    // MARK: Mouse

    /// Clicks outside the two panels land here (not on the page behind) and close the search.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        if fieldPanel.frame.contains(local) || (!listPanel.isHidden && listPanel.frame.contains(local)) {
            return super.hitTest(point)
        }
        return self
    }

    /// Clicks outside the panels close the search. A click on a panel's margin (around the text, beside the
    /// magnifier, the list's padding) reaches here too, through the responder chain: it keeps the search, and in
    /// the box the cursor stays in the field.
    override func mouseDown(with event: NSEvent) {
        if isOnPanel(event) {
            if field.currentEditor() == nil, fieldPanel.frame.contains(convert(event.locationInWindow, from: nil)) { focusField() }
            return
        }
        onDismiss?()
    }
    override func rightMouseDown(with event: NSEvent) { if !isOnPanel(event) { onDismiss?() } }

    private func isOnPanel(_ event: NSEvent) -> Bool {
        let local = convert(event.locationInWindow, from: nil)
        return fieldPanel.frame.contains(local) || (!listPanel.isHidden && listPanel.frame.contains(local))
    }
    override func scrollWheel(with event: NSEvent) {}           // the page behind doesn't scroll
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    @objc private func rowClicked(_ sender: Any?) {
        let row = table.clickedRow
        guard results.indices.contains(row) else { return }
        onChoose?(results[row].index)
    }

    // MARK: Keys (the field has focus)

    func controlTextDidChange(_ notification: Notification) {
        updateResults()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }   // an input method is composing: let it finish
        let page = max(1, Int(scrollView.contentView.bounds.height / Look.rowHeight) - 1)
        switch selector {
        case #selector(moveUp(_:)), #selector(insertBacktab(_:)):
            moveSelection(by: -1)
        case #selector(moveDown(_:)), #selector(insertTab(_:)):
            moveSelection(by: 1)
        case #selector(scrollPageUp(_:)), #selector(pageUp(_:)):
            moveSelection(by: -page)
        case #selector(scrollPageDown(_:)), #selector(pageDown(_:)):
            moveSelection(by: page)
        case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)), #selector(insertLineBreak(_:)):
            chooseSelected()
        case #selector(cancelOperation(_:)):
            onDismiss?()   // Esc closes, whatever is typed
        default:
            return false
        }
        return true
    }

    private func moveSelection(by step: Int) {
        guard !results.isEmpty else { return }
        let current = table.selectedRow
        let row = current < 0 ? (step > 0 ? 0 : results.count - 1) : min(max(current + step, 0), results.count - 1)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func chooseSelected() {
        let row = table.selectedRow
        guard results.indices.contains(row) else { NSSound.beep(); return }
        onChoose?(results[row].index)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("TabSearchCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? TabSearchCellView ?? {
            let cell = TabSearchCellView()
            cell.identifier = id
            return cell
        }()
        let result = results[row]
        let candidate = candidates[result.index]
        let symbol = switch candidate.kind {
        case .tab: "doc.text"
        case .recent: "clock"
        case .folder: "folder"
        case .window: "macwindow"
        case .bookmark: "bookmark"
        case .highlight: "highlighter"
        case .note: "note.text"
        case .chapter: "list.bullet.indent"
        }
        cell.configure(title: candidate.title, matched: result.titleRanges,
                       detail: candidate.detail ?? (candidate.kind == .recent ? "Recent · \(candidate.folder)" : candidate.folder),
                       symbol: symbol,
                       // A folder path says the most at its end; a window's list of tabs (or a chapter's name) at its start.
                       cutsEnd: [.window, .chapter, .highlight, .note].contains(candidate.kind),
                       trailing: candidate.trailing ?? "")
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("TabSearchRow")
        if let row = tableView.makeView(withIdentifier: id, owner: nil) as? TabSearchRowView { return row }
        let rowView = TabSearchRowView()
        rowView.identifier = id
        return rowView
    }
}

/// Results list: the row under the pointer gets selected when the mouse really moves (not when
/// rows scroll or change under a resting pointer).
@MainActor
private final class TabSearchTableView: NSTableView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseMoved(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, row != selectedRow { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Rounded highlight for the selected result, like the tab and contents lists.
@MainActor
private final class TabSearchRowView: NSTableRowView {
    override var isSelected: Bool {
        didSet { subviews.compactMap { $0 as? TabSearchCellView }.forEach { $0.isSelected = isSelected } }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? TabSearchCellView)?.isSelected = isSelected
    }

    override func drawSelection(in dirtyRect: NSRect) {
        Theme.selectedRow.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: Theme.rowCornerRadius, yRadius: Theme.rowCornerRadius).fill()
    }
}

/// One result: icon, title (matched letters in bold), and the folder dimmed after it.
@MainActor
private final class TabSearchCellView: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let trailing = NSTextField(labelWithString: "")
    private var plainTitle = ""
    private var matched: [NSRange] = []

    var isSelected = false {
        didSet { if isSelected != oldValue { refresh() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: Look.rowIconSize, weight: .regular)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        detail.font = .systemFont(ofSize: Look.detailFontSize)
        detail.lineBreakMode = .byTruncatingHead      // the end of a folder path says the most (see `configure`)
        detail.maximumNumberOfLines = 1
        trailing.font = .monospacedDigitSystemFont(ofSize: Look.detailFontSize, weight: .regular)
        trailing.alignment = .right
        [icon, title, detail, trailing].forEach(addSubview)
        textField = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title text: String, matched ranges: [NSRange], detail folder: String, symbol: String, cutsEnd: Bool,
                   trailing end: String = "") {
        plainTitle = text
        matched = ranges
        detail.lineBreakMode = cutsEnd ? .byTruncatingTail : .byTruncatingHead
        detail.stringValue = folder
        trailing.stringValue = end
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        setAccessibilityLabel("\(text), \(folder)")
        refresh()
    }

    /// One line, cut short with "…" if it must be: an attributed string otherwise brings its own
    /// (wrapping) line breaking, and the second line just disappears.
    private static let oneLine: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private func refresh() {
        let base = isSelected ? Theme.selectedText : Theme.text
        let text = NSMutableAttributedString(string: plainTitle, attributes: [
            .font: NSFont.systemFont(ofSize: Look.titleFontSize), .foregroundColor: base, .paragraphStyle: Self.oneLine,
        ])
        let length = (plainTitle as NSString).length
        for range in matched where NSMaxRange(range) <= length {
            text.addAttributes([.font: NSFont.systemFont(ofSize: Look.titleFontSize, weight: .semibold), .foregroundColor: Theme.selectedText], range: range)
        }
        title.attributedStringValue = text
        detail.textColor = isSelected ? Theme.text : Theme.dimText
        trailing.textColor = detail.textColor
        icon.contentTintColor = base
        layoutParts()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutParts()
    }

    private func layoutParts() {
        let height = bounds.height, width = bounds.width
        let iconBox = Look.rowIconSize + 2
        icon.frame = NSRect(x: 18, y: (height - iconBox) / 2, width: iconBox, height: iconBox)
        let titleSize = title.intrinsicContentSize
        let trailingWidth = trailing.stringValue.isEmpty ? 0 : ceil(trailing.intrinsicContentSize.width) + 4
        let trailingHeight = trailing.intrinsicContentSize.height
        trailing.frame = NSRect(x: width - 18 - trailingWidth, y: (height - trailingHeight) / 2, width: trailingWidth, height: trailingHeight)
        let textX = 18 + iconBox + 10, end = width - 18 - (trailingWidth > 0 ? trailingWidth + 10 : 0)
        // The title gets what it needs, up to 70% of the row; the folder takes the rest. A label exactly
        // as wide as its text cuts off the end, so give it a little room.
        let titleWidth = min(ceil(titleSize.width) + 4, max(0, (end - textX) * 0.7))
        title.frame = NSRect(x: textX, y: (height - titleSize.height) / 2, width: titleWidth, height: titleSize.height)
        let detailX = textX + titleWidth + 10
        let detailHeight = detail.intrinsicContentSize.height
        detail.frame = NSRect(x: detailX, y: (height - detailHeight) / 2, width: max(0, end - detailX), height: detailHeight)
    }
}
