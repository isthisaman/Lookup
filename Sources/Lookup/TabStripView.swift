import AppKit

@MainActor
protocol TabStripDelegate: AnyObject {
    func tabStrip(_ strip: TabStripView, didSelectTabAt index: Int)
    func tabStrip(_ strip: TabStripView, didCloseTabAt index: Int)
    func tabStrip(_ strip: TabStripView, menuForTabAt index: Int) -> NSMenu?
    func tabStripDidRequestOpen(_ strip: TabStripView)
}

/// The list of tabs: stacked top-to-bottom in the sidebar, or left-to-right in the top bar.
/// Ends with an "Open PDF…" row (a "+" button in the top bar).
@MainActor
final class TabStripView: NSView {
    enum Orientation { case vertical, horizontal }

    weak var delegate: TabStripDelegate?

    var orientation: Orientation = .vertical {
        didSet {
            guard orientation != oldValue else { return }
            configureScrolling()
            layoutItems()
            scrollSelectedIntoView()
        }
    }

    // Measured from the reference sidebar: 28pt rows on a 30pt pitch, 10pt side margins.
    static let rowHeight: CGFloat = 28
    private static let rowGap: CGFloat = 2
    private static let sideMargin: CGFloat = 10
    private static let topMargin: CGFloat = 8

    private let scrollView = TabScrollView()
    private let documentView = FlippedView()
    private var items: [TabItemView] = []
    private let openItem = TabItemView(style: .openButton)
    private var selectedIndex = -1

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        addSubview(scrollView)

