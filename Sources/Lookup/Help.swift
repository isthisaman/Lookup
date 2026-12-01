import AppKit

// Lookup Help (Help ▸ Lookup Help, ⌘?). The text is Resources/Help.md, read the first time Help opens or Help ▸
// Search is used, never at launch. Shortcuts in it are drawn as they're set now, and a topic about a Settings page
// ends with a Customize box built from the same `SettingsList` as that page.

// MARK: - The text

/// One topic: a "# Title {#id settings=page}" section of Help.md.
struct HelpTopic: Sendable, Equatable {
    let id: String
    let title: String
    /// A `SettingsPage` raw value: the topic ends with that page's settings.
    let settingsPage: String?
    let blocks: [HelpBlock]
}

enum HelpBlock: Sendable, Equatable {
    case heading(String)
    case paragraph(String)
    case bullet(String)
    /// Every command with its current shortcut.
    case shortcutTable
}

/// A piece of a line of Help text.
enum HelpSpan: Sendable, Equatable {
    case text(String)
    case bold(String)
    /// `Esc`: a key, drawn like a key cap.
    case key(String)
    /// {find}: a command (by `Command.id`), drawn as its current shortcut.
    case command(String)
    /// [words](help:find) or [words](settings:tabs).
    case link(String, to: String)
}

enum HelpDocument {
    /// The topics of Help.md, read on first use (from any thread).
    static let bundled: [HelpTopic] = load()

    static func topic(_ id: String) -> HelpTopic? { bundled.first { $0.id == id } }

    /// The topic that ends with `page`'s settings.
    static func topicID(for page: SettingsPage) -> String? {
        bundled.first { $0.settingsPage == page.rawValue }?.id
    }

