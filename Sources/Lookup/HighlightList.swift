import AppKit
import PDFKit

// The contents panel's Highlights side: a PDF's highlights and free notes in page order. Each row: a bar in the
// highlight's colour, the highlighted text (up to two lines), its note under it (up to two lines), the printed page on
// the right. The one at the reading line is selected, as with bookmarks. Click: go there (⌘[ comes back). Return or
// double-click: the note box (on the page). ⌫: remove (⌘Z brings it back). Right-click: colours, copy, remove.

/// The "Clear All…" button under the panel's Bookmarks and Highlights lists: small, quiet, at the bottom left.
@MainActor
func makeClearAllButton(target: AnyObject, action: Selector, label: String) -> NSButton {
    let button = NSButton(title: "Clear All…", target: target, action: action)
    button.isBordered = false
    button.font = .systemFont(ofSize: 12)
    button.contentTintColor = Theme.dimText
    button.attributedTitle = NSAttributedString(string: "Clear All…", attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                                                .foregroundColor: Theme.dimText])
    button.toolTip = label
    button.setAccessibilityLabel(label)
    return button
}

/// How tall the strip under a list with a Clear All… button is.
let clearAllFooterHeight: CGFloat = 30

@MainActor
final class HighlightListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = HighlightTableView()
    private(set) lazy var clearButton = makeClearAllButton(target: self, action: #selector(clearAll(_:)),
                                                           label: "Clear all highlights and notes in this PDF")
    private let scroll = NSScrollView()
    let emptyLabel = NSTextField(wrappingLabelWithString: "")
    /// The list, in page order.
    private(set) var items: [HighlightItem] = []
    private var document: PDFDocument?
    private var key: BookmarkKey?
    private weak var pdfView: ReaderView?
    /// Whether the list is on screen (the panel shows this side): only then is the file read and followed.
    private(set) var isActive = false
    /// Changes came while it wasn't active: read again when it is.
    private var stale = true
    /// The item selected for the reading position (or the one last clicked), and the one the position last pointed
    /// at (a clicked one stays until the reading line reaches another).
    private var currentID: String?
    private var lastPositionID: String?

    private static let cellID = NSUserInterfaceItemIdentifier("HighlightCell")
    private static let rowID = NSUserInterfaceItemIdentifier("HighlightRow")

    override init(frame: NSRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("highlight"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.allowsMultipleSelection = true   // ⌘-click, ⇧-click, ⌘A; ⌫ deletes them all
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.doubleAction = #selector(rowDoubleClicked(_:))
        table.onEdit = { [weak self] row in self?.editNote(row) }
        table.onDelete = { [weak self] rows in self?.remove(rows) }
        table.onDone = { [weak self] in self?.giveKeysToPage() }
        table.menuFor = { [weak self] row in self?.menu(for: row) }
        table.setAccessibilityLabel("Highlights and notes")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 8, right: 0)
        addSubview(scroll)
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = Theme.dimText
        emptyLabel.alignment = .center
        addSubview(emptyLabel)
        addSubview(clearButton)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(storeChanged), name: HighlightStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(settingsChanged), name: Preferences.didChange, object: nil)
        center.addObserver(self, selector: #selector(shortcutsChanged), name: ShortcutStore.didChange, object: nil)
        center.addObserver(self, selector: #selector(mathChanged), name: MathText.didChange, object: nil)
        updateEmptyText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    nonisolated override var isFlipped: Bool { true }

    /// Going away (the panel switches side or closes): keys it has go back to the page.
    override var isHidden: Bool {
        willSet { if newValue, !isHidden { releaseKeys() } }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - clearAllFooterHeight))
        let buttonSize = clearButton.intrinsicContentSize
        clearButton.frame = NSRect(x: 14, y: bounds.height - clearAllFooterHeight + (clearAllFooterHeight - buttonSize.height) / 2,
                                   width: buttonSize.width, height: buttonSize.height)
        emptyLabel.preferredMaxLayoutWidth = max(0, bounds.width - 32)
        let height = emptyLabel.intrinsicContentSize.height
        emptyLabel.frame = NSRect(x: 16, y: 32, width: max(0, bounds.width - 32), height: height)
        if oldSize.width != bounds.width { table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<items.count)) }
    }

    // MARK: Showing a tab

    /// The PDF the panel shows, and the page view whose reading position it follows.
    func show(document: PDFDocument?, url: URL?, in pdfView: ReaderView?) {
        let sameDocument = document === self.document
        self.pdfView = pdfView
        guard !sameDocument else { if stale, isActive { reload() } else { updateCurrent() }; return }
        self.document = document
        key = document.flatMap { document in url.map { BookmarkKey(document: document.structure, url: $0) } }
        currentID = nil
        lastPositionID = nil
        items = []
        table.reloadData()
        stale = true
        if isActive { reload() }
        updateVisibility()
    }

    /// The panel shows this side (and is open) or not.
    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active, stale { reload() } else if active { updateCurrent() }
        updateVisibility()
    }

    @objc private func storeChanged() {
        if isActive { reload() } else { stale = true }
    }

    /// The colours the rows were drawn in.
    private var shownPalette = HighlightColors.current

    @objc private func settingsChanged() {
        guard HighlightColors.current != shownPalette else { return }   // only a colour change shows in the rows
        shownPalette = HighlightColors.current
        if isActive { table.reloadData(); highlightCurrent() } else { stale = true }
    }
    @objc private func shortcutsChanged() { updateEmptyText() }
    /// Notes' math draws differently (a TeX picture arrived, the math settings changed).
    @objc private func mathChanged() {
        if isActive { table.reloadData(); highlightCurrent() } else { stale = true }
    }

    /// Reads the PDF's highlights and notes afresh.
    func reload() {
        stale = false
        let file = key.flatMap { HighlightStore.shared.file(for: $0) }
        let document = document
        func rotation(_ page: Int) -> Int { document?.page(at: page)?.rotation ?? 0 }
        let chosen = ContentsPanelView.chosenIDs(table.selectedRowIndexes, of: items.map(\.id))
        items = HighlightLogic.inPageOrder((file?.highlights ?? []).map(HighlightItem.highlight) + (file?.notes ?? []).map(HighlightItem.note),
                                           rotation: rotation)
        table.reloadData()
        ContentsPanelView.keepChosen(chosen, ids: items.map(\.id), in: table)
        if let current = currentID, !items.contains(where: { $0.id == current }) {
            currentID = nil
            lastPositionID = nil
        }
        updateVisibility()
        updateCurrent()
    }

    private func updateVisibility() {
        let listed = isActive && document != nil && !stale
        scroll.isHidden = !listed || items.isEmpty
        clearButton.isHidden = scroll.isHidden
        if scroll.isHidden { releaseKeys() }
        emptyLabel.isHidden = !listed || !items.isEmpty
    }

    private func updateEmptyText() {
        let key = ShortcutStore.shared.shortcut(for: Commands.highlight)?.displayString
        emptyLabel.stringValue = "No highlights or notes yet. "
            + (key.map { "Select text and press \($0) to highlight it." } ?? "Select text and choose Edit ▸ Highlight.")
        needsLayout = true
        resizeSubviews(withOldSize: bounds.size)
    }

    // MARK: Following the reading position

    /// Selects the item at or above the reading line, or keeps the one just clicked until the line reaches another.
    func updateCurrent() {
        guard isActive, !stale, !items.isEmpty, let pdfView, let document else {
            if items.isEmpty { table.deselectAll(nil) }
            return
        }
        let here = HighlightLogic.item(in: items, at: pdfView.readingLines) { document.page(at: $0)?.rotation ?? 0 }?.id
        if here != lastPositionID {
            lastPositionID = here
            currentID = here
        }
        highlightCurrent()
    }

    private func highlightCurrent() {
        guard table.selectedRowIndexes.count <= 1 else { return }   // several chosen to delete: left alone
        guard let row = items.firstIndex(where: { $0.id == currentID }) else { table.deselectAll(nil); return }
        if table.selectedRow != row { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        table.scrollRowToVisible(row)
    }

    // MARK: Acting on a row

    private func target(_ row: Int) -> NoteTarget? {
        guard items.indices.contains(row) else { return nil }
        switch items[row] {
        case .highlight(let highlight): return .highlight(highlight.id)
        case .note(let note): return .note(note.id)
        }
    }

    /// Goes to the item (a little above its start, so what leads up to it shows too), as a jump ⌘[ undoes.
    func go(to row: Int) {
        guard items.indices.contains(row), let pdfView, let document else { return }
        let item = items[row]
        let page = document.page(at: item.page)
        let position = item.jumpPosition(rotation: page?.rotation ?? 0, box: page?.bounds(for: .cropBox) ?? .zero)
        pdfView.recordingJump { pdfView.go(to: position, applyingScale: false) }
        lastPositionID = HighlightLogic.item(in: items, at: pdfView.readingLines) { document.page(at: $0)?.rotation ?? 0 }?.id
        currentID = item.id
        highlightCurrent()
    }

    @objc private func rowClicked(_ sender: Any?) {
        // ⌘- or ⇧-click only selects (several, to delete them); a plain click goes there.
        if let flags = NSApp.currentEvent?.modifierFlags, !flags.intersection([.command, .shift]).isEmpty { return }
        guard table.clickedRow >= 0 else { return }
        go(to: table.clickedRow)
    }

    @objc private func rowDoubleClicked(_ sender: Any?) { editNote(table.clickedRow) }

    /// Return / double-click: the note box, on the page beside it.
    func editNote(_ row: Int) {
        guard let target = target(row), let pdfView else { return }
        // A double-click's first click went there already; Return or Edit Note… may be about one that's off screen.
        let doubleClicked = table.clickedRow == row
            && NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp].contains($0.type) && $0.clickCount >= 2 } == true
        if !doubleClicked { go(to: row) }
        pdfView.openNoteEditor(for: target)
    }

    /// Removes one (⌘Z puts it back).
    func remove(_ row: Int) {
        guard let target = target(row) else { return }
        pdfView?.remove(target)
    }

    /// ⌫: removes the selected ones; several at once are one undo step.
    func remove(_ rows: IndexSet) {
        guard rows.count > 1 else {
            if let row = rows.first { remove(row) }
            return
        }
        var change = HighlightChange()
        for row in rows where items.indices.contains(row) {
            switch items[row] {
            case .highlight(let highlight): change.removedHighlights.append(highlight.id)
            case .note(let note): change.removedNotes.append(note.id)
            }
        }
        pdfView?.applyHighlightChange(change, name: "Delete Highlights and Notes")
    }

    private func menu(for row: Int) -> NSMenu? {
        guard let target = target(row), items.indices.contains(row) else { return nil }
        let menu = NSMenu()
        let selected = table.selectedRowIndexes
        if selected.count > 1, selected.contains(row) {
            // Right-clicked among several selected: they go together.
            let item = NSMenuItem(title: "Delete \(selected.count) Selected", action: #selector(menuRemoveSelected(_:)), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            return menu
        }
        let edit = NSMenuItem(title: items[row].noteText == nil ? "Add Note…" : "Edit Note…", action: #selector(menuEdit(_:)), keyEquivalent: "")
        edit.tag = row
        edit.target = self
        menu.addItem(edit)
        if case .highlight(let highlight) = items[row] {
            let copy = NSMenuItem(title: "Copy Highlighted Text", action: #selector(menuCopy(_:)), keyEquivalent: "")
            copy.target = self
            copy.representedObject = highlight.text
            menu.addItem(copy)
        }
        let swatches = NSMenuItem()
        swatches.view = SwatchRowView(colors: Preferences.highlightColors, chosen: items[row].color) { [weak self] id in
            self?.pdfView?.recolor(target, to: id)
        }
        menu.addItem(swatches)
        let remove = NSMenuItem(title: target.isHighlight ? "Remove Highlight" : "Delete Note", action: #selector(menuRemove(_:)), keyEquivalent: "")
        remove.tag = row
        remove.target = self
        menu.addItem(remove)
        return menu
    }

    /// Clear All…: the window asks first (Edit ▸ Clear All Highlights and Notes…).
    @objc private func clearAll(_ sender: Any?) {
        NSApp.sendAction(#selector(ReaderWindowController.clearAllHighlights(_:)), to: nil, from: sender)
    }

    @objc private func menuEdit(_ sender: NSMenuItem) { editNote(sender.tag) }
    @objc private func menuRemove(_ sender: NSMenuItem) { remove(sender.tag) }
    @objc private func menuRemoveSelected(_ sender: NSMenuItem) { remove(table.selectedRowIndexes) }

    @objc private func menuCopy(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        let pasteboard = pdfView?.copyPasteboard ?? .general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func giveKeysToPage() {
        if let page = pdfView ?? (window?.windowController as? ReaderWindowController)?.selectedTab?.pdfView {
            window?.makeFirstResponder(page)
        }
    }

    /// The list is going away: keys it has go back to the page (else the window would keep them).
    func releaseKeys() {
        guard let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) else { return }
        giveKeysToPage()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard items.indices.contains(row) else { return 28 }
        let item = items[row]
        return HighlightCellView.height(of: item, pageLabel: document?.pageLabel(at: item.page) ?? "\(item.page + 1)",
                                        width: max(60, bounds.width - 2 * ContentsOutlineView.sideMargin))
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? HighlightCellView ?? {
            let cell = HighlightCellView()
            cell.identifier = Self.cellID
            return cell
        }()
        let item = items[row]
        let colors = Preferences.highlightColors
        let color = (colors.first { $0.id == item.color } ?? colors[0]).color
        cell.show(item, color: color, pageLabel: document?.pageLabel(at: item.page) ?? "\(item.page + 1)")
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let rowView = tableView.makeView(withIdentifier: Self.rowID, owner: nil) as? ContentsRowView { return rowView }
        let rowView = ContentsRowView()
        rowView.identifier = Self.rowID
        return rowView
    }
}

extension NoteTarget {
    var isHighlight: Bool { if case .highlight = self { true } else { false } }
}

/// The list: Return / Enter edits the note, ⌫ removes, Esc gives the keys back to the page; right-click menus per row.
@MainActor
final class HighlightTableView: NSTableView {
    var onEdit: ((Int) -> Void)?
    var onDelete: ((IndexSet) -> Void)?
    var onDone: (() -> Void)?
    var menuFor: ((Int) -> NSMenu?)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        frame.origin.x += ContentsOutlineView.sideMargin
        frame.size.width = max(0, frame.size.width - 2 * ContentsOutlineView.sideMargin)
        return frame
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: if selectedRowIndexes.count == 1 { onEdit?(selectedRow) }    // Return, Enter (one at a time)
        case 51, 117: if !selectedRowIndexes.isEmpty { onDelete?(selectedRowIndexes) }   // ⌫, ⌦: all selected
        case 53: onDone?()                                           // Esc
        default: super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        return row >= 0 ? menuFor?(row) : nil
    }
}

/// A row: the colour bar, the text (two lines at most), the note (two lines at most), the page.
@MainActor
final class HighlightCellView: NSTableCellView, SelectableRowCell {
    private let bar = NSView()
    private let text = NSTextField(wrappingLabelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let page = NSTextField(labelWithString: "")
    var isSelected = false { didSet { refreshColors() } }

    private static let textFont = NSFont.systemFont(ofSize: 12)
    private static let pageFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    /// The page label's width: as wide as the label ("xxviii", "A-123"), at least 34 pt so rows line up, at most 90.
    static func pageWidth(for label: String) -> CGFloat {
        let width = ceil((label as NSString).size(withAttributes: [.font: pageFont]).width) + 4
        return min(90, max(34, width))
    }
    private static let insets = NSEdgeInsets(top: 5, left: 12, bottom: 5, right: 4)

    override init(frame: NSRect) {
        super.init(frame: frame)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 1.5
        for label in [text, note] {
            label.font = Self.textFont
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byTruncatingTail
            label.cell?.truncatesLastVisibleLine = true
        }
        page.font = Self.pageFont
        page.alignment = .right
        for view in [bar, text, note, page] { addSubview(view) }
        textField = text
        refreshColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    nonisolated override var isFlipped: Bool { true }

    private var item: HighlightItem?

    func show(_ item: HighlightItem, color: ThemeColor, pageLabel: String) {
        self.item = item
        bar.layer?.backgroundColor = color.cgColor
        page.stringValue = pageLabel
        refreshColors()
        let (first, second) = Self.strings(for: item)
        setAccessibilityLabel([first, second.isEmpty ? nil : "Note: \(second)", "page \(pageLabel)"]
            .compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
        layoutParts()
    }

    /// The row's two texts as plain strings: the highlighted text (or a free note), and the note.
    private static func strings(for item: HighlightItem) -> (String, String) {
        switch item {
        case .highlight(let highlight): (HighlightExport.oneLine(highlight.text), item.noteText.map(HighlightExport.oneLine) ?? "")
        case .note: ("✎ " + (item.noteText.map(HighlightExport.oneLine) ?? "Empty note"), "")
        }
    }

    private static let noteColor = NSColor(srgbRed: 0.6, green: 0.76, blue: 1, alpha: 1)

    /// The texts as shown: a note's math typeset (the highlighted text is the PDF's own, never typeset).
    private static func attributed(for item: HighlightItem, selected: Bool) -> (NSAttributedString, NSAttributedString) {
        let (first, second) = strings(for: item)
        let textColor = selected ? Theme.selectedText : Theme.text
        let firstText: NSAttributedString
        if case .note = item {
            firstText = MathText.attributed(first, font: textFont, color: textColor, failedColor: Theme.dimText, oneLine: true)
        } else {
            firstText = NSAttributedString(string: first, attributes: [.font: textFont, .foregroundColor: textColor])
        }
        return (firstText, MathText.attributed(second, font: textFont, color: noteColor, failedColor: Theme.dimText, oneLine: true))
    }

    /// The row's height for `item` (its page shown as `pageLabel`) in a list `width` wide.
    static func height(of item: HighlightItem, pageLabel: String, width: CGFloat) -> CGFloat {
        let textWidth = max(20, width - insets.left - insets.right - pageWidth(for: pageLabel) - 6)
        let (first, second) = attributed(for: item, selected: false)
        let body = textHeight(first, width: textWidth) + (second.length == 0 ? 0 : 2 + textHeight(second, width: textWidth))
        return max(28, ceil(body + insets.top + insets.bottom))
    }

    /// A text's height, two lines at most: plain text measured quickly (a long list asks for every row's), text with
    /// formulas laid out (their pictures make lines taller).
    private static func textHeight(_ string: NSAttributedString, width: CGFloat) -> CGFloat {
        let line = ceil(textFont.ascender - textFont.descender + textFont.leading)
        guard string.length > 0 else { return line }
        if string.containsAttachments(in: NSRange(location: 0, length: string.length)) {
            return max(line, MathText.labelHeight(string, width: width, maxLines: 2))
        }
        let height = string.boundingRect(with: NSSize(width: width, height: 1000), options: [.usesLineFragmentOrigin]).height
        return min(2, max(1, (height / line).rounded())) * line
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutParts() }

    private func layoutParts() {
        let insets = Self.insets
        bar.frame = NSRect(x: 4, y: insets.top, width: 3, height: max(0, bounds.height - insets.top - insets.bottom))
        let pageHeight = page.intrinsicContentSize.height
        let pageWidth = Self.pageWidth(for: page.stringValue)
        page.frame = NSRect(x: bounds.width - pageWidth - insets.right, y: insets.top, width: pageWidth, height: pageHeight)
        let width = max(20, page.frame.minX - 6 - insets.left)
        let textHeight = Self.textHeight(text.attributedStringValue, width: width) + 1
        text.frame = NSRect(x: insets.left, y: insets.top, width: width, height: textHeight)
        let noteHeight = note.stringValue.isEmpty ? 0 : max(0, bounds.height - insets.bottom - text.frame.maxY - 2)
        note.frame = NSRect(x: insets.left, y: text.frame.maxY + 2, width: width, height: noteHeight)
    }

    private func refreshColors() {
        if let item {
            let (first, second) = Self.attributed(for: item, selected: isSelected)
            text.attributedStringValue = first
            note.attributedStringValue = second
            text.toolTip = Self.strings(for: item).0
        }
        page.textColor = isSelected ? Theme.text : Theme.dimText
    }
}