        openItem.toolTip = "Open PDF…"
        openItem.onSelect = { [weak self] in
            guard let self else { return }
            self.delegate?.tabStripDidRequestOpen(self)
        }
        documentView.addSubview(openItem)
        configureScrolling()
        // Legacy (always-visible) scroll bars would eat into the narrow bar; keep them overlaid.
        NotificationCenter.default.addObserver(self, selector: #selector(scrollerStyleChanged),
                                               name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    @objc private func scrollerStyleChanged() {
        scrollView.scrollerStyle = .overlay
        layoutItems()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows one tab per title and highlights `selectedIndex` (and outlines `partnerIndex`, the other half
    /// of a split).
    func update(titles: [String], toolTips: [String], selectedIndex: Int, partnerIndex: Int? = nil) {
        while items.count < titles.count {
            let item = TabItemView(style: .tab)
            item.onSelect = { [weak self, weak item] in
                guard let self, let item else { return }
                self.delegate?.tabStrip(self, didSelectTabAt: item.index)
            }
            item.onClose = { [weak self, weak item] in
                guard let self, let item else { return }
                self.delegate?.tabStrip(self, didCloseTabAt: item.index)
            }
            item.onMenu = { [weak self, weak item] in
                guard let self, let item else { return nil }
                return self.delegate?.tabStrip(self, menuForTabAt: item.index)
            }
            documentView.addSubview(item)
            items.append(item)
        }
        while items.count > titles.count {
            items.removeLast().removeFromSuperview()
        }
        for (index, item) in items.enumerated() {
            item.index = index
            item.title = titles[index]
            item.toolTip = toolTips[index]
            item.isSelected = index == selectedIndex
            item.isPartner = index == partnerIndex
        }
        self.selectedIndex = selectedIndex
        layoutItems()
        scrollSelectedIntoView()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutItems()
    }

    private func configureScrolling() {
        let vertical = orientation == .vertical
        scrollView.hasVerticalScroller = vertical
        scrollView.hasHorizontalScroller = false   // the top bar scrolls by wheel/trackpad, no scroller
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = vertical ? .automatic : .none
        scrollView.horizontalScrollElasticity = vertical ? .none : .automatic
        scrollView.convertsVerticalWheel = !vertical
        openItem.showsTitle = vertical
    }

    private func layoutItems() {
        scrollView.frame = bounds
        let visible = bounds.size   // not contentSize: a scroller must never shrink the rows
        let rowHeight = Self.rowHeight, gap = Self.rowGap

        switch orientation {
        case .vertical:
            let margin = Self.sideMargin, width = max(0, visible.width - 2 * margin)
            var y = Self.topMargin
            for item in items + [openItem] {
                item.frame = NSRect(x: margin, y: y, width: width, height: rowHeight)
                y += rowHeight + gap
            }
            documentView.frame = NSRect(x: 0, y: 0, width: visible.width, height: max(visible.height, y - gap + Self.topMargin))

        case .horizontal:
            let margin: CGFloat = 6, spacing: CGFloat = 4
            let y = max(0, (visible.height - rowHeight) / 2)
            let count = CGFloat(items.count)
            let room = visible.width - 2 * margin - rowHeight - spacing   // leave space for the "+" button
            let fitWidth = count == 0 ? 0 : (room - (count - 1) * spacing) / count
            let tabWidth = min(220, max(120, fitWidth))
            var x = margin
            for item in items {
                item.frame = NSRect(x: x, y: y, width: tabWidth, height: rowHeight)
                x += tabWidth + spacing
            }
            openItem.frame = NSRect(x: x, y: y, width: rowHeight, height: rowHeight)
            x += rowHeight + margin
            documentView.frame = NSRect(x: 0, y: 0, width: max(visible.width, x), height: visible.height)
        }
        (items + [openItem]).forEach { $0.updateHoverFromMouse() }
    }

    private func scrollSelectedIntoView() {
        guard items.indices.contains(selectedIndex) else { return }
        let item = items[selectedIndex]
        item.scrollToVisible(item.bounds)
    }
}

/// One row: icon, title, and a close button that appears on hover.
/// The `.openButton` style is the dim "+ Open PDF…" row at the end of the list.
@MainActor
final class TabItemView: NSView {
    enum Style { case tab, openButton }

    let style: Style
    var index = 0
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onMenu: (() -> NSMenu?)?

    var title = "" {
        didSet { label.stringValue = title; setAccessibilityLabel(title) }
    }

    var isSelected = false {
        didSet { if isSelected != oldValue { refresh() } }
    }

    /// The tab in the other half of a split: outlined, fainter than the selected one.
    var isPartner = false {
        didSet { if isPartner != oldValue { refresh() } }
    }

    /// False in the top bar's "+" button, which shows only the icon.
    var showsTitle = true {
        didSet { label.isHidden = !showsTitle; layoutParts() }
    }

    private var isHovered = false {
        didSet { if isHovered != oldValue { refresh() } }
    }

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let closeButton = NSButton()

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)

        let symbol = style == .tab ? "doc.text" : "plus"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)

        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .bold))
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = Theme.text
        closeButton.toolTip = "Close Tab"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)

        addSubview(icon)
        addSubview(label)
        addSubview(closeButton)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        setAccessibilityElement(true)
        if style == .openButton {
            title = "Open PDF…"            // didSet doesn't run inside init, so apply it by hand
            label.stringValue = title
            setAccessibilityLabel(title)
            setAccessibilityRole(.button)
        } else {
            setAccessibilityRole(.radioButton)
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutParts()
    }

    private func layoutParts() {
        let width = bounds.width, height = bounds.height
        let iconX = showsTitle ? 10 : (width - 16) / 2
        icon.frame = NSRect(x: iconX, y: (height - 16) / 2, width: 16, height: 16)
        closeButton.frame = NSRect(x: width - 24, y: (height - 18) / 2, width: 18, height: 18)
        let labelHeight = label.intrinsicContentSize.height
        let labelEnd = style == .tab ? closeButton.frame.minX - 4 : width - 10
        label.frame = NSRect(x: 34, y: (height - labelHeight) / 2, width: max(0, labelEnd - 34), height: labelHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor? = (style == .tab && isSelected) ? Theme.selectedRow : (isHovered ? Theme.hoverRow : nil)
        if let fill {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Theme.rowCornerRadius, yRadius: Theme.rowCornerRadius).fill()
        }
        if style == .tab, isPartner, !isSelected {
            Theme.partnerRowBorder.setStroke()
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                       xRadius: Theme.rowCornerRadius - 0.75, yRadius: Theme.rowCornerRadius - 0.75)
            outline.lineWidth = 1.5
            outline.stroke()
        }
    }

    /// Clicks anywhere except the close button belong to the row itself.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === closeButton ? closeButton : self
    }

    /// One click switches tabs even when the window isn't active, like a browser.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { onSelect?() }
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { onClose?() }   // middle-click closes, like a browser
    }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// Re-checks hover after rows move (enter/exit events don't fire when a view moves under the mouse).
    func updateHoverFromMouse() {
        guard let window, !isHiddenOrHasHiddenAncestor else { isHovered = false; return }
        isHovered = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func viewDidHide() { isHovered = false }
    override func viewDidUnhide() { updateHoverFromMouse() }

    override func accessibilityPerformPress() -> Bool { onSelect?(); return true }

    @objc private func closeClicked() { onClose?() }

    private func refresh() {
        let color: NSColor
        switch style {
        case .tab: color = isSelected ? Theme.selectedText : Theme.text
        case .openButton: color = isHovered ? Theme.text : Theme.dimText
        }
        label.textColor = color
        icon.contentTintColor = color
        closeButton.isHidden = style != .tab || !isHovered
        if style == .tab {
            setAccessibilityValue(isSelected)
            setAccessibilityHelp(isPartner && !isSelected ? "In the other half of the split view" : nil)
        }
        needsDisplay = true
    }
}

/// Scroll view that also scrolls a horizontal tab strip with an ordinary (vertical) mouse wheel.
private final class TabScrollView: NSScrollView {
    var convertsVerticalWheel = false

    override func scrollWheel(with event: NSEvent) {
        guard convertsVerticalWheel, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
              let document = documentView else {
            super.scrollWheel(with: event)
            return
        }
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        let maxX = max(0, document.frame.width - contentView.bounds.width)
        var origin = contentView.bounds.origin
        origin.x = min(max(0, origin.x - step), maxX)
        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }
}

/// A view whose y axis points down, so content can be laid out from the top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