    /// Help.md from the app bundle; checks built straight from the sources read Resources/Help.md instead.
    static func load() -> [HelpTopic] {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Help.md").standardized
        for url in [Bundle.main.url(forResource: "Help", withExtension: "md"), source].compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { return parse(text) }
        }
        return [HelpTopic(id: "missing", title: "Lookup Help", settingsPage: nil,
                          blocks: [.paragraph("The help text (Help.md) is missing from the app.")])]
    }

    static func parse(_ markdown: String) -> [HelpTopic] {
        var topics: [HelpTopic] = []
        var heading: (title: String, id: String, page: String?)?
        var blocks: [HelpBlock] = []
        var paragraph: [String] = []
        var inComment = false

        func endParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph = []
        }
        func endTopic() {
            endParagraph()
            if let heading { topics.append(HelpTopic(id: heading.id, title: heading.title, settingsPage: heading.page, blocks: blocks)) }
            blocks = []
        }

        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if inComment || line.hasPrefix("<!--") {
                inComment = !line.contains("-->")
                continue
            }
            if raw.hasPrefix("# ") {
                endTopic()
                heading = parseHeading(String(raw.dropFirst(2)))
            } else if heading == nil {
                continue   // notes before the first topic
            } else if raw.hasPrefix("## ") {
                endParagraph()
                blocks.append(.heading(String(raw.dropFirst(3)).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") {
                endParagraph()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else if line == "{{shortcuts}}" {
                endParagraph()
                blocks.append(.shortcutTable)
            } else if line.isEmpty {
                endParagraph()
            } else if raw.first == " ", paragraph.isEmpty, case .bullet(let text)? = blocks.last {
                blocks[blocks.count - 1] = .bullet(text + " " + line)   // an indented line continues the bullet
            } else {
                paragraph.append(line)
            }
        }
        endTopic()
        return topics
    }

    /// "Tabs and the sidebar {#tabs settings=tabs}" → title, id, settings page.
    private static func parseHeading(_ text: String) -> (title: String, id: String, page: String?) {
        var title = text.trimmingCharacters(in: .whitespaces)
        var id: String?, page: String?
        if title.hasSuffix("}"), let open = title.range(of: "{#", options: .backwards) {
            let parts = title[open.upperBound..<title.index(before: title.endIndex)].split(separator: " ")
            id = parts.first.map(String.init)
            for part in parts.dropFirst() where part.hasPrefix("settings=") {
                page = String(part.dropFirst("settings=".count))
            }
            title = String(title[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        let slug = title.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return (title, id ?? slug, page)
    }

    /// Splits a line into text, **bold**, `keys`, {commands} and [links](to).
    static func spans(_ text: String) -> [HelpSpan] {
        var result: [HelpSpan] = []
        var plain = ""
        func emit(_ span: HelpSpan) {
            if !plain.isEmpty { result.append(.text(plain)); plain = "" }
            result.append(span)
        }
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            let next = text.index(after: index)
            if rest.hasPrefix("**"), let close = text.range(of: "**", range: text.index(index, offsetBy: 2)..<text.endIndex) {
                emit(.bold(String(text[text.index(index, offsetBy: 2)..<close.lowerBound])))
                index = close.upperBound
                continue
            }
            if rest.hasPrefix("`"), let close = text[next...].firstIndex(of: "`") {
                emit(.key(String(text[next..<close])))
                index = text.index(after: close)
                continue
            }
            if rest.hasPrefix("{"), let close = text[next...].firstIndex(of: "}") {
                let name = text[next..<close]
                if !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
                    emit(.command(String(name)))
                    index = text.index(after: close)
                    continue
                }
            }
            if rest.hasPrefix("["), let middle = text.range(of: "](", range: next..<text.endIndex),
               let close = text[middle.upperBound...].firstIndex(of: ")") {
                emit(.link(String(text[next..<middle.lowerBound]), to: String(text[middle.upperBound..<close])))
                index = text.index(after: close)
                continue
            }
            plain.append(text[index])
            index = next
        }
        if !plain.isEmpty { result.append(.text(plain)) }
        return result
    }

    /// A topic's words without markup or shortcuts, for Help ▸ Search (which may run off the main thread).
    static func plainText(_ topic: HelpTopic) -> String {
        var lines = [topic.title]
        for block in topic.blocks {
            switch block {
            case .heading(let text), .paragraph(let text), .bullet(let text):
                lines.append(spans(text).map { span in
                    switch span {
                    case .text(let text), .bold(let text), .key(let text), .link(let text, _): text
                    case .command: ""
                    }
                }.joined())
            case .shortcutTable:
                break
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Matching for the Help window's search field and Help ▸ Search: every word must appear, capitals and accents
/// ignored.
enum HelpSearch {
    static let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ query: String, in text: String) -> Bool {
        let words = words(query)
        return !words.isEmpty && words.allSatisfy { text.range(of: $0, options: options) != nil }
    }

    /// Where the query's words are in `text`, in order.
    static func ranges(of query: String, in text: String) -> [NSRange] {
        let string = text as NSString
        var found: [NSRange] = []
        for word in words(query) {
            var start = 0
            while start < string.length {
                let range = string.range(of: word, options: options, range: NSRange(location: start, length: string.length - start))
                guard range.location != NSNotFound else { break }
                found.append(range)
                start = range.location + max(range.length, 1)
            }
        }
        return found.sorted { $0.location < $1.location }
    }

    /// The topics that match, those with every word in the title first, otherwise in Help.md's order.
    static func topics(_ topics: [HelpTopic], matching query: String, text: (HelpTopic) -> String) -> [HelpTopic] {
        let hits = topics.filter { matches(query, in: $0.title + "\n" + text($0)) }
        return hits.filter { matches(query, in: $0.title) } + hits.filter { !matches(query, in: $0.title) }
    }
}

// MARK: - Drawing the text

@MainActor
enum HelpRenderer {
    private static let bodySize: CGFloat = 13
    private static let linkSchemes = ["help": "lookup-help:", "settings": "lookup-settings:"]

    /// What {id} shows: the command's shortcut (as a key) or, with none, where it is in the menus.
    static func command(_ id: String) -> (text: String, isShortcut: Bool)? {
        guard let command = Commands.all.first(where: { $0.id == id }) else { return nil }
        if let shortcut = ShortcutStore.shared.shortcut(for: command) { return (shortcut.displayString, true) }
        return (ShortcutStore.shared.menuPath(for: command) ?? command.title, false)
    }

    /// The topic as styled text, with the words of `query` highlighted.
    static func text(for topic: HelpTopic, highlighting query: String = "") -> NSAttributedString {
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: topic.title + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 22, weight: .bold), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style { $0.paragraphSpacing = 10 },
        ]))
        for block in topic.blocks {
            switch block {
            case .heading(let text):
                out.append(line(text, font: .systemFont(ofSize: 15, weight: .semibold), style: style {
                    $0.paragraphSpacingBefore = 8
                    $0.paragraphSpacing = 4
                }))
            case .paragraph(let text):
                out.append(line(text, style: style {
                    $0.lineSpacing = 2
                    $0.paragraphSpacing = 8
                }))
            case .bullet(let text):
                out.append(line("•\t" + text, style: style {
                    $0.lineSpacing = 2
                    $0.paragraphSpacing = 4
                    $0.headIndent = 18
                    $0.firstLineHeadIndent = 4
                    $0.tabStops = [NSTextTab(textAlignment: .left, location: 18)]
                }))
            case .shortcutTable:
                out.append(shortcutTable())
            }
        }
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        for range in HelpSearch.ranges(of: query, in: out.string) {
            out.addAttributes([.backgroundColor: NSColor.findHighlightColor, .foregroundColor: NSColor.black], range: range)
        }
        return out
    }

    private static func style(_ configure: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        configure(style)
        return style
    }

    /// One paragraph of Help text, ending in a newline.
    private static func line(_ text: String, font: NSFont = .systemFont(ofSize: bodySize),
                             style: NSParagraphStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        for span in HelpDocument.spans(text) {
            switch span {
            case .text(let text):
                out.append(NSAttributedString(string: text, attributes: base))
            case .bold(let text):
                out.append(NSAttributedString(string: text, attributes: base.merging([.font: NSFont.boldSystemFont(ofSize: font.pointSize)]) { $1 }))
            case .key(let text):
                out.append(key(text))
            case .command(let id):
                if let command = command(id) {
                    out.append(command.isShortcut ? key(command.text)
                        : NSAttributedString(string: command.text, attributes: base.merging([.font: NSFont.boldSystemFont(ofSize: font.pointSize)]) { $1 }))
                } else {
                    out.append(NSAttributedString(string: "{\(id)}", attributes: base))   // the checks catch these
                }
            case .link(let text, let target):
                let parts = target.split(separator: ":", maxSplits: 1).map(String.init)
                var attributes = base
                if parts.count == 2, let scheme = linkSchemes[parts[0]], let url = URL(string: scheme + parts[1]) {
                    attributes[.link] = url
                }
                out.append(NSAttributedString(string: text, attributes: attributes))
            }
        }
        out.append(NSAttributedString(string: "\n", attributes: base))
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// A key or shortcut, set off like a key cap.
    private static func key(_ text: String) -> NSAttributedString {
        NSAttributedString(string: "\u{2009}\(text)\u{2009}", attributes: [
            .font: NSFont.systemFont(ofSize: bodySize - 1, weight: .medium),
            .foregroundColor: NSColor.labelColor,
            .backgroundColor: NSColor.quaternaryLabelColor,
        ])
    }

    /// Every command under its group's name, with the shortcut it has now.
    private static func shortcutTable() -> NSAttributedString {
        let out = NSMutableAttributedString()
        let groupStyle = style {
            $0.paragraphSpacingBefore = 10
            $0.paragraphSpacing = 4
        }
        let rowStyle = style {
            $0.paragraphSpacing = 3
            $0.tabStops = [NSTextTab(textAlignment: .left, location: 290)]
        }
        for group in Commands.groups {
            out.append(NSAttributedString(string: group.title + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: bodySize, weight: .semibold), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: groupStyle,
            ]))
            for command in group.commands {
                let row = NSMutableAttributedString(string: command.settingsTitle + "\t", attributes: [
                    .font: NSFont.systemFont(ofSize: bodySize), .foregroundColor: NSColor.labelColor,
                ])
                if let shortcut = ShortcutStore.shared.shortcut(for: command) {
                    row.append(key(shortcut.displayString))
                } else {
                    row.append(NSAttributedString(string: "none", attributes: [
                        .font: NSFont.systemFont(ofSize: bodySize), .foregroundColor: NSColor.tertiaryLabelColor,
                    ]))
                }
                row.append(NSAttributedString(string: "\n"))
                row.addAttribute(.paragraphStyle, value: rowStyle, range: NSRange(location: 0, length: row.length))
                out.append(row)
            }
        }
        return out
    }
}

