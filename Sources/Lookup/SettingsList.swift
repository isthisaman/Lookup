import AppKit

// The single list of Lookup's settings. The Settings window's pages and the Customize box at the end of a Help
// topic are both built from `SettingsList.all`, so a setting added here shows up in both places. To add one:
// give it a `Preferences` property, add a `Setting` below on the right page, and mention it in Resources/Help.md.

/// The pages of the Settings window, in order. A Help topic names the page it's about (`settings=` in Help.md).
enum SettingsPage: String, CaseIterable, Sendable {
    case general, tabs, search, split, highlights, math, shortcuts

    var title: String {
        switch self {
        case .general: "General"
        case .tabs: "Tabs"
        case .search: "Search"
        case .split: "Split View"
        case .highlights: "Highlights"
        case .math: "Math"
        case .shortcuts: "Shortcuts"
        }
    }

    /// SF Symbol beside the title in the Settings sidebar.
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .tabs: "sidebar.left"
        case .search: "magnifyingglass"
        case .split: "rectangle.split.2x1"
        case .highlights: "highlighter"
        case .math: "function"
        case .shortcuts: "command"
        }
    }
}

/// One setting: the page it's on, its control, and the UserDefaults keys that hold it.
@MainActor
struct Setting {
    enum Control {
        /// A checkbox. The title is worked out each time, so it can name the current shortcut.
        case checkbox(title: () -> String, get: () -> Bool, set: (Bool) -> Void)
        /// Radio buttons, one per line.
        case choice(options: [String], get: () -> Int, set: (Int) -> Void)
        /// A slider with its value written beside it.
        case slider(range: ClosedRange<Double>, step: Double, ticks: Int, text: (Double) -> String,
                    get: () -> Double, set: (Double) -> Void)
        /// A whole number, typed or stepped: "label [ 200 ] [⌃⌄] unit".
        case number(label: String, range: ClosedRange<Int>, step: Int, unit: String,
                    get: () -> Int, set: (Int) -> Void)
        /// A control with its own code (the folder list, the shortcut list). It keeps itself up to date.
        /// Full width: it spans the label column too.
        case custom(fullWidth: Bool, make: () -> NSView)
    }

    let id: String
    let page: SettingsPage
    /// Left column ("Tab bar:"). Empty: the control goes under the one above, in the same row.
    let label: String
    let control: Control
    /// What Restore Defaults removes from UserDefaults (default: `[id]`).
    let keys: [String]
    /// Also in the Customize box at the end of the page's Help topic.
    let inHelp: Bool
    let tooltip: String?
    let accessibilityLabel: String?
    let isEnabled: () -> Bool
    /// Moves the control right, e.g. under a checkbox's text.
    let indent: CGFloat
    /// A button after the control (the animation's Preview).
    let button: (title: String, action: () -> Void)?
    /// Restore Defaults runs this instead of removing `keys`.
    let restore: (() -> Void)?

    init(_ id: String, page: SettingsPage, label: String, control: Control, keys: [String]? = nil,
         inHelp: Bool = true, tooltip: String? = nil, accessibilityLabel: String? = nil,
         isEnabled: @escaping () -> Bool = { true }, indent: CGFloat = 0,
         button: (title: String, action: () -> Void)? = nil, restore: (() -> Void)? = nil) {
        self.id = id
        self.page = page
        self.label = label
        self.control = control
        self.keys = keys ?? [id]
        self.inHelp = inHelp
        self.tooltip = tooltip
        self.accessibilityLabel = accessibilityLabel
        self.isEnabled = isEnabled
        self.indent = indent
        self.button = button
        self.restore = restore
    }
}

