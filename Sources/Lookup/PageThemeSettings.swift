import AppKit

// Settings ▸ General ▸ Page colours: the list of themes (choosing one uses it), + / − / Edit…, and the box for making
// or editing one of the owner's own (a name is required, no two alike; paper and text colours; a live preview).

/// The themes as a list: Normal, Sepia, Dark, then the owner's own. The selected row is the theme in use.
@MainActor
final class PageThemesView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    private let list = NSScrollView()
    let addButton = NSButton()
    let removeButton = NSButton()
    let editButton = NSButton(title: "Edit…", target: nil, action: nil)
    private(set) var themes: [PageTheme] = []
    /// While the list follows a change made elsewhere, selecting a row isn't the owner choosing it.
    private var following = false

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("theme"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 24
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editTheme(_:))
        table.setAccessibilityLabel("Page colour themes")
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.borderType = .bezelBorder

        for (button, image, label, action) in [
            (addButton, NSImage.addTemplateName, "New Theme…", #selector(addTheme(_:))),
            (removeButton, NSImage.removeTemplateName, "Delete Theme", #selector(removeTheme(_:))),
        ] {
            button.image = NSImage(named: image)
            button.bezelStyle = .smallSquare
            button.imagePosition = .imageOnly
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        }
        editButton.bezelStyle = .smallSquare
        editButton.controlSize = .small
        editButton.target = self
        editButton.action = #selector(editTheme(_:))
        editButton.toolTip = "Change the theme’s name or colours (your own themes only)"
        editButton.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let buttons = NSStackView(views: [addButton, removeButton, editButton])
        buttons.spacing = 0
        let stack = NSStackView(views: [list, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0   // the buttons sit right under the list
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            list.widthAnchor.constraint(equalToConstant: 300),
            list.heightAnchor.constraint(equalToConstant: 6 * 24 + 4),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Preferences.didChange, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func refresh() {
        let now = Preferences.pageThemes
        following = true
        if now != themes {
            themes = now
            table.reloadData()
        }
        if let row = themes.firstIndex(where: { $0.id == Preferences.pageTheme.id }), table.selectedRow != row {
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        following = false
        updateButtons()
    }

    private var selected: PageTheme? { themes.indices.contains(table.selectedRow) ? themes[table.selectedRow] : nil }

    private func updateButtons() {
        let own = selected.map { !$0.isBuiltIn } ?? false
        removeButton.isEnabled = own
        editButton.isEnabled = own
    }

    func numberOfRows(in tableView: NSTableView) -> Int { themes.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("ThemeCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? ThemeCell ?? ThemeCell(identifier: id)
        cell.show(themes[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
        guard !following, let theme = selected, theme.id != Preferences.pageTheme.id else { return }
        Preferences.pageTheme = theme
    }

    @objc func addTheme(_ sender: Any?) { PageThemeEditor.begin(editing: nil) }

    @objc func editTheme(_ sender: Any?) {
        guard let theme = selected, !theme.isBuiltIn else { return }
        PageThemeEditor.begin(editing: theme)
    }

    @objc private func removeTheme(_ sender: Any?) {
        guard let theme = selected, !theme.isBuiltIn else { return }
        let alert = NSAlert()
        alert.messageText = "Delete the theme “\(theme.name)”?"
        alert.informativeText = "Pages in it go back to Normal. This can’t be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        let delete: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { Preferences.deletePageTheme(id: theme.id) }
        }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { delete(response) } }
        } else {
            delete(alert.runModal())
        }
    }
}

/// A row: a little sample of the theme ("Aa" in its text colour on its paper) and its name.
@MainActor
private final class ThemeCell: NSTableCellView {
    private let sample = ThemeSample()
    private let name = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        for view in [sample, name] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        name.lineBreakMode = .byTruncatingTail
        textField = name
        NSLayoutConstraint.activate([
            sample.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            sample.centerYAnchor.constraint(equalTo: centerYAnchor),
            sample.widthAnchor.constraint(equalToConstant: 30),
            sample.heightAnchor.constraint(equalToConstant: 18),
            name.leadingAnchor.constraint(equalTo: sample.trailingAnchor, constant: 8),
            name.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ theme: PageTheme) {
        name.stringValue = theme.name
        sample.theme = theme
        setAccessibilityLabel(theme.name)
    }
}

@MainActor
private final class ThemeSample: NSView {
    var theme = PageTheme.normal { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        theme.paper.nsColor.setFill()
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.stroke()
        let text = NSAttributedString(string: "Aa", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: theme.ink.nsColor,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

/// The box for a new theme, or for editing one of the owner's own: name (required, no two alike), paper and text
/// colours, and a preview of text, a link and red, green and blue drawn as pages would be. A sheet on Settings.
@MainActor
final class PageThemeEditor: NSWindowController, NSTextFieldDelegate {
    /// The box that's open, if any (one at a time).
    private(set) static var current: PageThemeEditor?

    /// The theme being edited (nil: a new one).
    let editing: PageTheme?
    let nameField = NSTextField()
    let paperWell = NSColorWell()
    let inkWell = NSColorWell()
    let preview = NSImageView()
    let message = NSTextField(labelWithString: "")
    let saveButton: NSButton
    private let cancelButton: NSButton

    /// Opens the box on the Settings window (Settings ▸ General should be showing).
    static func begin(editing theme: PageTheme?) {
        guard current == nil, let host = SettingsWindowController.shared.window else { return }
        let editor = PageThemeEditor(editing: theme)   // kept in `current` while open: a window doesn't keep its controller
        guard let sheet = editor.window else { return }
        current = editor
        host.beginSheet(sheet) { _ in MainActor.assumeIsolated { current = nil } }
    }

    private init(editing theme: PageTheme?) {
        editing = theme
        saveButton = NSButton(title: theme == nil ? "Create" : "Save", target: nil, action: nil)
        cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260), styleMask: [.titled], backing: .buffered,
                              defer: true)
        window.title = theme == nil ? "New Theme" : "Edit Theme"
        super.init(window: window)

        // Start from the theme being edited, or (for a new one) the colours in use: a familiar place to change from.
        let start = theme ?? Preferences.pageTheme
        nameField.stringValue = theme?.name ?? ""
        nameField.placeholderString = "Required"
        nameField.delegate = self
        nameField.setAccessibilityLabel("Theme name")
        for (well, color, label) in [(paperWell, start.paper, "Paper colour"), (inkWell, start.ink, "Text colour")] {
            well.color = color.nsColor
            well.isContinuous = true
            well.target = self
            well.action = #selector(colourChanged(_:))
            well.setAccessibilityLabel(label)
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
            well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        preview.imageScaling = .scaleNone
        preview.setAccessibilityLabel("Preview")
        preview.widthAnchor.constraint(equalToConstant: Self.previewSize.width).isActive = true
        preview.heightAnchor.constraint(equalToConstant: Self.previewSize.height).isActive = true
        message.textColor = .systemRed
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.lineBreakMode = .byWordWrapping
        message.preferredMaxLayoutWidth = 300
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(save(_:))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancel(_:))

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Name:"), nameField],
            [NSTextField(labelWithString: "Paper:"), paperWell],
            [NSTextField(labelWithString: "Text:"), inkWell],
            [NSTextField(labelWithString: "Preview:"), preview],
            [NSGridCell.emptyContentView, message],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        for row in 0..<grid.numberOfRows { grid.row(at: row).yPlacement = .center }
        grid.row(at: 3).yPlacement = .top   // "Preview:" level with the preview's top
        grid.row(at: 4).topPadding = -4
        grid.columnSpacing = 8
        grid.rowSpacing = 10
        nameField.widthAnchor.constraint(equalToConstant: 300).isActive = true
        let buttons = NSStackView()
        buttons.setViews([cancelButton, saveButton], in: .trailing)   // bottom right, as in any Mac dialog
        buttons.spacing = 8
        let stack = NSStackView(views: [grid, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        buttons.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let margin: CGFloat = 20
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: margin),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -margin),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: margin),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -margin),
        ])
        window.contentView = content
        // As big as what's in it, plus the margins (the content view only knows its own size).
        let fits = stack.fittingSize
        window.setContentSize(NSSize(width: fits.width + 2 * margin, height: fits.height + 2 * margin))
        window.initialFirstResponder = nameField
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The theme as the box has it now.
    var theme: PageTheme {
        var theme = editing ?? PageTheme.custom(name: "", paper: .white, ink: .black)
        theme.name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        theme.paper = ThemeColor(paperWell.color)
        theme.ink = ThemeColor(inkWell.color)
        return theme
    }

    /// What's wrong with the name, or nil.
    var nameProblem: String? {
        PageTheme.nameProblem(nameField.stringValue, among: Preferences.pageThemes, editing: editing?.id)
    }

    /// Create / Save only with a good name (the message says why not, once something's typed); the preview follows.
    func update() {
        let problem = nameProblem
        saveButton.isEnabled = problem == nil
        let typed = !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        message.stringValue = typed ? (problem ?? "") : ""
        preview.image = Self.previewImage(of: theme)
    }

    func controlTextDidChange(_ notification: Notification) { update() }

    @objc func colourChanged(_ sender: Any?) { update() }

    @objc func save(_ sender: Any?) {
        guard nameProblem == nil else { NSSound.beep(); return }
        let theme = theme
        if editing != nil {
            Preferences.updatePageTheme(theme)
        } else {
            Preferences.addPageTheme(name: theme.name, paper: theme.paper, ink: theme.ink)
        }
        finish()
    }

    @objc func cancel(_ sender: Any?) { finish() }

    private func finish() {
        for well in [paperWell, inkWell] { well.deactivate() }
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        guard let sheet = window else { return }
        if let host = sheet.sheetParent { host.endSheet(sheet) } else { sheet.orderOut(nil); Self.current = nil }
    }

    // MARK: Preview

    static let previewSize = NSSize(width: 300, height: 56)

    /// Text, a link and red, green and blue squares, drawn on white and recoloured as a page in `theme` would be.
    static func previewImage(of theme: PageTheme) -> NSImage {
        let scale: CGFloat = 2, size = previewSize
        let image = NSImage(size: size)
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.scaleBy(x: scale, y: scale)
        func drawSample() {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSColor.white.setFill()
            NSRect(origin: .zero, size: size).fill()
            ("Text" as NSString).draw(at: NSPoint(x: 12, y: 18), withAttributes: [
                .font: NSFont(name: "Times New Roman", size: 18) ?? NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.black,
            ])
            ("a link" as NSString).draw(at: NSPoint(x: 66, y: 18), withAttributes: [
                .font: NSFont(name: "Times New Roman", size: 18) ?? NSFont.systemFont(ofSize: 17),
                .foregroundColor: NSColor(srgbRed: 0, green: 0.2, blue: 0.8, alpha: 1), .underlineStyle: NSUnderlineStyle.single.rawValue,
            ])
            for (index, color) in [NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1), NSColor(srgbRed: 0.1, green: 0.6, blue: 0.1, alpha: 1),
                                   NSColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)].enumerated() {
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: 160 + CGFloat(index) * 44, y: 14, width: 32, height: 28), xRadius: 4, yRadius: 4).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        drawSample()
        if theme.recolours { ThemedPage.recolourPixels(of: context, as: theme) }
        if let cgImage = context.makeImage() { image.addRepresentation(NSBitmapImageRep(cgImage: cgImage)) }
        return image
    }
}