// MARK: - The window

/// The Help window: topics and a search field on the left, the chosen topic on the right.
@MainActor
final class HelpWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                                  NSSearchFieldDelegate, NSTextViewDelegate {
    private static var current: HelpWindowController?
    /// The topic on show when Help was last closed: reopening starts there.
    private static var lastTopic: String?

    /// The Help window, made when it's needed and let go when it closes (it holds ~15–20 MB while open).
    static var shared: HelpWindowController {
        if let current { return current }
        let made = HelpWindowController()
        current = made
        return made
    }

    /// Whether the Help window exists (open, or closing this very moment).
    static var exists: Bool { current != nil }

    let topics = HelpDocument.bundled
    /// The topics in the list (all of them, or those matching the search).
    private(set) var listed: [HelpTopic]
    private(set) var topic: HelpTopic?
    let searchField = NSSearchField()
    let list = NSTableView()
    let page = HelpTextView()
    private let scrollView = HelpScrollView()
    /// Each topic's text as shown (with shortcuts), so the search field finds "⌘K" too.
    private var shownText: [String: String] = [:]

    static let sidebarWidth: CGFloat = 220

    private init() {
        listed = topics
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "Lookup Help"
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent(in: window)
        // The window can't get narrower than the widest Customize box needs, so its controls are never cut off.
        let widestBox = SettingsPage.allCases.map { CustomizeBox(page: $0).fittingSize.width }.max() ?? 0
        let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
        let minWidth = ceil(max(720, Self.sidebarWidth + 1 + HelpTextView.boxLeft + widestBox + HelpTextView.inset.width + scroller))
        window.contentMinSize = NSSize(width: minWidth, height: 420)
        window.setContentSize(NSSize(width: max(900, minWidth), height: 620))
        window.center()
        window.setFrameAutosaveName("LookupHelp")   // may restore a smaller size saved before the minimum grew
        if let content = window.contentView, content.frame.width < minWidth {
            window.setContentSize(NSSize(width: minWidth, height: content.frame.height))
        }
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged),
                                               name: ShortcutStore.didChange, object: nil)
        select(topics.first { $0.id == Self.lastTopic } ?? topics.first, scroll: true)
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)   // ends typing in a Customize box's field, keeping it
        Self.lastTopic = topic?.id
        // Let go of the window once AppKit is done closing it, unless it was opened again meanwhile.
        DispatchQueue.main.async { [self] in
            if Self.current === self, window?.isVisible != true { Self.current = nil }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func buildContent(in window: NSWindow) {
        searchField.placeholderString = "Search Help"
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldAction(_:))
        searchField.setAccessibilityLabel("Search Help")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("topic"))
        list.addTableColumn(column)
        list.headerView = nil
        list.style = .sourceList
        list.rowHeight = 26
        list.dataSource = self
        list.delegate = self
        list.setAccessibilityLabel("Help topics")
        let listScroll = NSScrollView()
        listScroll.documentView = list
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true

        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        let divider = NSBox()
        divider.boxType = .separator

        page.delegate = self
        scrollView.documentView = page
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let root = NSView()
        for view in [sidebar, searchField, listScroll, divider, scrollView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            listScroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            listScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        window.contentView = root
    }

    /// Opens Help at the topic `id` (or as it was), optionally searching for `search`.
    func show(topic id: String? = nil, search: String? = nil) {
        if let search {
            searchField.stringValue = search
            applySearch()
        }
        if let id, let topic = topics.first(where: { $0.id == id }) {
            if !listed.contains(where: { $0.id == id }) {   // hidden by the search: show every topic again
                searchField.stringValue = ""
                applySearch()
            }
            select(topic, scroll: true)
        }
        showWindow(nil)
    }

    /// Shows `topic` (nil: "no topics match"), selecting it in the list.
    private func select(_ topic: HelpTopic?, scroll: Bool) {
        if let topic, let row = listed.firstIndex(where: { $0.id == topic.id }), list.selectedRow != row {
            self.topic = topic   // so the selection change below doesn't draw it a second time
            list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            list.scrollRowToVisible(row)
        }
        display(topic, scroll: scroll)
    }

    private func display(_ topic: HelpTopic?, scroll: Bool) {
        self.topic = topic
        guard let topic else {
            let message = NSAttributedString(string: "No help topics match “\(searchField.stringValue)”.", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
            ])
            page.show(text: message, customize: nil)
            return
        }
        let origin = scrollView.contentView.bounds.origin
        let query = searchField.stringValue
        page.show(text: HelpRenderer.text(for: topic, highlighting: query),
                  customize: topic.settingsPage.flatMap(SettingsPage.init(rawValue:)).map(CustomizeBox.init(page:)))
        if !scroll {
            scrollView.contentView.scroll(to: origin)
        } else if let first = HelpSearch.ranges(of: query, in: page.string).first {
            page.scrollRangeToVisible(first)
        } else {
            scrollView.contentView.scroll(to: .zero)
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func applySearch() {
        let query = searchField.stringValue
        if HelpSearch.words(query).isEmpty {
            listed = topics
            list.reloadData()
            select(topic ?? topics.first, scroll: false)
            return
        }
        listed = HelpSearch.topics(topics, matching: query) { searchableText($0) }
        list.reloadData()
        select(listed.first, scroll: true)
    }

    private func searchableText(_ topic: HelpTopic) -> String {
        if let text = shownText[topic.id] { return text }
        let text = HelpRenderer.text(for: topic).string
        shownText[topic.id] = text
        return text
    }

    /// Opens a link in the text: another topic, or a Settings page.
    @discardableResult
    func follow(_ link: String) -> Bool {
        if link.hasPrefix("lookup-help:") {
            show(topic: String(link.dropFirst("lookup-help:".count)))
            return true
        }
        if link.hasPrefix("lookup-settings:"), let page = SettingsPage(rawValue: String(link.dropFirst("lookup-settings:".count))) {
            SettingsWindowController.shared.show(page)
            return true
        }
        return false
    }

    @objc private func shortcutsChanged() {
        shownText = [:]
        display(topic, scroll: false)
    }

    /// Find… (⌘F) while Help is in front: go to the search field.
    @objc func findInPDF(_ sender: Any?) {
        window?.makeFirstResponder(searchField)
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { listed.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("TopicCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = listed[row].title
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = list.selectedRow
        guard listed.indices.contains(row), listed[row].id != topic?.id else { return }
        display(listed[row], scroll: true)
    }

    // MARK: Search field

    func controlTextDidChange(_ notification: Notification) {
        applySearch()
    }

    /// The field's action: its × (or Esc) cleared it, which isn't typing, so `controlTextDidChange` doesn't come.
    /// (It also comes with each typed letter, already handled above.)
    @objc private func searchFieldAction(_ sender: NSSearchField) {
        if sender.stringValue.isEmpty { applySearch() }
    }

    /// ↑ / ↓ in the search field choose the topic above / below.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        let step: Int
        switch selector {
        case #selector(NSResponder.moveUp(_:)): step = -1
        case #selector(NSResponder.moveDown(_:)): step = 1
        default: return false
        }
        let row = (listed.firstIndex { $0.id == topic?.id } ?? -1) + step
        if listed.indices.contains(row) { select(listed[row], scroll: true) }
        return true
    }

    // MARK: Links

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        follow((link as? URL)?.absoluteString ?? (link as? String) ?? "")
    }
}