@MainActor
enum SettingsList {
    static let all: [Setting] = [
        // General
        Setting("warnsBeforeQuitting", page: .general, label: "Quitting:",
                control: .checkbox(title: { "Ask before quitting while PDFs are open" },
                                   get: { Preferences.warnsBeforeQuitting },
                                   set: { Preferences.warnsBeforeQuitting = $0 }),
                tooltip: "Only ⌘Q and Lookup ▸ Quit ask. Quitting from the Dock, logging out and shutting down never wait."),
        Setting("pageColors", page: .general, label: "Page colours:",
                control: .custom(fullWidth: false, make: { PageThemesView() }), inHelp: false,
                tooltip: "For every PDF. Choose one to use it; + makes your own. ⇧⌘D goes to the next one."),
        Setting("pageColorsLeaveFigures", page: .general, label: "",
                control: .checkbox(title: { "Leave figures and images as they are" },
                                   get: { Preferences.leavesFiguresAlone },
                                   set: { Preferences.leavesFiguresAlone = $0 }),
                inHelp: false,
                tooltip: "Pictures and embedded figures keep their own colours, on white. Scanned pages, and figures "
                    + "drawn straight into the page, are recoloured anyway.",
                isEnabled: { Preferences.pageTheme.recolours }),
        Setting("copiesCleanText", page: .general, label: "Copying:",
                control: .checkbox(title: { "Copy joins lines into paragraphs and mends words split at line ends" },
                                   get: { Preferences.copiesCleanText },
                                   set: { Preferences.copiesCleanText = $0 }),
                inHelp: false,
                tooltip: "Off, Copy keeps the PDF's line breaks. Copy As Laid Out does that either way."),
        Setting("showsLinkPreviews", page: .general, label: "Links:",
                control: .checkbox(title: { "Show where a link goes when the pointer rests on it" },
                                   get: { Preferences.showsLinkPreviews },
                                   set: { Preferences.showsLinkPreviews = $0 }),
                inHelp: false,
                tooltip: "Links to another place in the PDF, such as a citation, an equation or a figure, show "
                    + "a preview of that place. Web links show their address."),
        Setting("linkPreviewDelay", page: .general, label: "",
                control: .number(label: "Show it after", range: Preferences.linkPreviewDelayRange, step: 50, unit: "ms",
                                 get: { Preferences.linkPreviewDelay }, set: { Preferences.linkPreviewDelay = $0 }),
                inHelp: false, tooltip: "How long the pointer rests on a link before its preview shows.",
                accessibilityLabel: "Link preview delay in milliseconds",
                isEnabled: { Preferences.showsLinkPreviews }, indent: 20),
        Setting("linkPreviewWidth", page: .general, label: "",
                control: .number(label: "Width up to", range: Preferences.linkPreviewWidthRange, step: 20, unit: "pt",
                                 get: { Preferences.linkPreviewWidth }, set: { Preferences.linkPreviewWidth = $0 }),
                inHelp: false, tooltip: "The preview's largest width. It's narrower when the page, or the window, is.",
                accessibilityLabel: "Link preview width in points",
                isEnabled: { Preferences.showsLinkPreviews }, indent: 20),
        Setting("linkPreviewHeight", page: .general, label: "",
                control: .number(label: "Height up to", range: Preferences.linkPreviewHeightRange, step: 20, unit: "pt",
                                 get: { Preferences.linkPreviewHeight }, set: { Preferences.linkPreviewHeight = $0 }),
                inHelp: false,
                tooltip: "The preview's largest height. It's shorter when there isn't that much room above or below the link.",
                accessibilityLabel: "Link preview height in points",
                isEnabled: { Preferences.showsLinkPreviews }, indent: 20),
        Setting("fixesWrongPDFLinks", page: .general, label: "",
                control: .checkbox(title: { "Fix a PDF’s own links that go to the wrong place, once Lookup made its links" },
                                   get: { Preferences.fixesWrongPDFLinks },
                                   set: { Preferences.fixesWrongPDFLinks = $0 }),
                inHelp: false,
                tooltip: "Make Links checks the PDF’s own links to equations, figures, tables and citations. One that "
                    + "goes somewhere else is sent where Lookup’s link would go, in Lookup only: the PDF isn’t changed. "
                    + "Off, the PDF’s own links stay as they are."),

        // Tabs
        Setting("tabPosition", page: .tabs, label: "Tab bar:",
                control: .choice(options: ["On the side (vertical tabs)", "On top (horizontal tabs)"],
                                 get: { Preferences.tabPosition == .side ? 0 : 1 },
                                 set: { Preferences.tabPosition = $0 == 0 ? .side : .top })),
        Setting("showsSidebarAtLeftEdge", page: .tabs, label: "Hidden sidebar:",
                control: .checkbox(title: { "Show it when the pointer touches the left edge" },
                                   get: { Preferences.showsSidebarAtLeftEdge },
                                   set: { Preferences.showsSidebarAtLeftEdge = $0 }),
                tooltip: "Only a sidebar can peek in from the edge, so this needs tabs on the side.",
                isEnabled: { Preferences.tabPosition == .side }),
        Setting("quickTapGoesBack", page: .tabs, label: "Switching tabs:",
                control: .checkbox(title: {
                                       // The tab-switching key as it's set now (⌃⇥ unless changed).
                                       let key = ShortcutStore.shared.shortcut(for: Commands.recentTab)?.displayString
                                           ?? "the tab-switching shortcut"
                                       return "A quick \(key) goes to the last active tab (holding goes down the sidebar)"
                                   },
                                   get: { Preferences.quickTapGoesBack },
                                   set: { Preferences.quickTapGoesBack = $0 }),
                tooltip: "On: a quick tap goes to the last active tab, holding goes down the sidebar. "
                    + "Off: every tap goes to the next tab down the sidebar."),
        Setting("quickTapMilliseconds", page: .tabs, label: "",
                control: .number(label: "Counts as quick if let go within", range: Preferences.quickTapRange, step: 50,
                                 unit: "ms", get: { Preferences.quickTapMilliseconds },
                                 set: { Preferences.quickTapMilliseconds = $0 }),
                accessibilityLabel: "Quick tap time in milliseconds",
                isEnabled: { Preferences.quickTapGoesBack }, indent: 20),
        Setting("tabBarAnimationDuration", page: .tabs, label: "Show/hide animation:",
                control: .slider(range: 0...1, step: 0.05, ticks: 5,
                                 text: { $0 == 0 ? "Off" : String(format: "%.2f s", $0) },
                                 get: { Preferences.tabBarAnimationDuration },
                                 set: { Preferences.tabBarAnimationDuration = $0 }),
                tooltip: "How long the sidebar, the tab bar and the table of contents take to slide in or out.",
                accessibilityLabel: "Show and hide animation length",
                button: ("Preview", { previewAnimation() })),

        // Search
        Setting("searchesFolders", page: .search, label: "Search folders:",
                control: .checkbox(title: {
                                       let key = ShortcutStore.shared.shortcut(for: Commands.searchTabs)?.displayString
                                       return "Search\(key.map { " (\($0))" } ?? "") also finds PDFs in these folders "
                                           + "and the folders inside them"
                                   },
                                   get: { Preferences.searchesFolders },
                                   set: { Preferences.searchesFolders = $0 })),
        Setting("searchFolders", page: .search, label: "",
                control: .custom(fullWidth: false, make: { FolderListView() }), inHelp: false),

        // Split view
        Setting("splitStacked", page: .split, label: "Halves:",
                control: .choice(options: ["Side by side", "Stacked, one above the other"],
                                 get: { Preferences.splitStacked ? 1 : 0 },
                                 set: { Preferences.splitStacked = $0 == 1 })),

        // Highlights (placeholder wording: the owner's to come)
        Setting("highlightColors", page: .highlights, label: "Colours:",
                control: .custom(fullWidth: false, make: { HighlightColorsView() }), keys: [HighlightColorStorage.chosenKey],
                inHelp: false,   // Restore Defaults keeps the owner's colours; new highlights take the first again
                tooltip: "Changing a colour changes every highlight in it. A name is optional."),
        Setting(HighlightColorStorage.followsKey, page: .highlights, label: "",
                control: .checkbox(title: { "Highlights take on the page colours" },
                                   get: { Preferences.highlightsFollowPageColors },
                                   set: { Preferences.highlightsFollowPageColors = $0 }),
                tooltip: "With Sepia, Dark or your own page colours, highlights are recoloured with the page. Off, they "
                    + "keep their own colours, like a marker on paper."),

        // Math (placeholder wording: the owner's to come)
        Setting("typesetsMath", page: .math, label: "LaTeX:",
                control: .checkbox(title: { "Typeset math ($…$) in notes and bookmark names" },
                                   get: { Preferences.typesetsMath },
                                   set: { Preferences.typesetsMath = $0 }),
                tooltip: "Math goes between $…$ in a line, or $$…$$ on a line of its own. Off, notes and names show "
                    + "what you typed."),
        Setting("mathShortcuts", page: .math, label: "Shortcuts:",
                control: .custom(fullWidth: false, make: { MathShortcutsView() }), inHelp: false,
                tooltip: "Like \\newcommand: for commands Lookup doesn't know, such as the physics package's."),
        Setting("mathUsesTeX", page: .math, label: "Installed TeX:",
                control: .checkbox(title: { "Use it for formulas Lookup can't typeset" },
                                   get: { Preferences.mathUsesTeX },
                                   set: { Preferences.mathUsesTeX = $0 }),
                tooltip: "A formula with a command Lookup doesn't have (\\cancel, \\middle…) is typeset by your TeX "
                    + "instead, a moment later the first time.",
                isEnabled: { Preferences.typesetsMath }),
        Setting("texPath", page: .math, label: "",
                control: .custom(fullWidth: false, make: { TeXChoiceView() }), inHelp: false, indent: 20),
        Setting("texPackages", page: .math, label: "Extra packages:",
                control: .custom(fullWidth: false, make: { TeXPackagesField() }), inHelp: false),

        // Shortcuts
        Setting("shortcuts", page: .shortcuts, label: "",
                control: .custom(fullWidth: true, make: { ShortcutListView() }), keys: [], inHelp: false,
                restore: { ShortcutStore.shared.restoreDefaults() }),
    ]

