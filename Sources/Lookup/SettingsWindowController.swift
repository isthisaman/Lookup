import AppKit

/// The Settings window (⌘,): tab bar position and behaviour, animation speed, keyboard shortcuts.
@MainActor
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let window = NSWindow(contentViewController: SettingsViewController())
        window.title = "Lookup Settings"
        window.styleMask = [.titled, .closable]
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

@MainActor
private final class SettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let sideButton = NSButton(radioButtonWithTitle: "On the side (vertical tabs)", target: nil, action: nil)
    private let topButton = NSButton(radioButtonWithTitle: "On top (horizontal tabs)", target: nil, action: nil)
    private let edgeCheckbox = NSButton(checkboxWithTitle: "Show it when the pointer touches the left edge",
                                        target: nil, action: nil)
    private let quitCheckbox = NSButton(checkboxWithTitle: "Ask before quitting while PDFs are open",
                                        target: nil, action: nil)
    private let folderCheckbox = NSButton(checkboxWithTitle: "Search also finds PDFs in these folders and their subfolders (⌘K)",
                                          target: nil, action: nil)
    private let folderTable = NSTableView()
    private let folderList = NSScrollView()
    private let addFolderButton = NSButton()
    private let removeFolderButton = NSButton()
    private var folders: [String] = []
    private let quickTapCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let quickTapField = NSTextField()
    private let quickTapStepper = NSStepper()
    private let quickTapLabel = NSTextField(labelWithString: "Counts as quick if let go within")
    private let quickTapUnit = NSTextField(labelWithString: "ms")
    private let durationSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let durationLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private var recorders: [(command: Command, view: ShortcutRecorderView)] = []

    override func loadView() {
        for button in [sideButton, topButton] {
            button.target = self
            button.action = #selector(tabPositionChosen(_:))
        }
        let radios = NSStackView(views: [sideButton, topButton])
        radios.orientation = .vertical
        radios.alignment = .leading
        radios.spacing = 6

        // Show/hide animation length: Off … 1 s, in 0.05 s steps.
        durationSlider.target = self
        durationSlider.action = #selector(durationChanged(_:))
        durationSlider.isContinuous = true
        durationSlider.numberOfTickMarks = 5
        durationSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        durationSlider.setAccessibilityLabel("Show and hide animation length")
        durationLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        durationLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let previewButton = NSButton(title: "Preview", target: self, action: #selector(previewAnimation))
        let durationRow = NSStackView(views: [durationSlider, durationLabel, previewButton])
        durationRow.alignment = .centerY
        durationRow.spacing = 8

        edgeCheckbox.target = self
        edgeCheckbox.action = #selector(edgeRevealChanged(_:))
        quitCheckbox.target = self
        quitCheckbox.action = #selector(quitWarningChanged(_:))
        quitCheckbox.toolTip = "Only ⌘Q and Lookup ▸ Quit ask. Quitting from the Dock, logging out and shutting down never wait."

        // Switching tabs: a quick ⌃⇥ goes to the last active tab (and how quick counts), or ⌃⇥ just cycles.
        quickTapCheckbox.target = self
        quickTapCheckbox.action = #selector(quickTapToggled(_:))
        quickTapCheckbox.toolTip = "On: a quick tap goes to the last active tab, holding goes down the sidebar. "
            + "Off: every tap goes to the next tab down the sidebar."
        let range = Preferences.quickTapRange
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = NSNumber(value: range.lowerBound)
        formatter.maximum = NSNumber(value: range.upperBound)
        formatter.allowsFloats = false
        quickTapField.formatter = formatter
        quickTapField.alignment = .right
        quickTapField.target = self
        quickTapField.action = #selector(quickTapTimeTyped(_:))
        quickTapField.setAccessibilityLabel("Quick tap time in milliseconds")
        quickTapField.widthAnchor.constraint(equalToConstant: 52).isActive = true
        quickTapStepper.minValue = Double(range.lowerBound)
        quickTapStepper.maxValue = Double(range.upperBound)
        quickTapStepper.increment = 50
        quickTapStepper.valueWraps = false
        quickTapStepper.target = self
        quickTapStepper.action = #selector(quickTapTimeStepped(_:))
        quickTapStepper.setAccessibilityLabel("Quick tap time")
        quickTapLabel.textColor = .secondaryLabelColor
        quickTapUnit.textColor = .secondaryLabelColor
        let quickTapTimeRow = NSStackView(views: [quickTapLabel, quickTapField, quickTapStepper, quickTapUnit])
        quickTapTimeRow.spacing = 4
        quickTapTimeRow.alignment = .centerY
        let quickTapBox = NSStackView(views: [quickTapCheckbox, quickTapTimeRow])
        quickTapBox.orientation = .vertical
        quickTapBox.alignment = .leading
        quickTapBox.spacing = 6
        quickTapTimeRow.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)   // under the checkbox's text

        let general = NSGridView(views: [
            [NSTextField(labelWithString: "Tab bar:"), radios],
            [NSTextField(labelWithString: "Hidden sidebar:"), edgeCheckbox],
            [NSTextField(labelWithString: "Switching tabs:"), quickTapBox],
            [NSTextField(labelWithString: "Show/hide animation:"), durationRow],
            [NSTextField(labelWithString: "Quitting:"), quitCheckbox],
        ])
        general.column(at: 0).xPlacement = .trailing
        general.rowAlignment = .firstBaseline
        general.row(at: 3).rowAlignment = .none
        general.row(at: 3).yPlacement = .center
        general.columnSpacing = 8
        general.rowSpacing = 14

        // Search folders: the search bar also finds PDFs in these, even ones never opened.
        let folderSeparator = NSBox()
        folderSeparator.boxType = .separator
        let folderHeader = NSTextField(labelWithString: "Search Folders")
        folderHeader.font = .boldSystemFont(ofSize: 13)
        folderCheckbox.target = self
        folderCheckbox.action = #selector(searchFoldersToggled(_:))
        makeFolderList()
        for (button, image, label, action) in [
            (addFolderButton, NSImage.addTemplateName, "Add Folder…", #selector(addFolders(_:))),
            (removeFolderButton, NSImage.removeTemplateName, "Remove Folder", #selector(removeFolders(_:))),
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
        let folderButtons = NSStackView(views: [addFolderButton, removeFolderButton])
        folderButtons.spacing = 0

        let separator = NSBox()
        separator.boxType = .separator

        let header = NSTextField(labelWithString: "Keyboard Shortcuts")
        header.font = .boldSystemFont(ofSize: 13)
        let hint = NSTextField(wrappingLabelWithString:
            "Click a shortcut, then press the new keys. Delete removes it, Esc cancels.\n"
            + "Switch Tab: see “Switching tabs” above. While the modifier is held, tap again for each next tab down the sidebar "
            + "(Upward goes up), and let go to stay.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let scrollView = makeShortcutList()

        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        let restoreButton = NSButton(title: "Restore Default Shortcuts", target: self, action: #selector(restoreDefaults))

        let stack = NSStackView(views: [general, folderSeparator, folderHeader, folderCheckbox, folderList, folderButtons,
                                        separator, header, hint, scrollView, messageLabel, restoreButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(4, after: header)
        stack.setCustomSpacing(6, after: folderHeader)
        stack.setCustomSpacing(8, after: folderCheckbox)
        stack.setCustomSpacing(0, after: folderList)   // the +/− buttons sit right under the list
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.addSubview(stack)
        var constraints = [
            root.widthAnchor.constraint(equalToConstant: 520),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ]
        for fullWidth in [folderSeparator, folderList, separator, hint, scrollView, messageLabel] as [NSView] {
            constraints.append(fullWidth.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40))
        }
        NSLayoutConstraint.activate(constraints)
        view = root

        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: Preferences.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: ShortcutStore.didChange, object: nil)
        refresh()
    }

    /// A scrolling two-column list: command name, shortcut field.
    private func makeShortcutList() -> NSScrollView {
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
            scrollView.heightAnchor.constraint(equalToConstant: 290),
        ])
        return scrollView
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

    // MARK: Search folders

    private func makeFolderList() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        folderTable.addTableColumn(column)
        folderTable.headerView = nil
        folderTable.style = .plain
        folderTable.rowHeight = 20
        folderTable.allowsMultipleSelection = true
        folderTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        folderTable.dataSource = self
        folderTable.delegate = self
        folderTable.setAccessibilityLabel("Search folders")
        folderList.documentView = folderTable
        folderList.hasVerticalScroller = true
        folderList.autohidesScrollers = true
        folderList.borderType = .bezelBorder
        folderList.heightAnchor.constraint(equalToConstant: 92).isActive = true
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
        updateFolderControls()
    }

    private func updateFolderControls() {
        let on = Preferences.searchesFolders
        folderTable.isEnabled = on
        folderTable.alphaValue = on ? 1 : 0.5
        addFolderButton.isEnabled = on
        removeFolderButton.isEnabled = on && !folderTable.selectedRowIndexes.isEmpty
    }

    @objc private func searchFoldersToggled(_ sender: NSButton) {
        Preferences.searchesFolders = sender.state == .on
    }

    @objc private func addFolders(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders whose PDFs the search bar should find"
        let add: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, self != nil else { return }
            var list = Preferences.searchFolders
            for url in panel.urls where !list.contains(url.path) { list.append(url.path) }
            Preferences.searchFolders = list
        }
        if let window = view.window {
            panel.beginSheetModal(for: window) { response in MainActor.assumeIsolated { add(response) } }
        } else {
            add(panel.runModal())
        }
    }

    @objc private func removeFolders(_ sender: Any?) {
        let selected = folderTable.selectedRowIndexes
        guard !selected.isEmpty else { return }
        Preferences.searchFolders = folders.enumerated().filter { !selected.contains($0.offset) }.map(\.element)
    }

    @objc private func refresh() {
        sideButton.state = Preferences.tabPosition == .side ? .on : .off
        topButton.state = Preferences.tabPosition == .top ? .on : .off
        edgeCheckbox.state = Preferences.showsSidebarAtLeftEdge ? .on : .off
        edgeCheckbox.isEnabled = Preferences.tabPosition == .side   // only a sidebar can peek in from the edge
        quitCheckbox.state = Preferences.warnsBeforeQuitting ? .on : .off
        // The tab-switching key as it's set now (⌃⇥ unless changed below).
        let key = ShortcutStore.shared.shortcut(for: Commands.recentTab)?.displayString ?? "the tab-switching shortcut"
        quickTapCheckbox.title = "A quick \(key) goes to the last active tab (holding goes down the sidebar)"
        quickTapCheckbox.state = Preferences.quickTapGoesBack ? .on : .off
        quickTapField.integerValue = Preferences.quickTapMilliseconds
        quickTapStepper.integerValue = Preferences.quickTapMilliseconds
        for control in [quickTapField, quickTapStepper] as [NSControl] { control.isEnabled = Preferences.quickTapGoesBack }
        for label in [quickTapLabel, quickTapUnit] {
            label.textColor = Preferences.quickTapGoesBack ? .secondaryLabelColor : .tertiaryLabelColor
        }
        folderCheckbox.state = Preferences.searchesFolders ? .on : .off
        if folders != Preferences.searchFolders {
            folders = Preferences.searchFolders
            folderTable.reloadData()
        }
        updateFolderControls()
        durationSlider.doubleValue = Preferences.tabBarAnimationDuration
        showDuration(Preferences.tabBarAnimationDuration)
        for (command, recorder) in recorders {
            recorder.shortcut = ShortcutStore.shared.shortcut(for: command)
        }
    }

    @objc private func tabPositionChosen(_ sender: NSButton) {
        Preferences.tabPosition = sender === sideButton ? .side : .top
    }

    @objc private func edgeRevealChanged(_ sender: NSButton) {
        Preferences.showsSidebarAtLeftEdge = sender.state == .on
    }

    @objc private func quickTapToggled(_ sender: NSButton) {
        Preferences.quickTapGoesBack = sender.state == .on
    }

    @objc private func quickTapTimeTyped(_ sender: NSTextField) {
        Preferences.quickTapMilliseconds = sender.integerValue
    }

    @objc private func quickTapTimeStepped(_ sender: NSStepper) {
        Preferences.quickTapMilliseconds = Int(sender.doubleValue)
    }

    @objc private func quitWarningChanged(_ sender: NSButton) {
        Preferences.warnsBeforeQuitting = sender.state == .on
    }

    @objc private func durationChanged(_ sender: NSSlider) {
        let seconds = (sender.doubleValue / 0.05).rounded() * 0.05
        Preferences.tabBarAnimationDuration = seconds
        showDuration(seconds)
    }

    private func showDuration(_ seconds: Double) {
        durationLabel.stringValue = seconds == 0 ? "Off" : String(format: "%.2f s", seconds)
        durationSlider.setAccessibilityValueDescription(durationLabel.stringValue)
    }

    /// Hides the tab bar and shows it again, so the speed can be judged right here.
    @objc private func previewAnimation() {
        Preferences.tabsHidden.toggle()
        let wait = max(Preferences.tabBarAnimationDuration, 0.1) + 0.35
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            Preferences.tabsHidden.toggle()
        }
    }

    @objc private func restoreDefaults() {
        ShortcutStore.shared.restoreDefaults()
        messageLabel.stringValue = "All shortcuts are back to their defaults."
    }
}