/// The scroll view on the right. It keeps its document (the topic's text) exactly as wide as what's visible, and
/// the text view refuses any other width: in the owner's Help window the text ran past the right edge (lines as
/// wide as ~400pt more than the window), which width autoresizing does when the text view starts 400pt wide before
/// the window is laid out. The checks never reproduced it, so both ends hold the width now.
@MainActor
final class HelpScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let document = documentView, document.frame.width != contentSize.width else { return }
        document.setFrameSize(NSSize(width: contentSize.width, height: document.frame.height))
    }
}

/// A topic, as the scroll view's document: the text, then (for topics about a Settings page) the Customize box,
/// which sits in room left for it after the last line.
@MainActor
final class HelpTextView: NSTextView {
    static let inset = NSSize(width: 30, height: 24)
    /// Where the Customize box starts: in line with the text (the inset plus the line fragment padding).
    static let boxLeft = inset.width + 5
    private(set) var customize: NSView?

    /// A TextKit 1 text view (the Customize box is placed from its line fragments).
    convenience init() {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        self.init(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        isEditable = false
        isSelectable = true
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        textContainerInset = Self.inset
        isVerticallyResizable = true
        isHorizontallyResizable = false
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        setAccessibilityLabel("Help text")
    }

    func show(text: NSAttributedString, customize: NSView?) {
        self.customize?.removeFromSuperview()
        self.customize = customize
        let full = NSMutableAttributedString(attributedString: text)
        if let customize {
            // A last, empty paragraph as tall as the box: the room it sits in.
            let room = NSMutableParagraphStyle()
            room.minimumLineHeight = customize.fittingSize.height
            room.maximumLineHeight = room.minimumLineHeight
            room.paragraphSpacingBefore = 14
            full.append(NSAttributedString(string: "\n\u{200B}", attributes: [.paragraphStyle: room, .font: NSFont.systemFont(ofSize: 13)]))
            addSubview(customize)
        }
        textStorage?.setAttributedString(full)
        placeCustomize()
    }

    /// Always exactly as wide as what's visible, whoever resizes it (the scroll view, autoresizing, live resize).
    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        if let clip = superview as? NSClipView, clip.bounds.width > 0 { size.width = clip.bounds.width }
        super.setFrameSize(size)
        placeCustomize()   // the text reflows when the width changes
    }

