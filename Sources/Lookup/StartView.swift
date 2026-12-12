import AppKit

// The blank window's middle (Lookup opened by itself, or its Dock icon clicked with no window open): Lookup's mark, two
// clickable lines — Open PDF… and Restore Last Session, each with its current shortcut — and a hint that a PDF can be
// dropped here or found with ⌘K. The window is an ordinary reader window with no tabs yet, so a PDF opened, dropped or
// chosen in ⌘K fills it. Restore Last Session shows only when a session was saved, with what it brings back. The owner's
// design, 2026-12-12; drawn in code (no image is read at launch).

@MainActor
final class StartView: NSView {
    let openRow: StartRow
    let restoreRow: StartRow
    private let mark = LookupMarkView()
    private let hint = NSTextField(labelWithString: "")

    /// What the lines do (set by the window's controller).
    var onOpen: (() -> Void)?
    var onRestore: (() -> Void)?

    private static let markSize: CGFloat = 64
    private static let rowWidth: CGFloat = 320
    private static let rowHeight: CGFloat = 36
    private static let restoreHeight: CGFloat = 46

    override init(frame: NSRect) {
        openRow = StartRow(symbol: "doc.text", title: "Open PDF…")
        restoreRow = StartRow(symbol: "clock.arrow.circlepath", title: "Restore Last Session")
        super.init(frame: frame)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = Theme.dimText
        hint.alignment = .center
        for view in [mark, openRow, restoreRow, hint] as [NSView] { addSubview(view) }
        openRow.onPress = { [weak self] in self?.onOpen?() }
        restoreRow.onPress = { [weak self] in self?.onRestore?() }
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged), name: ShortcutStore.didChange, object: nil)
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    @objc private func shortcutsChanged() { update() }

    /// Reads the shortcuts and the saved session again.
    func update() {
        let store = ShortcutStore.shared
        openRow.shortcut = store.shortcut(for: Commands.open)?.displayString ?? ""
        restoreRow.shortcut = store.shortcut(for: Commands.restoreSession)?.displayString ?? ""
        let session = Session.saved
        restoreRow.isHidden = session.isEmpty
        restoreRow.detail = Self.summary(session)
        let search = store.shortcut(for: Commands.searchTabs)?.displayString
        hint.stringValue = "Drop a PDF here" + (search.map { ", or press \($0) to search your PDFs" } ?? "")
        needsLayout = true
    }

    /// "1 window, 11 tabs".
    static func summary(_ session: [SavedWindow]) -> String {
        let windows = session.count, tabs = session.reduce(0) { $0 + $1.tabs.count }
        return "\(windows) \(windows == 1 ? "window" : "windows"), \(tabs) \(tabs == 1 ? "tab" : "tabs")"
    }

    override func layout() {
        super.layout()
        hint.sizeToFit()
        let rows: [(NSView, CGFloat)] = [(openRow, Self.rowHeight)] + (restoreRow.isHidden ? [] : [(restoreRow, Self.restoreHeight)])
        let gaps: (afterMark: CGFloat, betweenRows: CGFloat, beforeHint: CGFloat) = (20, 4, 22)
        let height = Self.markSize + gaps.afterMark + rows.reduce(0) { $0 + $1.1 } + CGFloat(rows.count - 1) * gaps.betweenRows
            + gaps.beforeHint + hint.frame.height
        var y = ((bounds.height - height) / 2).rounded()
        mark.frame = NSRect(x: ((bounds.width - Self.markSize) / 2).rounded(), y: y, width: Self.markSize, height: Self.markSize)
        y += Self.markSize + gaps.afterMark
        let x = ((bounds.width - Self.rowWidth) / 2).rounded()
        for (index, (row, rowHeight)) in rows.enumerated() {
            if index > 0 { y += gaps.betweenRows }
            row.frame = NSRect(x: x, y: y, width: Self.rowWidth, height: rowHeight)
            y += rowHeight
        }
        y += gaps.beforeHint
        hint.frame = NSRect(x: ((bounds.width - hint.frame.width) / 2).rounded(), y: y, width: hint.frame.width, height: hint.frame.height)
    }
}