    static func on(_ page: SettingsPage) -> [Setting] { all.filter { $0.page == page } }

    /// Puts every setting on `page` back to its default.
    static func restoreDefaults(on page: SettingsPage) {
        for setting in on(page) {
            if let restore = setting.restore {
                restore()
            } else {
                setting.keys.forEach(UserDefaults.standard.removeObject(forKey:))
            }
        }
        Preferences.notifyChanged()
        NotificationCenter.default.post(name: SettingsForm.didChange, object: nil)
    }

    /// Hides the tab bar and shows it again, so the animation's speed can be judged right there.
    static func previewAnimation() {
        Preferences.tabsHidden.toggle()
        let wait = max(Preferences.tabBarAnimationDuration, 0.1) + 0.35
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            Preferences.tabsHidden.toggle()
        }
    }
}

// MARK: - Controls

/// Rows of settings: labels on the right of the first column, controls in the second. Every control follows
/// the stored value, so a change made anywhere (the other window, a menu, Restore Defaults) shows at once.
@MainActor
final class SettingsForm: NSView {
    /// Posted after a control in any form changed a setting (some settings, like the animation length, don't
    /// post `Preferences.didChange`).
    nonisolated static let didChange = Notification.Name("LookupSettingsFormDidChange")

    private var updates: [() -> Void] = []
    private var targets: [ActionTarget] = []

