import AppKit

// Settings ▸ Highlights ▸ Colours: one row per colour (1 to 8), each a swatch (click: the colour panel), an optional name and a remove
// button, and + under them. Changing a colour repaints every highlight that uses it; removing one that's in use says
// how many use it first, and they take the first colour.

@MainActor
final class HighlightColorsView: NSView, NSTextFieldDelegate {
    private let rows = NSStackView()
    let addButton = NSButton()
    /// What the rows show (they're rebuilt only when the colours change elsewhere, so a colour being dragged in a
    /// well isn't interrupted).
    private(set) var shown: [HighlightColor] = []
    /// The rows are being rebuilt: their fields ending editing as they go must not save (their places are stale).
    private var rebuilding = false

    init() {
        super.init(frame: .zero)
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 4
        addButton.image = NSImage(named: NSImage.addTemplateName)
        addButton.bezelStyle = .smallSquare
        addButton.imagePosition = .imageOnly
        addButton.toolTip = "Add a colour"
        addButton.setAccessibilityLabel("Add a colour")
        addButton.target = self
        addButton.action = #selector(addColor(_:))
        addButton.widthAnchor.constraint(equalToConstant: 26).isActive = true
        addButton.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let stack = NSStackView(views: [rows, addButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            // Room for all eight, so the Settings page's height doesn't change as colours come and go.
            rows.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(HighlightColor.maxCount) * 28 - 4),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Preferences.didChange, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// A name being typed is saved first, with the rows it was typed in (a click on + or − doesn't end typing).
    private func commitTyping() {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField, field.isDescendant(of: rows) else { return }
        window?.makeFirstResponder(nil)
    }

    @objc private func refresh() {
        guard !rebuilding else { return }
        commitTyping()
        let colors = Preferences.highlightColors
        guard colors != shown else { return }
        rebuilding = true
        defer { rebuilding = false }
        shown = colors
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, color) in colors.enumerated() {
            rows.addArrangedSubview(makeRow(color, index: index, removable: colors.count > 1))
        }
        addButton.isEnabled = colors.count < HighlightColor.maxCount
    }

    private func makeRow(_ color: HighlightColor, index: Int, removable: Bool) -> NSView {
        // A round swatch, as in the marker palette (a colour well per row cost ~4 MB more while Settings was open);
        // clicking it opens the colour panel on that colour, saved a moment after each change.
        let swatch = SwatchButton(color: color.color, label: "Colour \(index + 1): click to change it")
        swatch.onClick = { ColorMenuActions.shared.beginChanging(color.id) }
        swatch.widthAnchor.constraint(equalToConstant: 30).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let name = NSTextField()
        name.stringValue = color.name ?? ""
        name.placeholderString = "No name"
        name.tag = index
        name.delegate = self
        name.setAccessibilityLabel("Name of colour \(index + 1)")
        name.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let remove = NSButton()
        remove.image = NSImage(named: NSImage.removeTemplateName)
        remove.bezelStyle = .smallSquare
        remove.imagePosition = .imageOnly
        remove.toolTip = "Remove this colour"
        remove.setAccessibilityLabel("Remove colour \(index + 1)")
        remove.tag = index
        remove.target = self
        remove.action = #selector(removeColor(_:))
        remove.isEnabled = removable
        remove.widthAnchor.constraint(equalToConstant: 26).isActive = true
        remove.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let row = NSStackView(views: [swatch, name, remove])
        row.spacing = 8
        return row
    }

    /// Saves `colors` without rebuilding the rows (they already show it).
    private func save(_ colors: [HighlightColor]) {
        shown = colors
        Preferences.highlightColors = colors
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !rebuilding, let field = notification.object as? NSTextField, shown.indices.contains(field.tag) else { return }
        // The name goes into the colours as they are now: one may have changed elsewhere while it was typed (the
        // colour panel, the marker palette), which writing back `shown` would undo.
        var colors = Preferences.highlightColors
        guard let index = colors.firstIndex(where: { $0.id == shown[field.tag].id }) else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (colors[index].name ?? "") != name else { return }
        let changedElsewhere = colors != shown
        colors[index].name = name.isEmpty ? nil : name
        if changedElsewhere { Preferences.highlightColors = colors } else { save(colors) }   // (rows rebuilt / kept)
    }

    /// +: a new colour (one not in the list yet, from a few pleasant ones), unnamed.
    @objc func addColor(_ sender: Any?) {
        commitTyping()
        HighlightColorEditing.addColor()   // rebuilt by `refresh`
    }

    /// −: removes a colour; if highlights use it, asks first (they take the first remaining colour).
    @objc func removeColor(_ sender: NSButton) {
        commitTyping()
        guard shown.indices.contains(sender.tag) else { return }
        HighlightColorEditing.removeColor(shown[sender.tag].id, asking: window)
    }
}


// MARK: - Editing a colour from anywhere (Settings, the marker palette's swatches)

/// Adding, removing, renaming and recolouring the highlight colours. A colour is changed in place (same id), so every
/// highlight and note in it changes with it.
@MainActor
enum HighlightColorEditing {
    /// Adds a colour (one not in the list yet, from a few pleasant ones), unnamed; returns its id. Nil at 8.
    @discardableResult
    static func addColor() -> String? {
        var colors = Preferences.highlightColors
        guard colors.count < HighlightColor.maxCount else { return nil }
        let spares = HighlightColor.defaults.map(\.color) + [ThemeColor(hex: 0xFFC48A), ThemeColor(hex: 0x9EE6E0), ThemeColor(hex: 0xC9C9C9)]
        let color = spares.first { spare in !colors.contains { $0.color == spare } } ?? ThemeColor(hex: 0xFFC48A)
        let added = HighlightColor.new(color)
        colors.append(added)
        Preferences.highlightColors = colors
        return added.id
    }