    /// While idle, AppKit draws ahead of scrolling, up to the whole topic (~50 MB for the shortcut list). A quarter
    /// of a screen above and below what's visible is plenty for reading.
    override func prepareContent(in rect: NSRect) {
        let visible = visibleRect
        guard !visible.isEmpty else { return super.prepareContent(in: rect) }
        super.prepareContent(in: visible.insetBy(dx: 0, dy: -visible.height / 4).intersection(bounds))
    }

    /// The box lives among the text view's subviews, which VoiceOver wouldn't otherwise list.
    override func accessibilityChildren() -> [Any]? {
        (super.accessibilityChildren() ?? []) + (customize.map { [$0] } ?? [])
    }

    private func placeCustomize() {
        guard let customize, let manager = layoutManager,
              let length = textStorage?.length, length > 0 else { return }
        let line = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: length - 1), effectiveRange: nil)
        let size = customize.fittingSize
        customize.frame = NSRect(x: Self.boxLeft,
                                 y: textContainerOrigin.y + line.maxY - size.height, width: size.width, height: size.height)
    }
}

/// The end of a topic about a Settings page: the page's everyday settings, and a link to the page itself.
@MainActor
final class CustomizeBox: NSView {
    let page: SettingsPage
    private(set) var form: SettingsForm?
    let settingsLink = NSButton(title: "", target: nil, action: nil)

