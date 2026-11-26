import AppKit

/// The PDF's name, shown at the top of the page for a moment after switching tabs (handy with the sidebar
/// hidden). Looks like the find bar and the page box; never takes clicks. `ReaderContentView` places it and
/// fades it in and out.
@MainActor
final class TitleBannerView: NSView {
    private let label = NSTextField(labelWithString: "")
    private static let padding: CGFloat = 16
    /// Space above and below the text when it wraps onto more than one line.
    private static let verticalPadding: CGFloat = 8
    /// A name too long for one line wraps onto at most this many (the last one is cut short only beyond that).
    static let maxLines = 3

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.searchPanel.cgColor
        layer?.cornerRadius = FindLook.cornerRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.panelBorder.cgColor
        shadow = {
            let shadow = NSShadow()   // the find bar's
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            return shadow
        }()
        alphaValue = 0
        setAccessibilityElement(false)   // VoiceOver hears it as an announcement instead
        label.font = .systemFont(ofSize: FindLook.fontSize, weight: .semibold)
        label.textColor = Theme.selectedText
        label.alignment = .center
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = Self.maxLines
        label.cell?.wraps = true
        label.cell?.truncatesLastVisibleLine = true
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue; layoutLabel() }
    }

    /// How wide the whole name is on one line, padding included.
    var fittingWidth: CGFloat { ceil(oneLineWidth) + 2 * Self.padding }

    /// The label's own width for the name on one line. Measured by its cell, not as plain text: the cell adds a
    /// few points of padding, and a label given only the text's width wraps its last word onto a second line.
    private var oneLineWidth: CGFloat {
        label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 100_000, height: 1_000)).width ?? 0
    }

    /// How many lines the name is drawn on (for the checks).
    var drawnLines: Int {
        let line = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 100_000, height: 1_000)).height ?? 1
        let drawn = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: 10_000)).height ?? 0
        return max(1, Int((drawn / max(line, 1)).rounded()))
    }

    /// Its size within `maxWidth`: the whole name on one line if it fits, else wrapped onto up to `maxLines`
    /// lines at the full `maxWidth` (taller, never cut short in the middle).
    func size(fitting maxWidth: CGFloat) -> NSSize {
        let room = max(0, maxWidth - 2 * Self.padding)
        if ceil(oneLineWidth) <= room { return NSSize(width: fittingWidth, height: FindLook.height) }
        let text = textHeight(width: room)
        return NSSize(width: maxWidth, height: max(FindLook.height, ceil(text) + 2 * Self.verticalPadding))
    }

    /// How tall the name is when wrapped to `width` (at most `maxLines` lines).
    private func textHeight(width: CGFloat) -> CGFloat {
        let wrapped = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 0
        let line = ceil((label.font ?? .systemFont(ofSize: 13)).boundingRectForFont.height)
        return min(wrapped, line * CGFloat(Self.maxLines) + 2)
    }

    /// Whether the whole name fits in the label as laid out (for the checks).
    var showsWholeName: Bool {
        let full = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: 10_000)).height ?? 0
        return full <= label.frame.height + 0.5
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutLabel() }

    private func layoutLabel() {
        let width = max(0, bounds.width - 2 * Self.padding)
        let height = min(textHeight(width: width), max(0, bounds.height))
        label.frame = NSRect(x: Self.padding, y: ((bounds.height - height) / 2).rounded(), width: width, height: ceil(height))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the page under it
}