    /// Removes a colour (never the last one). If highlights or notes use it, asks first (on `window`, if given); they
    /// take the first remaining colour.
    static func removeColor(_ id: String, asking window: NSWindow?) {
        let colors = Preferences.highlightColors
        guard colors.count > 1, colors.contains(where: { $0.id == id }) else { return }
        let used = HighlightStore.shared.count(usingColor: id)
        let finish: @MainActor () -> Void = {
            // The colours as they are by now: they may have changed while the question was up.
            let now = Preferences.highlightColors
            let left = now.filter { $0.id != id }
            guard !left.isEmpty, left.count < now.count else { return }
            HighlightStore.shared.replaceColor(id, with: left[0].id)
            Preferences.highlightColors = left
        }
        guard used > 0 else { finish(); return }
        let alert = NSAlert()
        alert.messageText = "Remove this colour?"
        alert.informativeText = used == 1 ? "1 highlight or note uses it. It will take the first colour."
            : "\(used) highlights and notes use it. They will take the first colour."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if let window {
            alert.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { if response == .alertFirstButtonReturn { finish() } }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            finish()
        }
    }

    /// Gives a colour a name (blank: none).
    static func rename(_ id: String, to name: String) {
        var colors = Preferences.highlightColors
        guard let index = colors.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (colors[index].name ?? "") != trimmed else { return }
        colors[index].name = trimmed.isEmpty ? nil : trimmed
        Preferences.highlightColors = colors
    }

    /// Changes a colour (every highlight and note in it follows).
    static func recolor(_ id: String, to color: ThemeColor) {
        var colors = Preferences.highlightColors
        guard let index = colors.firstIndex(where: { $0.id == id }), colors[index].color != color else { return }
        colors[index].color = color
        Preferences.highlightColors = colors
    }

    /// Asks for a colour's name in a sheet on `window` (or on its own).
    static func askName(for id: String, on window: NSWindow?) {
        guard let color = Preferences.highlightColors.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Name this colour"
        alert.informativeText = "Leave it empty for no name."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = color.name ?? ""
        field.placeholderString = "No name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        let save: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { rename(id, to: field.stringValue) }
        }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { save(response) } }
        } else {
            save(alert.runModal())
        }
    }

    /// The right-click menu of a colour in the marker palette.
    static func menu(for id: String, on window: NSWindow?) -> NSMenu {
        let menu = NSMenu()
        let colors = Preferences.highlightColors
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = ColorMenuActions.shared
            item.representedObject = ColorMenuActions.Target(id: id, window: window)
            menu.addItem(item)
        }
        add("Change Colour…", #selector(ColorMenuActions.change(_:)))
        add("Name…", #selector(ColorMenuActions.name(_:)))
        menu.addItem(.separator())
        add("Add a Colour", #selector(ColorMenuActions.addColor(_:)), enabled: colors.count < HighlightColor.maxCount)
        add("Remove Colour…", #selector(ColorMenuActions.remove(_:)), enabled: colors.count > 1)
        return menu
    }
}

/// The palette menu's actions, and the colour panel while it's changing one of the colours.
@MainActor
final class ColorMenuActions: NSObject {
    static let shared = ColorMenuActions()

    final class Target: NSObject {
        let id: String
        weak var window: NSWindow?
        init(id: String, window: NSWindow?) {
            self.id = id
            self.window = window
        }
    }

    private func target(_ sender: Any?) -> Target? { (sender as? NSMenuItem)?.representedObject as? Target }

    @objc func change(_ sender: Any?) { if let target = target(sender) { beginChanging(target.id) } }
    @objc func name(_ sender: Any?) { if let target = target(sender) { HighlightColorEditing.askName(for: target.id, on: target.window) } }
    @objc func remove(_ sender: Any?) {
        if let target = target(sender) { HighlightColorEditing.removeColor(target.id, asking: target.window) }
    }

    /// Adds a colour and opens the colour panel on it, to pick what it is.
    @objc func addColor(_ sender: Any?) {
        if let id = HighlightColorEditing.addColor() { beginChanging(id) }
    }

    /// The colour being changed in the colour panel.
    private(set) var changing: String?
    private var pending: ThemeColor?

    /// Opens the colour panel on a colour; what's picked there becomes that colour (saved a moment after each change,
    /// so dragging across the wheel doesn't redraw pages at every step).
    func beginChanging(_ id: String) {
        // A colour picked a moment ago for the one before is saved to that one first.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(savePicked), object: nil)
        savePicked()
        guard let color = Preferences.highlightColors.first(where: { $0.id == id }) else { return }
        changing = id
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.setTarget(nil)
        panel.color = color.color.nsColor
        panel.setTarget(self)
        panel.setAction(#selector(picked(_:)))
        panel.isContinuous = true
        panel.orderFront(nil)
    }

    @objc private func picked(_ sender: NSColorPanel) {
        guard changing != nil else { return }
        pending = ThemeColor(sender.color)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(savePicked), object: nil)
        perform(#selector(savePicked), with: nil, afterDelay: 0.15)
    }

    @objc private func savePicked() {
        guard let id = changing, let pending else { return }
        self.pending = nil
        HighlightColorEditing.recolor(id, to: pending)
    }
}
