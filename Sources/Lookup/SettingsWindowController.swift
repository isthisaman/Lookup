import AppKit

/// The Settings window (⌘,): a list of pages on the left (`SettingsPage`), the chosen page on the right. Each page
/// is built from `SettingsList`, and ends with Restore Defaults and a ? button that opens its Help topic.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static var current: SettingsWindowController?
    /// The page on show when Settings was last closed: ⌘, opens it there again.
    private static var lastPage: SettingsPage = .general

    /// The Settings window, made when it's needed and let go when it closes (it holds ~15 MB while open).
    static var shared: SettingsWindowController {
        if let current { return current }
        let made = SettingsWindowController()
        current = made
        return made
    }

    /// Whether the Settings window exists (open, or closing this very moment).
    static var exists: Bool { current != nil }

    private let pages = SettingsViewController()

    private init() {
        // The window's title follows the view controller's title: the page's name.
        let window = NSWindow(contentViewController: pages)
        window.styleMask = [.titled, .closable]
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        pages.select(Self.lastPage)
        window.center()
        window.setFrameAutosaveName("LookupSettings")
    }

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)   // ends typing in a field (a colour's name, a number), keeping it
        Self.lastPage = page
        // Let go of the window once AppKit is done closing it, unless it was opened again meanwhile.
        DispatchQueue.main.async { [self] in
            if Self.current === self, window?.isVisible != true { Self.current = nil }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The page on show.
    var page: SettingsPage { pages.page }

    /// Opens Settings at `page`.
    func show(_ page: SettingsPage) {
        pages.select(page)
        showWindow(nil)
    }

    /// The view of one page (built with the window; only the chosen one is visible).
    func view(of page: SettingsPage) -> SettingsPageView? {
        _ = window
        return pages.pageViews[page]
    }
}

@MainActor
private final class SettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var page: SettingsPage = .general
    private(set) var pageViews: [SettingsPage: SettingsPageView] = [:]
    private let sidebar = NSTableView()

    override func loadView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("page"))
        sidebar.addTableColumn(column)
        sidebar.headerView = nil
        sidebar.style = .sourceList
        sidebar.rowHeight = 28
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.setAccessibilityLabel("Settings pages")
        let sidebarScroll = NSScrollView()
        sidebarScroll.documentView = sidebar
        sidebarScroll.drawsBackground = false
        sidebarScroll.hasVerticalScroller = false
        let sidebarBackground = NSVisualEffectView()
        sidebarBackground.material = .sidebar
        sidebarBackground.blendingMode = .behindWindow
        let divider = NSBox()
        divider.boxType = .separator

        let root = NSView()
        var constraints: [NSLayoutConstraint] = []
        for view in [sidebarBackground, sidebarScroll, divider] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        constraints += [
            sidebarBackground.topAnchor.constraint(equalTo: root.topAnchor),
            sidebarBackground.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebarBackground.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebarBackground.widthAnchor.constraint(equalToConstant: 180),
            sidebarScroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            sidebarScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebarScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebarScroll.trailingAnchor.constraint(equalTo: sidebarBackground.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebarBackground.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
        ]
        for page in SettingsPage.allCases {
            let view = SettingsPageView(page: page)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.isHidden = true
            root.addSubview(view)
            pageViews[page] = view
            constraints += [
                view.topAnchor.constraint(equalTo: root.topAnchor),
                view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
                view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ]
        }
        // As wide as the widest page needs, as tall as the tallest: switching pages never resizes the window.
        let width = pageViews.values.map(\.fittingSize.width).max() ?? 520
        let height = pageViews.values.map(\.fittingSize.height).max() ?? 400
        constraints += [
            root.widthAnchor.constraint(equalToConstant: 181 + max(width, 520)),
            root.heightAnchor.constraint(equalToConstant: max(height, 360)),
        ]
        NSLayoutConstraint.activate(constraints)
        view = root
        select(page)
    }

    func select(_ page: SettingsPage) {
        _ = view
        self.page = page
        for (each, view) in pageViews { view.isHidden = each != page }
        title = page.title
        if let row = SettingsPage.allCases.firstIndex(of: page), sidebar.selectedRow != row {
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { SettingsPage.allCases.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let page = SettingsPage.allCases[row]
        let cell = NSTableCellView()
        let icon = NSImageView(image: NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil) ?? NSImage())
        let label = NSTextField(labelWithString: page.title)
        for view in [icon, label] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        cell.imageView = icon
        cell.textField = label
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebar.selectedRow
        guard SettingsPage.allCases.indices.contains(row) else {
            // Clicking empty space would leave no page chosen; keep the current one.
            select(page)
            return
        }
        select(SettingsPage.allCases[row])
    }
}

/// One Settings page: its settings at the top, Restore Defaults and the Help button at the bottom.
@MainActor
final class SettingsPageView: NSView {
    let page: SettingsPage
    let form: SettingsForm
    let restoreButton = NSButton(title: "Restore Defaults", target: nil, action: nil)
    let helpButton = NSButton(title: "", target: nil, action: nil)
    let messageLabel = NSTextField(labelWithString: "")

    init(page: SettingsPage) {
        self.page = page
        form = SettingsForm(SettingsList.on(page))
        super.init(frame: .zero)
        restoreButton.target = self
        restoreButton.action = #selector(restoreDefaults)
        restoreButton.toolTip = "Put every setting on this page back the way Lookup comes"
        helpButton.bezelStyle = .helpButton
        helpButton.target = self
        helpButton.action = #selector(openHelp)
        helpButton.toolTip = "Help about \(page.title)"
        helpButton.setAccessibilityLabel("Help about \(page.title)")
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byTruncatingTail

        for view in [form, restoreButton, messageLabel, helpButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            form.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            form.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
            restoreButton.topAnchor.constraint(greaterThanOrEqualTo: form.bottomAnchor, constant: 24),
            restoreButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            restoreButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            messageLabel.leadingAnchor.constraint(equalTo: restoreButton.trailingAnchor, constant: 10),
            messageLabel.centerYAnchor.constraint(equalTo: restoreButton.centerYAnchor),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: helpButton.leadingAnchor, constant: -10),
            helpButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            helpButton.centerYAnchor.constraint(equalTo: restoreButton.centerYAnchor),
        ])
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The message is about the reset just done; any later change makes it stale.
        for name in [SettingsForm.didChange, ShortcutStore.didChange, Preferences.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(clearMessage), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc func restoreDefaults() {
        // Typing ends first (a button click doesn't end it): a field still being typed in would otherwise store
        // what it shows over the default afterwards (Math shortcuts, Extra packages).
        window?.makeFirstResponder(nil)
        SettingsList.restoreDefaults(on: page)
        messageLabel.stringValue = page == .shortcuts ? "All shortcuts are back to their defaults."
            : "\(page.title) settings are back to their defaults."
    }

    @objc func openHelp() {
        HelpWindowController.shared.show(topic: HelpDocument.topicID(for: page))
    }

    @objc private func clearMessage() {
        messageLabel.stringValue = ""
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