    init(page: SettingsPage) {
        self.page = page
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        let heading = NSTextField(labelWithString: "Customize")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        var views: [NSView] = [heading]
        let all = SettingsList.on(page)
        let here = all.filter(\.inHelp)
        if !here.isEmpty {
            let form = SettingsForm(here)
            self.form = form
            views.append(form)
        }
        let more = here.count < all.count && !here.isEmpty
        settingsLink.attributedTitle = NSAttributedString(
            string: (more ? "More in Settings ▸ " : "Open Settings ▸ ") + page.title,
            attributes: [.foregroundColor: NSColor.linkColor, .font: NSFont.systemFont(ofSize: 13)])
        settingsLink.isBordered = false
        settingsLink.target = self
        settingsLink.action = #selector(openSettings)
        views.append(settingsLink)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 360),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    /// Colors are resolved here so they follow light and dark mode.
    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

    @objc func openSettings() {
        SettingsWindowController.shared.show(page)
    }
}

// MARK: - Help ▸ Search

/// Adds Lookup's help topics to the search field macOS puts in the Help menu. macOS may ask from any thread,
/// so this only uses `HelpDocument` (plain data) and hops to the main thread to open Help.
final class HelpMenuSearch: NSObject, NSUserInterfaceItemSearching, @unchecked Sendable {
    static let shared = HelpMenuSearch()

    func searchForItems(withSearch searchString: String, resultLimit: Int,
                        matchedItemHandler handleMatchedItems: @escaping ([Any]) -> Void) {
        let found = HelpSearch.topics(HelpDocument.bundled, matching: searchString, text: HelpDocument.plainText)
        handleMatchedItems(found.prefix(max(resultLimit, 0)).map(\.id))
    }

    func localizedTitles(forItem item: Any) -> [String] {
        guard let id = item as? String, let topic = HelpDocument.topic(id) else { return [] }
        return [topic.title]
    }

    func performAction(forItem item: Any) {
        guard let id = item as? String else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { HelpWindowController.shared.show(topic: id) }
        }
    }

    func showAllHelpTopics(forSearch searchString: String) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { HelpWindowController.shared.show(search: searchString) }
        }
    }
}