    init(_ settings: [Setting]) {
        super.init(frame: .zero)
        let grid = NSGridView()
        grid.rowAlignment = .firstBaseline
        grid.columnSpacing = 8
        grid.rowSpacing = 14

        var cell: NSStackView?           // the current row's control column
        var fullWidthRows: [Int] = []
        for setting in settings {
            let control = makeControl(for: setting)
            if case .custom(fullWidth: true, _) = setting.control {
                grid.addRow(with: [control])
                fullWidthRows.append(grid.numberOfRows - 1)
                cell = nil
                continue
            }
            if setting.label.isEmpty, let cell {
                cell.addArrangedSubview(control)   // goes under the control above
                continue
            }
            let stack = NSStackView(views: [control])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 6
            let row = grid.addRow(with: [NSTextField(labelWithString: setting.label), stack])
            if case .slider = setting.control {
                row.rowAlignment = .none
                row.yPlacement = .center
            }
            cell = stack
        }
        if grid.numberOfColumns == 2 {
            grid.column(at: 0).xPlacement = .trailing
            for row in fullWidthRows {
                grid.mergeCells(inHorizontalRange: NSRange(location: 0, length: 2), verticalRange: NSRange(location: row, length: 1))
            }
        }

        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for name in [Preferences.didChange, ShortcutStore.didChange, Self.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows every setting's current value.
    @objc func refresh() {
        updates.forEach { $0() }
    }

    private func makeControl(for setting: Setting) -> NSView {
        let view: NSView
        switch setting.control {
        case let .checkbox(title, get, set):
            let box = NSButton(checkboxWithTitle: title(), target: nil, action: nil)
            connect(box) { set(box.state == .on) }
            updates.append {
                box.title = title()
                box.state = get() ? .on : .off
                box.isEnabled = setting.isEnabled()
            }
            box.toolTip = setting.tooltip
            view = box

        case let .choice(options, get, set):
            let buttons = options.map { NSButton(radioButtonWithTitle: $0, target: nil, action: nil) }
            for (index, button) in buttons.enumerated() {
                connect(button) { set(index) }
                button.toolTip = setting.tooltip
            }
            updates.append {
                let chosen = get()
                for (index, button) in buttons.enumerated() {
                    button.state = index == chosen ? .on : .off
                    button.isEnabled = setting.isEnabled()
                }
            }
            let stack = NSStackView(views: buttons)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 6
            view = stack

        case let .slider(range, step, ticks, text, get, set):
            let slider = NSSlider(value: get(), minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
            slider.isContinuous = true
            slider.numberOfTickMarks = ticks
            slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
            slider.toolTip = setting.tooltip
            if let label = setting.accessibilityLabel { slider.setAccessibilityLabel(label) }
            let value = NSTextField(labelWithString: "")
            value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            value.widthAnchor.constraint(equalToConstant: 48).isActive = true
            connect(slider) { set((slider.doubleValue / step).rounded() * step) }
            var views: [NSView] = [slider, value]
            if let button = setting.button {
                let control = NSButton(title: button.title, target: nil, action: nil)
                connect(control) { button.action() }
                views.append(control)
            }
            updates.append {
                let current = get()
                if abs(slider.doubleValue - current) >= step / 2 { slider.doubleValue = current }
                value.stringValue = text(current)
                slider.setAccessibilityValueDescription(value.stringValue)
                slider.isEnabled = setting.isEnabled()
            }
            let row = NSStackView(views: views)
            row.alignment = .centerY
            row.spacing = 8
            view = row

        case let .number(label, range, step, unit, get, set):
            let caption = NSTextField(labelWithString: label)
            let unitLabel = NSTextField(labelWithString: unit)
            // No limits on the formatter: a number out of range would keep the cursor in the field. It's brought
            // into range when stored, and stored when typing ends any way (Return, Tab, a click elsewhere, closing).
            let formatter = NumberFormatter()
            formatter.numberStyle = .none
            formatter.allowsFloats = false
            let field = NSTextField()
            field.formatter = formatter
            field.cell?.sendsActionOnEndEditing = true
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 52).isActive = true
            let stepper = NSStepper()
            stepper.minValue = Double(range.lowerBound)
            stepper.maxValue = Double(range.upperBound)
            stepper.increment = Double(step)
            stepper.valueWraps = false
            if let label = setting.accessibilityLabel {
                field.setAccessibilityLabel(label)
                stepper.setAccessibilityLabel(label)
            }
            connect(field) { set(min(max(field.integerValue, range.lowerBound), range.upperBound)) }
            connect(stepper) { set(Int(stepper.doubleValue)) }
            updates.append {
                let current = get(), enabled = setting.isEnabled()
                field.integerValue = current
                stepper.integerValue = current
                field.isEnabled = enabled
                stepper.isEnabled = enabled
                for label in [caption, unitLabel] { label.textColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor }
            }
            let row = NSStackView(views: [caption, field, stepper, unitLabel])
            row.spacing = 4
            row.alignment = .centerY
            row.toolTip = setting.tooltip
            view = row

        case let .custom(_, make):
            view = make()
        }

        guard setting.indent > 0 else { return view }
        let indented = NSStackView(views: [view])
        indented.edgeInsets = NSEdgeInsets(top: 0, left: setting.indent, bottom: 0, right: 0)
        return indented
    }

    private func connect(_ control: NSControl, _ run: @escaping () -> Void) {
        let target = ActionTarget(run)
        targets.append(target)
        control.target = target
        control.action = #selector(ActionTarget.fire(_:))
    }
}

/// Runs a closure as a control's action, then tells every form to show the new values.
@MainActor
private final class ActionTarget: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }

    @objc func fire(_ sender: Any?) {
        run()
        NotificationCenter.default.post(name: SettingsForm.didChange, object: nil)
    }
}

/// Settings ▸ Search: the folders whose PDFs the search bar finds, with + / − buttons.
@MainActor
final class FolderListView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let list = NSScrollView()
    private let addButton = NSButton()
    private let removeButton = NSButton()
    private var folders: [String] = []

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 20
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Search folders")
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.borderType = .bezelBorder

        for (button, image, label, action) in [
            (addButton, NSImage.addTemplateName, "Add Folder…", #selector(addFolders(_:))),
            (removeButton, NSImage.removeTemplateName, "Remove Folder", #selector(removeFolders(_:))),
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
        let buttons = NSStackView(views: [addButton, removeButton])
        buttons.spacing = 0
        let stack = NSStackView(views: [list, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0   // the +/− buttons sit right under the list
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            list.widthAnchor.constraint(equalToConstant: 380),
            list.heightAnchor.constraint(equalToConstant: 112),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Preferences.didChange, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func refresh() {
        if folders != Preferences.searchFolders {
            folders = Preferences.searchFolders
            table.reloadData()
        }
        updateControls()
    }

    private func updateControls() {
        let on = Preferences.searchesFolders
        table.isEnabled = on
        table.alphaValue = on ? 1 : 0.5
        addButton.isEnabled = on
        removeButton.isEnabled = on && !table.selectedRowIndexes.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int { folders.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("FolderCell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingMiddle
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        let path = folders[row]
        let exists = FileManager.default.fileExists(atPath: path)
        cell.textField?.stringValue = (path as NSString).abbreviatingWithTildeInPath + (exists ? "" : "  (not found)")
        cell.textField?.textColor = exists ? .labelColor : .secondaryLabelColor
        cell.toolTip = path
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateControls()
    }

    @objc private func addFolders(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders whose PDFs the search bar should find"
        let add: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            var list = Preferences.searchFolders
            for url in panel.urls where !list.contains(url.path) { list.append(url.path) }
            Preferences.searchFolders = list
        }
        if let window {
            panel.beginSheetModal(for: window) { response in MainActor.assumeIsolated { add(response) } }
        } else {
            add(panel.runModal())
        }
    }

    @objc private func removeFolders(_ sender: Any?) {
        let selected = table.selectedRowIndexes
        guard !selected.isEmpty else { return }
        Preferences.searchFolders = folders.enumerated().filter { !selected.contains($0.offset) }.map(\.element)
    }
}

/// Settings ▸ Shortcuts: one recorder per command, grouped like `Commands.groups`.
@MainActor
final class ShortcutListView: NSView {
    private var recorders: [(command: Command, view: ShortcutRecorderView)] = []
    private let messageLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        let hint = NSTextField(wrappingLabelWithString:
            "Click a shortcut, then press the new keys. Delete removes it, Esc cancels.\n"
            + "Switch Tab: see Tabs ▸ Switching tabs. While the modifier is held, tap again for each next tab down the "
            + "sidebar (Upward goes up), and let go to stay.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        let (list, grid) = makeList()
        // As wide as the widest row (the longest command name, then its shortcut box), plus room for a scroll bar
        // that takes space: at a fixed 480pt, long names pushed the boxes past the right edge.
        let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        let width = max(480, ceil(grid.fittingSize.width) + scroller + 8)
        // Fixed wrap widths, so the page's height is known before it's on screen (Settings never resizes).
        hint.preferredMaxLayoutWidth = width
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.preferredMaxLayoutWidth = width
        messageLabel.maximumNumberOfLines = 2
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.heightAnchor.constraint(equalToConstant: 28).isActive = true   // room for two lines
        let stack = NSStackView(views: [hint, list, messageLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            widthAnchor.constraint(equalToConstant: width),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor),
            list.widthAnchor.constraint(equalTo: stack.widthAnchor),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: ShortcutStore.didChange, object: nil)
        refresh()
    }

    /// Shortcuts changed (here, Restore Defaults, another window): the last assignment's message is out of date. (An
    /// assignment here writes its own message after this.)
    @objc private func storeChanged() {
        messageLabel.stringValue = ""
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func refresh() {
        for (command, recorder) in recorders {
            recorder.shortcut = ShortcutStore.shared.shortcut(for: command)
        }
    }

    /// A scrolling two-column list: command name, shortcut field. Also returns the grid, to measure.
    private func makeList() -> (NSScrollView, NSGridView) {
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 16
        grid.yPlacement = .center

        for group in Commands.groups {
            let title = NSTextField(labelWithString: group.title.uppercased())
            title.font = .systemFont(ofSize: 10, weight: .semibold)
            title.textColor = .secondaryLabelColor
            let row = grid.addRow(with: [title, NSGridCell.emptyContentView])
            if grid.numberOfRows > 1 { row.topPadding = 10 }

            for command in group.commands {
                let recorder = ShortcutRecorderView()
                recorder.commandName = command.settingsTitle
                recorder.onChange = { [weak self] shortcut in self?.assign(shortcut, to: command) }
                recorders.append((command, recorder))
                grid.addRow(with: [NSTextField(labelWithString: command.settingsTitle), recorder])
            }
        }

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(grid)

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = document
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: document.topAnchor, constant: 4),
            grid.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            grid.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 360),
        ])
        return (scrollView, grid)
    }

    private func assign(_ shortcut: Shortcut?, to command: Command) {
        let store = ShortcutStore.shared
        if let shortcut, let owner = store.builtInMenuTitle(using: shortcut) {
            NSSound.beep()
            messageLabel.stringValue = "\(shortcut.displayString) is already used by “\(owner)”."
            refresh()
            return
        }
        let displaced = store.set(shortcut, for: command)
        if let displaced, let shortcut {
            messageLabel.stringValue = "\(shortcut.displayString) moved from “\(displaced.settingsTitle)” to “\(command.settingsTitle)”."
        } else {
            messageLabel.stringValue = ""
        }
    }
}