/// One clickable line: a symbol, its title (and a smaller line under it), its shortcut on the right; a rounded
/// highlight under the pointer, like the tab list's rows.
@MainActor
final class StartRow: NSView {
    var onPress: (() -> Void)?
    var shortcut: String {
        get { key.stringValue }
        set { key.stringValue = newValue; setAccessibilityHelp(newValue.isEmpty ? nil : newValue); needsLayout = true }
    }
    var detail: String {
        get { sub.stringValue }
        set { sub.stringValue = newValue; sub.isHidden = newValue.isEmpty; needsLayout = true }
    }
    private let icon = NSImageView()
    private let label: NSTextField
    private let sub = NSTextField(labelWithString: "")
    private let key = NSTextField(labelWithString: "")
    private var hovered = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }

    init(symbol: String, title: String) {
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        icon.contentTintColor = Theme.text
        label.font = .systemFont(ofSize: 13.5)
        label.textColor = Theme.selectedText
        sub.font = .systemFont(ofSize: 11.5)
        sub.textColor = Theme.dimText
        sub.isHidden = true
        key.font = .systemFont(ofSize: 13)
        key.textColor = Theme.dimText
        for view in [icon, label, sub, key] { addSubview(view) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let inset: CGFloat = 14
        icon.frame = NSRect(x: inset, y: (bounds.height - 20) / 2, width: 20, height: 20)
        key.sizeToFit()
        key.frame.origin = NSPoint(x: bounds.width - inset - key.frame.width, y: ((bounds.height - key.frame.height) / 2).rounded())
        label.sizeToFit()
        let textX = icon.frame.maxX + 12
        if sub.isHidden {
            label.frame.origin = NSPoint(x: textX, y: ((bounds.height - label.frame.height) / 2).rounded())
        } else {
            sub.sizeToFit()
            let both = label.frame.height + sub.frame.height
            label.frame.origin = NSPoint(x: textX, y: ((bounds.height - both) / 2).rounded())
            sub.frame.origin = NSPoint(x: textX, y: label.frame.maxY)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered || pressed else { return }
        (pressed ? Theme.selectedRow : Theme.hoverRow).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Theme.rowCornerRadius, yRadius: Theme.rowCornerRadius).fill()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { press() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// What a click does (checks and VoiceOver call it too).
    func press() { onPress?() }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}

/// Lookup's mark, as in its app icon (Resources/AppIcon.svg): two eyes looking up over a page, drawn in code so the
/// blank window reads no image.
@MainActor
final class LookupMarkView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // The icon's 824-unit body (its canvas is 1024, the body from 100 to 924), scaled to the view.
        let unit = bounds.width / 824
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
            NSRect(x: (x - 100) * unit, y: (y - 100) * unit, width: width * unit, height: height * unit)
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(ovalIn: rect(x - r, y - r, 2 * r, 2 * r)).fill()
        }
        let top = NSColor(srgbRed: 0x2B / 255, green: 0x95 / 255, blue: 1, alpha: 1)
        let bottom = NSColor(srgbRed: 0x07 / 255, green: 0x73 / 255, blue: 0xE6 / 255, alpha: 1)
        let body = NSBezierPath(roundedRect: bounds, xRadius: 185 * unit, yRadius: 185 * unit)
        NSGradient(starting: top, ending: bottom)?.draw(in: body, angle: 90)
        for x: CGFloat in [380, 644] {
            circle(x, 512, 132, .white)
            circle(x, 450, 66, NSColor(white: 0x14 / 255, alpha: 1))
            circle(x + 25, 425, 18, .white)
        }
        let page = NSBezierPath(roundedRect: rect(224, 570, 576, 247), xRadius: 33 * unit, yRadius: 33 * unit)
        NSColor(srgbRed: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF2 / 255, alpha: 1).setFill()
        page.fill()
        bottom.setStroke()
        page.lineWidth = 25 * unit
        page.stroke()
        NSColor(srgbRed: 0xB9 / 255, green: 0xC7 / 255, blue: 0xDD / 255, alpha: 1).setFill()
        for (y, width) in [(636, 330), (685, 428), (734, 247)] as [(CGFloat, CGFloat)] {
            NSBezierPath(roundedRect: rect(290, y, width, 25), xRadius: 12.5 * unit, yRadius: 12.5 * unit).fill()
        }
    }
}
