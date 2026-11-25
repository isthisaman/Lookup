import AppKit

/// Lookup's dark look: a gray sidebar beside a black page area.
/// Values were measured from the reference screenshot.
@MainActor
enum Theme {
    static let sidebar = gray(0x25)
    static let content = NSColor.black
    static let divider = gray(0x42)
    static let selectedRow = gray(0x3B)
    static let hoverRow = gray(0x30)
    static let text = gray(0xA5)
    static let selectedText = gray(0xF1)
    static let dimText = gray(0x64)
    static let rowCornerRadius: CGFloat = 7

    // Split view: the line on top of the half you're in, and the outline of the other half's tab in the list.
    static let splitFocusLine = NSColor.systemBlue
    static let splitFocusLineThickness: CGFloat = 4
    static let partnerRowBorder = gray(0x4A)
    /// The round swap button that shows on the split divider while the pointer is over it.
    static let swapButtonSize: CGFloat = 26

    // Search bar (⌘K): the field and the results list float over a dimmed, blurred window.
    static let searchPanel = gray(0x1C)
    static let panelBorder = NSColor(white: 1, alpha: 0.10)
    static let searchCornerRadius: CGFloat = 12

    private static func gray(_ value: Int) -> NSColor {
        let level = CGFloat(value) / 255
        return NSColor(srgbRed: level, green: level, blue: level, alpha: 1)
    }
}

/// A plain view filled with one color. Its y axis points down.
final class ColorView: NSView {
    init(color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
}
