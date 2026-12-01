import AppKit

@MainActor
protocol TabStripDelegate: AnyObject {
    func tabStrip(_ strip: TabStripView, didSelectTabAt index: Int)
    func tabStrip(_ strip: TabStripView, didCloseTabAt index: Int)
    func tabStrip(_ strip: TabStripView, menuForTabAt index: Int) -> NSMenu?
    func tabStripDidRequestOpen(_ strip: TabStripView)
    /// A tab was dragged from `from` (its index before the move) to `to` (its index after it).
    func tabStrip(_ strip: TabStripView, moveTabFrom from: Int, to: Int)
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
            item.onPress = { [weak self, weak item] event in
                guard let self, let item else { return }
                self.pressed(item, event)
            }
            item.onDrag = { [weak self, weak item] event in
                guard let self, let item else { return }
                self.dragged(item, event)
            }
            item.onRelease = { [weak self, weak item] _ in
                guard let self, let item else { return }
                self.released(item)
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

    /// Where the tab rows go: the first row's frame and the step from one row to the next (down the sidebar,
    /// or across the top bar). Shared by the layout and by dragging a tab.
    private func slots() -> (first: NSRect, step: CGFloat) {
        let visible = bounds.size   // not contentSize: a scroller must never shrink the rows
        let rowHeight = Self.rowHeight
        switch orientation {
        case .vertical:
            let margin = Self.sideMargin
            return (NSRect(x: margin, y: Self.topMargin, width: max(0, visible.width - 2 * margin), height: rowHeight),
                    rowHeight + Self.rowGap)
        case .horizontal:
            let margin: CGFloat = 6, spacing: CGFloat = 4
            let count = CGFloat(items.count)
            let room = visible.width - 2 * margin - rowHeight - spacing   // leave space for the "+" button
            let fitWidth = count == 0 ? 0 : (room - (count - 1) * spacing) / count
            let tabWidth = min(220, max(120, fitWidth))
            return (NSRect(x: margin, y: max(0, (visible.height - rowHeight) / 2), width: tabWidth, height: rowHeight),
                    tabWidth + spacing)
        }
    }

    private func slot(_ index: Int) -> NSRect {
        let (first, step) = slots()
        return orientation == .vertical ? first.offsetBy(dx: 0, dy: CGFloat(index) * step)
                                        : first.offsetBy(dx: CGFloat(index) * step, dy: 0)
    }

    private func layoutItems() {
        scrollView.frame = bounds
        let visible = bounds.size
        for (index, item) in items.enumerated() where item !== drag?.item || drag?.started != true {
            item.frame = slot(index)
        }
        let after = slot(items.count)
        switch orientation {
        case .vertical:
            openItem.frame = after
            documentView.frame = NSRect(x: 0, y: 0, width: visible.width, height: max(visible.height, after.maxY + Self.topMargin))
        case .horizontal:
            let rowHeight = Self.rowHeight
            openItem.frame = NSRect(x: after.minX, y: after.minY, width: rowHeight, height: rowHeight)
            documentView.frame = NSRect(x: 0, y: 0, width: max(visible.width, after.minX + rowHeight + 6), height: visible.height)
        }
        (items + [openItem]).forEach { $0.updateHoverFromMouse() }
    }

    // MARK: Dragging a tab to reorder
    //
    // Pressing a tab selects it at once (as before). Moving the pointer a few points while it's down lifts the
    // tab: it follows the pointer along the list and the others slide aside to show where it will land.
    // Releasing drops it there and tells the delegate, which reorders its tabs and updates the list.

    private struct Drag {
        let item: TabItemView
        let from: Int
        let down: NSPoint       // where the press was, in the list's coordinates
        let grab: CGFloat       // pointer's distance from the tab's leading edge, along the list
        var to: Int
        var started = false
    }
    private var drag: Drag?
    private static let dragThreshold: CGFloat = 4

    /// The position a dragged tab whose leading edge is at `leading` would drop into: the slot its middle
    /// is over. Pure, for the checks.
    nonisolated static func dropIndex(leading: CGFloat, length: CGFloat, firstSlot: CGFloat, step: CGFloat, count: Int) -> Int {
        guard count > 0, step > 0 else { return 0 }
        let middle = leading + length / 2
        let index = Int(((middle - firstSlot + (step - length) / 2) / step).rounded(.down))
        return min(max(index, 0), count - 1)
    }

    private func along(_ point: NSPoint) -> CGFloat { orientation == .vertical ? point.y : point.x }
    private func along(_ rect: NSRect) -> CGFloat { orientation == .vertical ? rect.minY : rect.minX }

    private func pressed(_ item: TabItemView, _ event: NSEvent) {
        guard items.contains(where: { $0 === item }) else { return }
        let point = documentView.convert(event.locationInWindow, from: nil)
        drag = Drag(item: item, from: item.index, down: point, grab: along(point) - along(item.frame), to: item.index)
    }

    private func dragged(_ item: TabItemView, _ event: NSEvent) {
        guard var current = drag, current.item === item, items.count > 1 else { return }
        var point = documentView.convert(event.locationInWindow, from: nil)
        if !current.started {
            guard hypot(point.x - current.down.x, point.y - current.down.y) >= Self.dragThreshold else { return }
            current.started = true
            lift(item, true)
        }
        if documentView.autoscroll(with: event) {   // near the list's edge: scroll it
            point = documentView.convert(event.locationInWindow, from: nil)
        }
        let (first, step) = slots()
        let length = orientation == .vertical ? first.height : first.width
        let lowest = along(first), highest = along(first) + CGFloat(items.count - 1) * step
        let leading = min(max(along(point) - current.grab, lowest), highest)
        var frame = slot(current.from)
        if orientation == .vertical { frame.origin.y = leading } else { frame.origin.x = leading }
        item.frame = frame
        let to = Self.dropIndex(leading: leading, length: length, firstSlot: along(first), step: step, count: items.count)
        if to != current.to || !(drag?.started ?? false) {
            current.to = to
            drag = current
            makeRoom(for: current)
        }
        drag = current
    }

    /// Slides the other tabs into the slots they'd have with the dragged one dropped at `to`.
    private func makeRoom(for current: Drag) {
        var order = items.filter { $0 !== current.item }
        order.insert(current.item, at: current.to)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
            for (index, other) in order.enumerated() where other !== current.item {
                other.animator().frame = slot(index)
            }
        }
    }

    private func released(_ item: TabItemView) {
        guard let current = drag, current.item === item else { return }
        drag = nil
        guard current.started else { return }   // just a click
        lift(item, false)
        if current.to != current.from {
            delegate?.tabStrip(self, moveTabFrom: current.from, to: current.to)   // it updates the list
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
                item.animator().frame = slot(current.from)
            }
        }
    }

    /// A lifted tab floats over the others, slightly see-through, with a shadow.
    private func lift(_ item: TabItemView, _ lifted: Bool) {
        item.wantsLayer = true
        item.layer?.zPosition = lifted ? 10 : 0
        item.alphaValue = lifted ? 0.92 : 1
        item.shadow = lifted ? {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            return shadow
        }() : nil
    }

    /// Whether a tab is being dragged (for the checks).
    var isDraggingTab: Bool { drag?.started == true }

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
    /// Press, drag and release, for reordering tabs by dragging.
    var onPress: ((NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onRelease: ((NSEvent) -> Void)?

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

    override func mouseDown(with event: NSEvent) {
        onSelect?()
        onPress?(event)
    }
    override func mouseDragged(with event: NSEvent) { onDrag?(event) }
    override func mouseUp(with event: NSEvent) { onRelease?(event) }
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