/// A field showing a shortcut. Click it, then press keys to record a new one.
@MainActor
final class ShortcutRecorderView: NSView {
    var shortcut: Shortcut? {
        didSet { refresh() }
    }

    /// Called with the newly recorded shortcut, or nil when the user removes it.
    var onChange: ((Shortcut?) -> Void)?

    /// The command this field belongs to, for VoiceOver ("Close Tab shortcut").
    var commandName = "" {
        didSet { refresh() }
    }

    private var monitor: Any?
    private var liveModifiers: NSEvent.ModifierFlags = []
    private let clearButton = NSButton()
    private var isRecording: Bool { monitor != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Remove Shortcut")
        clearButton.isBordered = false
        clearButton.imagePosition = .imageOnly
        clearButton.contentTintColor = .tertiaryLabelColor
        clearButton.toolTip = "Remove shortcut"
        clearButton.target = self
        clearButton.action = #selector(clearClicked)
        addSubview(clearButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 160, height: 24) }
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        clearButton.frame = NSRect(x: bounds.width - 22, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }

    override func mouseDown(with event: NSEvent) {
        isRecording ? stopRecording() : startRecording()
    }

    override func accessibilityPerformPress() -> Bool {
        startRecording()
        return true
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        stopRecording()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        guard let newWindow else { return }
        // Closing Settings or switching away must disarm the field, or it would grab the next key press.
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowStoppedBeingActive),
                                                   name: name, object: newWindow)
        }
    }

    @objc private func windowStoppedBeingActive(_ notification: Notification) {
        stopRecording()
    }

    /// Space or Return starts recording when the field has keyboard focus (Full Keyboard Access).
    override func keyDown(with event: NSEvent) {
        let bare = event.modifierFlags.intersection(Shortcut.usableModifiers).isEmpty
        if !isRecording, bare, [49, 36, 76].contains(event.keyCode) {   // Space, Return, Enter
            startRecording()
        } else {
            super.keyDown(with: event)
        }
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    private func startRecording() {
        guard !isRecording, window?.makeFirstResponder(self) == true else { return }
        liveModifiers = []
        // A local monitor sees key presses before menus do, so ⌘Q here is captured, not run.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let used = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return used ? nil : event
        }
        refresh()
    }

    private func stopRecording() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        liveModifiers = []
        refresh()
    }

    /// Returns true when the event was used for recording and should go no further.
    private func handle(_ event: NSEvent) -> Bool {
        // Key presses go to the key window; if that's no longer Settings, stop recording.
        guard window?.isKeyWindow == true else {
            stopRecording()
            return false
        }
        let modifiers = event.modifierFlags.intersection(Shortcut.usableModifiers)
        if event.type == .flagsChanged {
            liveModifiers = modifiers
            refresh()
            return true
        }
        if modifiers.isEmpty && event.keyCode == 53 {                            // Esc: cancel
            stopRecording()
            return true
        }
        if modifiers.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {  // Delete: remove
            stopRecording()
            onChange?(nil)
            return true
        }
        guard let recorded = Shortcut(event: event) else {
            NSSound.beep()   // needs ⌘, ⌃ or ⌥
            return true
        }
        stopRecording()
        onChange?(recorded)
        return true
    }

    @objc private func clearClicked() {
        stopRecording()
        onChange?(nil)
    }

    private var displayText: String {
        if isRecording { return liveModifiers.isEmpty ? "Type shortcut…" : Shortcut.symbols(for: liveModifiers) }
        return shortcut?.displayString ?? "None"
    }

    private func refresh() {
        clearButton.isHidden = isRecording || shortcut == nil
        setAccessibilityLabel(commandName.isEmpty ? "Shortcut" : "\(commandName) shortcut")
        setAccessibilityValue(displayText)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        NSColor.controlBackgroundColor.setFill()
        frame.fill()
        frame.lineWidth = isRecording ? 2 : 1
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        frame.stroke()

        let color: NSColor = isRecording ? .secondaryLabelColor : (shortcut == nil ? .tertiaryLabelColor : .labelColor)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: color]
        let text = displayText as NSString
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                  withAttributes: attributes)
    }
}
