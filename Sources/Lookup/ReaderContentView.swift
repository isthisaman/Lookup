import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Root view of a reader window. Left to right: the tab sidebar, the table of contents panel, the
/// selected PDF (with tabs on top, the bar spans the window and the other two sit below it). The
/// window's title bar is transparent, so the sidebar and the panel run to the top edge, under the
/// window buttons.
@MainActor
final class ReaderContentView: NSView {
    let tabStrip = TabStripView()
    let contentsPanel = ContentsPanelView()

    /// The ⌘K search bar while it's open, on top of everything.
    var overlay: TabSearchView? {
        didSet {
            guard overlay !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let overlay {
                endPeek()
                addSubview(overlay)
            }
            relayout()
        }
    }

    /// The find bar (⌘F) while it's open, over the page's top-right corner and under the ⌘K bar.
    var findBar: NSView? {
        didSet {
            guard findBar !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let findBar {
                if let overlay { addSubview(findBar, positioned: .below, relativeTo: overlay) } else { addSubview(findBar) }
            }
            relayout()
        }
    }

    /// Marker mode's palette (HighlightViews.swift) while it's on: at the page's right edge (the half you're in),
    /// halfway down; over the pages, under the ⌘K bar.
    var markerPalette: NSView? {
        didSet {
            guard markerPalette !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let markerPalette {
                if let overlay { addSubview(markerPalette, positioned: .below, relativeTo: overlay) } else { addSubview(markerPalette) }
            }
            relayout()
        }
    }

    // MARK: Title banner (the PDF's name for a moment after switching tabs)

    private var titleBanner: TitleBannerView?
    /// Whether the banner is up (or fading in), for layout and the checks.
    private(set) var isTitleBannerShown = false
    var titleBannerText: String? { titleBanner?.text }
    var titleBannerFrame: NSRect? { titleBanner?.frame }
    var titleBannerLines: Int? { titleBanner?.drawnLines }
    /// How long the name stays before fading.
    static let titleShowTime: TimeInterval = 1.0

    /// Shows `title` at the top of the page (the half you're in) for a moment. With `stays`, it doesn't fade
    /// until `releaseTitle()` (while ⌃⇥ walks the tabs).
    func flashTitle(_ title: String, stays: Bool = false) {
        let banner = titleBanner ?? {
            let made = TitleBannerView()   // made on the first switch: nothing at launch
            addSubview(made, positioned: .below, relativeTo: contentsPanel)   // over the pages, under the panels
            titleBanner = made
            return made
        }()
        banner.text = title
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideTitle), object: nil)
        isTitleBannerShown = true
        relayout()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            banner.animator().alphaValue = 1
        }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        if !stays { releaseTitle() }
    }

    /// Lets a banner that `stays` fade after the usual moment.
    func releaseTitle() {
        guard isTitleBannerShown else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideTitle), object: nil)
        perform(#selector(hideTitle), with: nil, afterDelay: Self.titleShowTime)
    }

    @objc private func hideTitle() {
        guard let banner = titleBanner, isTitleBannerShown else { return }
        isTitleBannerShown = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.25
            banner.animator().alphaValue = 0
        }
    }

    /// The PDF shown next to the tab bar: the selected tab's view (in a split, the half you're in).
    private(set) var pdfView: NSView?
    /// In a split, the other half's view.
    private(set) var otherPageView: NSView?
    /// In a split, whether the half you're in is the first one (left, or top when stacked).
    private(set) var focusedFirst = true
    /// How a split is laid out (side by side or stacked, and where the divider is).
    private(set) var split = SplitLayout(stacked: Preferences.splitStacked, ratio: CGFloat(Preferences.splitRatio))

    /// Shows `focused` (and `other` beside it, for a split). Views moving between the halves stay put
    /// in the hierarchy, so nothing is re-added needlessly.
    func setPages(focused: NSView?, other: NSView?, focusedFirst: Bool) {
        let wanted = [focused, other].compactMap { $0 }
        for old in [pdfView, otherPageView].compactMap({ $0 }) where !wanted.contains(where: { $0 === old }) {
            old.removeFromSuperview()
        }
        for view in wanted where view.superview !== self {
            addSubview(view, positioned: .below, relativeTo: nil)
        }
        pdfView = focused
        otherPageView = other
        self.focusedFirst = focusedFirst
        relayout()
    }

    /// Called when the divider's swap button is clicked.
    var onSwapHalves: (() -> Void)?

    /// Side by side or stacked (a setting shared by all windows).
    func setSplitStacked(_ stacked: Bool) {
        guard split.stacked != stacked else { return }
        split.stacked = stacked
        relayout()
    }

    static let topBarHeight: CGFloat = 36
    private static let minSidebarWidth: CGFloat = 140
    private static let maxSidebarWidth: CGFloat = 480
    private static let minContentsWidth: CGFloat = 160
    private static let maxContentsWidth: CGFloat = 520
    /// The page always keeps at least this much width when the bars are resized.
    private static let minPageWidth: CGFloat = 200

    private let bar = ColorView(color: Theme.sidebar)
    private let divider = ColorView(color: Theme.divider)
    private let resizeHandle = ResizeHandle()
    private let contentsDivider = ColorView(color: Theme.divider)
    private let contentsResizeHandle = ResizeHandle()
    private let splitDivider = ColorView(color: Theme.divider)
    private let splitResizeHandle = ResizeHandle()
    private let focusLine = ColorView(color: Theme.splitFocusLine)
    private let swapButton = SwapButton()
    /// Whether the swap button is meant to be showing (it fades in and out).
    private var swapButtonShown = false
    private var draggingSplit = false
    private let edgeZone = HoverZone()
    private var position: Preferences.TabPosition = .side
    private var tabsHidden = false
    private var contentsShown = false
    private var sidebarWidth = CGFloat(Preferences.sidebarWidth)
    private var contentsWidth = CGFloat(Preferences.contentsWidth)

    /// How much of the tab bar and of the contents panel is showing: 1 = fully shown, 0 = hidden.
    private var tabsReveal: CGFloat = 1
    private var contentsReveal: CGFloat = 0
    private var slides: [RevealAnimation] = []
    private var displayLink: CADisplayLink?
    private static let reportsTiming = ProcessInfo.processInfo.environment["LOOKUP_TIMING"] != nil

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.content.cgColor
        bar.addSubview(tabStrip)

        // Split view's divider and focus line lie just over the pages (which go to the very bottom) and
        // under everything else, so a peeking sidebar covers them.
        addSubview(splitDivider)
        addSubview(splitResizeHandle)
        addSubview(focusLine)
        addSubview(swapButton)   // over the divider's strip, so it gets the clicks where it sits
        // The panel sits below the sidebar, so it slides out from under the sidebar's edge.
        addSubview(contentsPanel)
        addSubview(contentsDivider)
        addSubview(bar)
        addSubview(divider)
        addSubview(resizeHandle)
        addSubview(contentsResizeHandle)
        addSubview(edgeZone)   // clicks pass through it
        splitDivider.isHidden = true
        splitResizeHandle.isHidden = true
        focusLine.isHidden = true
        swapButton.isHidden = true
        swapButton.alphaValue = 0
        swapButton.onClick = { [weak self] in self?.onSwapHalves?() }
        // Shown while the pointer is over the divider or the button itself.
        splitResizeHandle.onHover = { [weak self] inside in self?.splitHoverChanged(inside) }
        swapButton.onHover = { [weak self] inside in self?.splitHoverChanged(inside) }
        focusLine.setAccessibilityElement(false)

        resizeHandle.onDrag = { [weak self] point in
            guard let self else { return }
            sidebarWidth = min(max(point.x, Self.minSidebarWidth), maxSidebarWidthForWindow)
            relayout()
        }
        resizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            Preferences.sidebarWidth = Double(sidebarWidth)
        }
        contentsResizeHandle.onDrag = { [weak self] point in
            guard let self else { return }
            // The divider on the panel's right edge follows the pointer, like the sidebar's.
            resizeContents(to: point.x - contentsLeftEdge(tabs: tabsReveal), saving: false)
        }
        contentsResizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            Preferences.contentsWidth = Double(contentsWidth)
        }
        splitResizeHandle.onDrag = { [weak self] point in
            guard let self else { return }
            if !draggingSplit {
                draggingSplit = true
                setSwapButton(shown: false)   // out of the way while the divider moves
            }
            let area = currentPageFrame()
            split.ratio = split.ratio(forDividerAt: split.stacked ? point.y : point.x, in: area)
            relayout()
        }
        splitResizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            if draggingSplit {
                draggingSplit = false
                Preferences.splitRatio = Double(split.ratio)
            }
            updateSwapButton()
        }
        // Resting the pointer on the left edge shows a hidden sidebar (see "Peeking").
        edgeZone.onEnter = { [weak self] in self?.edgeEntered() }
        edgeZone.onExit = { [weak self] in self?.edgeExited() }
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Puts the tab bar at `position`, or hides it. With `animated`, hiding and showing slide.
    func setTabs(position: Preferences.TabPosition, hidden: Bool, animated: Bool) {
        let positionChanged = position != self.position
        self.position = position
        tabsHidden = hidden
        if positionChanged || !hidden { dropPeek() }   // a real sidebar (or the top bar) takes over
        tabStrip.orientation = position == .side ? .vertical : .horizontal
        slide(.tabs, to: tabsTarget, animated: animated && !positionChanged)
    }

    /// Whether touching the window's left edge with the pointer shows the hidden sidebar.
    var revealsSidebarAtEdge = true {
        didSet {
            guard revealsSidebarAtEdge != oldValue else { return }
            if !revealsSidebarAtEdge { endPeek() }
            relayout()
        }
    }

    /// Opens or closes the table of contents panel. With `animated`, it slides.
    func setContents(shown: Bool, animated: Bool) {
        contentsShown = shown
        slide(.contents, to: shown ? 1 : 0, animated: animated)
    }

    /// Jumps any running slide to its end (e.g. when the window closes).
    func finishAnimations() {
        guard !slides.isEmpty else { return }
        for animation in slides { setReveal(animation.to, of: animation.bar) }
        while let animation = slides.first { endAnimation(of: animation.bar) }
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        relayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            dropPeek()
            finishAnimations()
        }
        relayout()
    }

    // MARK: Peeking: the hidden sidebar shown at the left edge
    //
    // With the sidebar hidden, resting the pointer on the window's left edge slides the sidebar in
    // over the page (the page doesn't move, so PDFKit doesn't re-render it). It slides away once the
    // pointer has been off it for a moment.

    /// The pointer is at the left edge or over the peeking sidebar.
    private var peeking = false
    /// The sidebar is laid out over the page rather than beside it: while peeking, and while it
    /// slides away afterwards.
    private var overlaying = false
    private var unpeekPending = false
    private var peekTracking: NSTrackingArea?
    private static let edgeWidth: CGFloat = 6
    private static let peekDelay: TimeInterval = 0.12     // passing over the edge on the way in doesn't count
    private static let unpeekDelay: TimeInterval = 0.25

    /// Where the tab bar wants to be: shown, or hidden unless it's peeking.
    private var tabsTarget: CGFloat { tabsHidden && !peeking ? 0 : 1 }

    private var canPeek: Bool {
        revealsSidebarAtEdge && position == .side && tabsHidden && overlay == nil && window?.isKeyWindow == true
    }

    private func edgeEntered() {
        guard canPeek, !peeking else { return }
        perform(#selector(startPeek), with: nil, afterDelay: Self.peekDelay)
    }

    private func edgeExited() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(startPeek), object: nil)
    }

    @objc private func startPeek() {
        guard canPeek, !peeking else { return }
        peeking = true
        overlaying = true
        if peekTracking == nil {
            // Follows the pointer anywhere in the window while peeking, to notice it leaving the sidebar.
            // The pointer is already inside (at the edge) when this is added, hence assumeInside: without
            // it, leaving the window straight away wouldn't be reported.
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                                             .inVisibleRect, .assumeInside],
                                      owner: self)
            addTrackingArea(area)
            peekTracking = area
        }
        slide(.tabs, to: tabsTarget, animated: true)
    }

    /// Slides a peeking sidebar away again (e.g. when the window stops being key).
    func endPeek() {
        edgeExited()
        cancelUnpeek()
        guard peeking else { return }
        peeking = false
        removePeekTracking()
        slide(.tabs, to: tabsTarget, animated: true)   // stays an overlay until it's gone (see relayout)
    }

    /// Forgets a peek on the spot: the sidebar is now shown for real, or the window is going away.
    func dropPeek() {
        edgeExited()
        cancelUnpeek()
        peeking = false
        overlaying = false
        removePeekTracking()
    }

    private func removePeekTracking() {
        if let peekTracking { removeTrackingArea(peekTracking) }
        peekTracking = nil
    }

    override func mouseMoved(with event: NSEvent) {
        guard peeking else { return super.mouseMoved(with: event) }
        let x = convert(event.locationInWindow, from: nil).x
        if x <= currentSidebarWidth + 1 { cancelUnpeek() } else { scheduleUnpeek() }
    }

    override func mouseExited(with event: NSEvent) {
        guard peeking, event.trackingArea === peekTracking else { return super.mouseExited(with: event) }
        scheduleUnpeek()   // the pointer left the window
    }

    private func scheduleUnpeek() {
        guard !unpeekPending else { return }
        unpeekPending = true
        perform(#selector(unpeekIfPointerLeft), with: nil, afterDelay: Self.unpeekDelay)
    }

    private func cancelUnpeek() {
        guard unpeekPending else { return }
        unpeekPending = false
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(unpeekIfPointerLeft), object: nil)
    }

    @objc private func unpeekIfPointerLeft() {
        unpeekPending = false
        guard peeking, let window else { return }
        let pointer = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(pointer), pointer.x <= currentSidebarWidth + 1 { return }   // it came back
        endPeek()
    }

    // MARK: Show/hide animation
    //
    // Driven by the screen's display link: each frame moves `tabsReveal` / `contentsReveal` and
    // re-runs the same layout code, so a bar and the page slide together.

    private func reveal(of bar: RevealAnimation.Bar) -> CGFloat {
        bar == .tabs ? tabsReveal : contentsReveal
    }

    private func setReveal(_ value: CGFloat, of bar: RevealAnimation.Bar) {
        if bar == .tabs { tabsReveal = value } else { contentsReveal = value }
    }

    private func slide(_ bar: RevealAnimation.Bar, to target: CGFloat, animated: Bool) {
        // A slide reversed halfway through takes half the time.
        let duration = Preferences.tabBarAnimationDuration * Double(abs(target - reveal(of: bar)))
        let shouldAnimate = animated && duration > 0
            && window?.occlusionState.contains(.visible) == true
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate {
            if slides.contains(where: { $0.bar == bar && $0.to == target }) { return }   // already on its way
            endAnimation(of: bar)
            slides.append(RevealAnimation(bar: bar, from: reveal(of: bar), to: target,
                                              start: CACurrentMediaTime(), duration: duration))
            if displayLink == nil {
                let link = displayLink(target: self, selector: #selector(stepReveal(_:)))
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        } else {
            endAnimation(of: bar)
            setReveal(target, of: bar)
            relayout()
        }
    }

    @objc private func stepReveal(_ link: CADisplayLink) {
        guard !slides.isEmpty else { return stopDisplayLink() }
        var finished: [RevealAnimation.Bar] = []
        for i in slides.indices {
            let animation = slides[i]
            let progress = min(1, max(0, (link.targetTimestamp - animation.start) / animation.duration))
            // Ease in and out (cubic): the bar starts and stops gently.
            let eased = progress < 0.5 ? 4 * progress * progress * progress : 1 - pow(-2 * progress + 2, 3) / 2
            let value = progress >= 1 ? animation.to : animation.from + (animation.to - animation.from) * CGFloat(eased)
            setReveal(value, of: animation.bar)
            slides[i].frames += 1
            if progress >= 1 { finished.append(animation.bar) }
        }
        let layoutStart = CACurrentMediaTime()
        relayout()   // on the last frame this already puts everything in its final place
        let layoutTime = CACurrentMediaTime() - layoutStart
        for i in slides.indices { slides[i].slowestLayout = max(slides[i].slowestLayout, layoutTime) }
        finished.forEach(endAnimation(of:))
    }

    /// Drops `bar`'s slide (if any), and stops the display link once no slide is left.
    private func endAnimation(of bar: RevealAnimation.Bar) {
        if let index = slides.firstIndex(where: { $0.bar == bar }) {
            let animation = slides.remove(at: index)
            if Self.reportsTiming, animation.frames > 0 {
                print(String(format: "Lookup: %@ slide %d frames in %.0f ms, slowest frame layout %.1f ms",
                             bar == .tabs ? "tab bar" : "contents panel", animation.frames,
                             (CACurrentMediaTime() - animation.start) * 1000, animation.slowestLayout * 1000))
                fflush(stdout)
            }
        }
        if slides.isEmpty { stopDisplayLink() }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    // MARK: Layout

    /// Narrowest the page area may get: room for one page, or for both halves of a side-by-side split.
    private var minPageAreaWidth: CGFloat {
        otherPageView != nil && !split.stacked ? 2 * SplitLayout.minWidth + SplitLayout.dividerThickness : Self.minPageWidth
    }

    /// Widest the sidebar may be in this window: leaves room for the page (and an open contents panel).
    private var maxSidebarWidthForWindow: CGFloat {
        let reserved = minPageAreaWidth + (contentsShown ? Self.minContentsWidth + 1 : 0)
        return max(Self.minSidebarWidth, min(Self.maxSidebarWidth, bounds.width - reserved))
    }

    /// Widest the contents panel may be next to the sidebar, leaving room for the page.
    private var maxContentsWidthForWindow: CGFloat {
        let sidebar = position == .side && !tabsHidden ? currentSidebarWidth + 1 : 0
        return max(Self.minContentsWidth, min(Self.maxContentsWidth, bounds.width - minPageAreaWidth - sidebar - 1))
    }

    private var currentSidebarWidth: CGFloat { min(sidebarWidth, maxSidebarWidthForWindow) }
    private var currentContentsWidth: CGFloat { min(contentsWidth, maxContentsWidthForWindow) }

    /// Makes the contents panel `width` wide (within its limits), as dragging its edge does; `saving` also
    /// remembers it (the checks call this).
    func resizeContents(to width: CGFloat, saving: Bool = true) {
        contentsWidth = min(max(width, Self.minContentsWidth), maxContentsWidthForWindow)
        if saving { Preferences.contentsWidth = Double(contentsWidth) }
        relayout()
    }

    /// Height of the transparent title bar over the top of this view (0 in full screen).
    private var titlebarHeight: CGFloat {
        guard let window else { return 0 }
        return max(0, bounds.height - window.contentLayoutRect.height)
    }

    /// Bottom edge of the top bar (title-bar area plus tabs) when it is `reveal` shown.
    private func topBarBottom(reveal: CGFloat) -> CGFloat {
        ((titlebarHeight + Self.topBarHeight) * reveal).rounded()
    }

    /// Where the contents panel's area starts: right of the sidebar and its divider when the sidebar
    /// is `tabs` shown, else the window's left edge. A peeking sidebar lies over it and takes no room.
    private func contentsLeftEdge(tabs: CGFloat) -> CGFloat {
        position == .side && tabs > 0 && !overlaying ? (currentSidebarWidth * tabs).rounded() + 1 : 0
    }

    func relayout() {
        let bounds = self.bounds
        let top = titlebarHeight
        let belowTitlebar = max(0, bounds.height - top)
        if overlaying, !peeking, tabsReveal == 0 { overlaying = false }   // a peek has finished sliding away

        let tabsShowing = tabsReveal > 0
        bar.isHidden = !tabsShowing
        divider.isHidden = !tabsShowing
        resizeHandle.isHidden = !(position == .side && tabsReveal == 1) || overlaying
        edgeZone.isHidden = !(revealsSidebarAtEdge && position == .side && tabsHidden && !overlaying)
        edgeZone.frame = NSRect(x: 0, y: top, width: Self.edgeWidth, height: belowTitlebar)
        if tabsShowing {
            switch position {
            case .side:
                // The sidebar slides in from the left edge.
                let width = currentSidebarWidth
                let visible = (width * tabsReveal).rounded()
                bar.frame = NSRect(x: visible - width, y: 0, width: width, height: bounds.height)
                tabStrip.frame = NSRect(x: 0, y: top, width: width, height: belowTitlebar)
                divider.frame = NSRect(x: visible, y: 0, width: 1, height: bounds.height)
                resizeHandle.frame = NSRect(x: visible - 3, y: top, width: 7, height: belowTitlebar)
            case .top:
                // The bar (title-bar area plus tabs) slides down from the top edge.
                let barHeight = top + Self.topBarHeight
                let bottom = topBarBottom(reveal: tabsReveal)
                bar.frame = NSRect(x: 0, y: bottom - barHeight, width: bounds.width, height: barHeight)
                tabStrip.frame = NSRect(x: 0, y: top, width: bounds.width, height: Self.topBarHeight)
                divider.frame = NSRect(x: 0, y: bottom, width: bounds.width, height: 1)
                divider.isHidden = bottom < top          // no line across the title-bar area
            }
        }

        // The contents panel slides out from under the sidebar's edge (from the window's left edge
        // when the sidebar is hidden): full height beside a sidebar, below the bar when tabs are on top.
        let contentsShowing = contentsReveal > 0
        contentsPanel.isHidden = !contentsShowing
        contentsDivider.isHidden = !contentsShowing
        contentsResizeHandle.isHidden = contentsReveal != 1
        if contentsShowing {
            let width = currentContentsWidth
            let edge = contentsLeftEdge(tabs: tabsReveal) + (width * contentsReveal).rounded()   // its right edge
            let panelTop = position == .top && tabsShowing ? topBarBottom(reveal: tabsReveal) + 1 : 0
            let height = max(0, bounds.height - panelTop)
            contentsPanel.frame = NSRect(x: edge - width, y: panelTop, width: width, height: height)
            contentsPanel.topInset = max(0, top - panelTop)
            contentsDivider.frame = NSRect(x: edge, y: panelTop, width: 1, height: height)
            let handleTop = max(panelTop, top)
            contentsResizeHandle.frame = NSRect(x: edge - 3, y: handleTop, width: 7, height: max(0, bounds.height - handleTop))
            // A peeking sidebar lies over the panel. Where it covers the panel's resize strip (a panel narrower than
            // the sidebar), the strip, which sits above the sidebar, mustn't take the clicks meant for its tabs.
            if overlaying, tabsShowing, contentsResizeHandle.frame.intersects(bar.frame) { contentsResizeHandle.isHidden = true }
        }

        let pageFrame = currentPageFrame()
        // In a split the page area holds two halves; the one you're in is `pdfView`.
        var focusedFrame = pageFrame
        let isSplit = otherPageView != nil
        splitDivider.isHidden = !isSplit
        splitResizeHandle.isHidden = !isSplit
        focusLine.isHidden = !isSplit
        if let otherPageView {
            let halves = split.frames(in: pageFrame)
            focusedFrame = focusedFirst ? halves.first : halves.second
            pdfView?.frame = focusedFrame
            otherPageView.frame = focusedFirst ? halves.second : halves.first
            splitDivider.frame = halves.divider
            splitResizeHandle.cursor = split.stacked ? .resizeUpDown : .resizeLeftRight
            splitResizeHandle.frame = split.stacked ? halves.divider.insetBy(dx: 0, dy: -3) : halves.divider.insetBy(dx: -3, dy: 0)
            focusLine.frame = NSRect(x: focusedFrame.minX, y: focusedFrame.minY, width: focusedFrame.width,
                                     height: Theme.splitFocusLineThickness)
            // The swap button sits on the middle of the divider.
            let size = Theme.swapButtonSize
            swapButton.frame = NSRect(x: (halves.divider.midX - size / 2).rounded(), y: (halves.divider.midY - size / 2).rounded(),
                                      width: size, height: size)
            swapButton.stacked = split.stacked
        } else {
            pdfView?.frame = pageFrame
            if swapButtonShown { setSwapButton(shown: false, animated: false) }
        }
        if let findBar {
            // In the top-right corner of the page (the half you're in). A page that reaches the right side
            // is placed against the window's right edge (where it ends once a slide is over), so the bar
            // doesn't drift while a bar slides. Clear of a legacy scroll bar.
            let scroller = NSScroller.preferredScrollerStyle == .legacy
                ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let reachesRight = focusedFrame.maxX >= pageFrame.maxX - 0.5
            let right = (reachesRight ? bounds.width : focusedFrame.maxX) - scroller - FindLook.margin
            let width = max(0, min(FindLook.width, right - focusedFrame.minX - FindLook.margin))
            findBar.frame = NSRect(x: right - width, y: focusedFrame.minY + FindLook.margin, width: width, height: FindLook.height)
        }
        if let palette = markerPalette as? MarkerPaletteView {
            // Against the window's right edge when the page reaches it (so it doesn't drift while a bar slides, as
            // the find bar), clear of a legacy scroll bar; centred on the page's height.
            let scroller = NSScroller.preferredScrollerStyle == .legacy
                ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let reachesRight = focusedFrame.maxX >= pageFrame.maxX - 0.5
            let right = (reachesRight ? bounds.width : focusedFrame.maxX) - scroller - FindLook.margin
            // Its full height always (its buttons can't be cut off), kept inside the window below the title bar.
            let height = palette.fittingHeight
            let y = min(max(titlebarHeight + FindLook.margin, (focusedFrame.midY - height / 2).rounded()),
                        max(titlebarHeight + FindLook.margin, bounds.height - height - FindLook.margin))
            palette.frame = NSRect(x: right - MarkerPaletteView.width, y: y, width: MarkerPaletteView.width, height: height)
        }
        if let titleBanner, isTitleBannerShown || titleBanner.alphaValue > 0 {
            // Top centre of the page (the half you're in), as wide as the name needs up to the page's width (a
            // longer name wraps onto more lines); just below the find bar if they'd overlap.
            let size = titleBanner.size(fitting: max(0, focusedFrame.width - 2 * FindLook.margin))
            var frame = NSRect(x: (focusedFrame.midX - size.width / 2).rounded(), y: focusedFrame.minY + FindLook.margin,
                               width: size.width, height: size.height)
            if let findBar, findBar.frame.insetBy(dx: -6, dy: 0).intersects(frame) {
                frame.origin.y = findBar.frame.maxY + 8
            }
            titleBanner.frame = frame
        }
        if let overlay {
            overlay.frame = bounds
            overlay.topInset = top
        }
    }

    /// Where the page sits when the tab bar is `tabs` shown and the contents panel `contents` shown.
    private func pageFrame(tabs: CGFloat, contents: CGFloat) -> NSRect {
        let top = titlebarHeight
        var minX = contentsLeftEdge(tabs: tabs), minY = top
        if position == .top, tabs > 0 { minY = max(top, topBarBottom(reveal: tabs) + 1) }
        if contents > 0 { minX += (currentContentsWidth * contents).rounded() + 1 }
        return NSRect(x: minX, y: minY, width: max(0, bounds.width - minX), height: max(0, bounds.height - minY))
    }

    /// While a bar slides, the page takes its final size once and then only moves with the edge of the
    /// bar to its left, so PDFKit doesn't re-render it every frame. What it uncovers is black, like
    /// the page background.
    private func currentPageFrame() -> NSRect {
        var frame = pageFrame(tabs: tabsReveal, contents: contentsReveal)
        guard !slides.isEmpty else { return frame }
        func target(_ bar: RevealAnimation.Bar) -> CGFloat {
            slides.first { $0.bar == bar }?.to ?? reveal(of: bar)
        }
        frame.size = pageFrame(tabs: target(.tabs), contents: target(.contents)).size
        return frame
    }

    /// The pointer to show instead of the page's own where something lies over the page: a resize strip
    /// (sidebar, contents panel, split divider) or the divider's swap button. Nil elsewhere. The strips reach a
    /// few points into the page, which would otherwise show its own pointer there.
    func resizeCursor(atWindowPoint windowPoint: NSPoint) -> NSCursor? {
        let point = superview?.convert(windowPoint, from: nil) ?? windowPoint
        let hit = hitTest(point)
        if let strip = hit as? ResizeHandle { return strip.cursor }
        if let hit, hit === swapButton || hit.isDescendant(of: swapButton) { return .arrow }
        return nil
    }

    // MARK: Swap button (split view)
    //
    // A round button on the middle of the divider, shown while the pointer is over the divider or the button.

    /// Whether the swap button is up (for the checks).
    var isSwapButtonShown: Bool { swapButtonShown }

    private func splitHoverChanged(_ inside: Bool) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(recheckSwapButton), object: nil)
        if inside {
            updateSwapButton()
        } else {
            // Leaving the strip onto the button (or back) crosses a gap of a few points: look again shortly.
            perform(#selector(recheckSwapButton), with: nil, afterDelay: 0.25)
        }
    }

    @objc private func recheckSwapButton() { updateSwapButton() }

    /// Shows the swap button if the pointer (`pointer` in this view's coordinates, else the real one) is over
    /// the divider or the button, and the window is split and nothing is being dragged or searched.
    func updateSwapButton(pointer: NSPoint? = nil) {
        guard let pointer = pointer ?? window.map({ convert($0.mouseLocationOutsideOfEventStream, from: nil) }) else { return }
        let over = splitResizeHandle.frame.insetBy(dx: -1, dy: -1).contains(pointer)
            || swapButton.frame.insetBy(dx: -2, dy: -2).contains(pointer)
        setSwapButton(shown: otherPageView != nil && !draggingSplit && overlay == nil && over)
    }

    private func setSwapButton(shown: Bool, animated: Bool = true) {
        guard shown != swapButtonShown else { return }
        swapButtonShown = shown
        let animate = animated && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shown { swapButton.isHidden = false }
        let button = swapButton
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.12 : 0
            button.animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.swapButtonShown else { return }
                self.swapButton.isHidden = true   // gone for clicks too
            }
        }
    }

    // Dropping PDFs anywhere outside the page (e.g. on the tab bar) opens them as tabs.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { PDFDrop.open(sender, droppedOn: self) }
}

/// One run of the tab bar or the contents panel sliding in or out.
private struct RevealAnimation {
    enum Bar { case tabs, contents }
    let bar: Bar
    let from: CGFloat
    let to: CGFloat
    let start: CFTimeInterval
    let duration: CFTimeInterval
    var frames = 0
    var slowestLayout: CFTimeInterval = 0
}

/// Thin invisible strip on the edge of the sidebar, the contents panel or between split halves; drag it
/// to resize. Reports the pointer in the superview's coordinates.
@MainActor
private final class ResizeHandle: NSView {
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    /// Called with true / false as the pointer enters / leaves the strip.
    var onHover: ((Bool) -> Void)?
    var cursor: NSCursor = .resizeLeftRight

    override init(frame: NSRect) {
        super.init(frame: frame)
        // The pointer is set again on every move, not only on entering: the page under the strip's other half
        // sets its own pointer as the mouse moves (see `ReaderView.mouseMoved`).
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .mouseEnteredAndExited,
                                                              .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func mouseMoved(with event: NSEvent) { cursor.set() }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseDown(with event: NSEvent) { cursor.set() }
    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        onDrag?(superview.convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) { onDragEnd?() }
}

/// The round ⇄ (or ⇅ when stacked) button on the split divider: swaps the two halves.
@MainActor
private final class SwapButton: NSButton {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var stacked = false {
        didSet { if stacked != oldValue { updateImage() } }
    }
    private var hovered = false {
        didSet { if hovered != oldValue { updateLook() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        imagePosition = .imageOnly
        refusesFirstResponder = true   // keys stay with the page
        wantsLayer = true
        layer?.cornerRadius = Theme.swapButtonSize / 2
        layer?.borderWidth = 1
        layer?.borderColor = Theme.panelBorder.cgColor
        toolTip = "Swap Halves"
        setAccessibilityLabel("Swap Halves")
        target = self
        action = #selector(clicked)
        updateImage()
        updateLook()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func updateImage() {
        image = NSImage(systemSymbolName: stacked ? "arrow.up.arrow.down" : "arrow.left.arrow.right",
                        accessibilityDescription: "Swap Halves")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
    }

    private func updateLook() {
        layer?.backgroundColor = (hovered ? Theme.selectedRow : Theme.searchPanel).cgColor
        contentTintColor = hovered ? Theme.selectedText : Theme.text
    }

    @objc private func clicked() { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseEntered(with event: NSEvent) { hovered = true; onHover?(true) }
    override func mouseExited(with event: NSEvent) { hovered = false; onHover?(false) }
}

/// Invisible strip that reports the pointer entering and leaving it. Clicks pass through to what's below.
@MainActor
private final class HoverZone: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

/// PDFView that also accepts PDFs dragged onto the page, and reports jumps (a click on a link inside the
/// PDF, a table of contents entry) so ⌘[ can go back.
final class ReaderView: PDFView {
    /// PDFKit's own page analysis (a private switch, `documentAnalysisEnabled`, on by default) scans the pages in
    /// view with Vision on PDFKit's queues, looking for form fields to fill in and text in scanned pages. Lookup
    /// uses neither, and it cost dearly: with a scanned book the window froze for minutes (the main thread waited
    /// on a page the scan held), and on pages where it found "fields" it called back into this view off the main
    /// thread, which stopped the app. Off before a PDF is set, so no page is ever scanned.
    private func turnOffPageAnalysis() {
        guard responds(to: NSSelectorFromString("setDocumentAnalysisEnabled:")) else { return }
        setValue(false, forKey: "documentAnalysisEnabled")
    }

    /// Called with where the reader was when a jump moved the page.
    var onJump: ((ReadingPosition) -> Void)?
    /// Set only on the other half of a split: called when it takes keyboard focus (a click into it, or the
    /// window's scroll watcher when a scroll starts over it), which makes it the current half.
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }

    /// A destination on another document's page (contents entries and ⌘;'s chapters come from a scanned book's
    /// original, while the view shows its text copy) goes to the same page and point here: PDFKit itself goes nowhere
    /// with another document's page. (PDFKit's own link following comes through here too.)
    override func go(to destination: PDFDestination) {
        if let page = destination.page, let shown = document, let other = page.document, other !== shown {
            super.go(to: OCRCopy.moved(destination, from: other, to: shown))
        } else {
            super.go(to: destination)
        }
    }

    /// Items the window puts at the top of the page's right-click menu (Open in Split View, Open in New Window).
    var pageMenuItems: (() -> [NSMenuItem])?

    /// PDFKit's own right-click menu (zoom, page layout…), with the highlight items for what was clicked and the
    /// window's items on top. A copy, so they're never added twice should PDFKit hand out the same menu again.
    override func menu(for event: NSEvent) -> NSMenu? {
        let pdfKitMenu = super.menu(for: event)
        let groups = [pageMenuItems?() ?? [], highlightMenuItems(for: event)].filter { !$0.isEmpty }
        guard !groups.isEmpty else { return pdfKitMenu }
        let menu = (pdfKitMenu?.copy() as? NSMenu) ?? NSMenu()
        var index = 0
        for group in groups {
            for item in group { menu.insertItem(item, at: index); index += 1 }
            if menu.numberOfItems > index { menu.insertItem(.separator(), at: index); index += 1 }
        }
        return menu
    }

    // MARK: Highlights and notes (HighlightActions.swift)

    /// The window's marker mode (set by the window on the pages it shows).
    weak var marker: MarkerMode?
    /// The note box, while one is open, and what it edits.
    var noteEditor: NoteEditorView?
    var editorSession: NoteSession?
    var noteSaveTimer: Timer?
    /// A note shown while the pointer rests on a note icon or a pencil.
    var noteBubble: NoteBubbleView?
    var hoveredNote: NoteTarget?
    var noteHoverTimer: Timer?
    /// A free note's icon or a highlight's pencil being dragged.
    var noteDrag: NoteDrag?
    /// Where the last press was (window coordinates), and where the last right-click was (view coordinates).
    var pressPoint: NSPoint?
    /// Note mode: where a plain click will put a free note, once it's clear the click isn't the first of a
    /// double-click (which selects a word).
    var pendingNotePoint: NSPoint?
    var menuPoint: NSPoint?
    /// The highlight colours these pages were last drawn in.
    var drawnPalette = HighlightColors.current

    /// Leaving the window (tab closed, unloaded, moved or switched away from): a note box saves and closes first, a
    /// page number being typed is dropped (no end-of-typing notice comes once the view is gone), and the pointer
    /// counts as off the page box (no exit comes either).
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            endNotesBeforeLeaving()
            finishPageEntry(refocus: false)
            pageBoxHovered = false
        }
        super.viewWillMove(toWindow: newWindow)
    }

    // PDFKit sets its own pointer (arrow, text I-beam, hand) on every mouse move over the page. Where a resize
    // strip lies over the page's edge, show the strip's pointer instead, so the whole strip shows it; over the
    // page box, leave the pointer to the box.
    override func mouseMoved(with event: NSEvent) {
        if let cursor = resizeCursor(for: event) { cursor.set(); linkHover(at: nil); noteHover(atView: nil); return }
        if noteHover(atView: convert(event.locationInWindow, from: nil)) {
            NSCursor.pointingHand.set()   // a click opens the note (a note icon can be dragged)
            linkHover(at: nil)
            return
        }
        if isOverLinkPreview(convert(event.locationInWindow, from: nil)) {
            NSCursor.pointingHand.set()   // a click goes there
            linkHover(at: event.locationInWindow)
            return
        }
        if isOverPageBox(event) { linkHover(at: nil); return }
        linkHover(at: event.locationInWindow)
        // Covered here (a peeking sidebar, the ⌘K backdrop): PDFKit would set its text or link pointer anyway.
        guard isPointerOnPage(event.locationInWindow) else { NSCursor.arrow.set(); return }
        super.mouseMoved(with: event)
    }

    // MARK: Link preview (LinkPreview.swift)

    /// The panel, made the first time the pointer rests on a link (and the address box, for web links).
    var linkPreview: LinkPreviewView?
    var linkAddress: LinkAddressView?
    /// The link the pointer is on (waiting out the delay, or previewed).
    var hoveredLink: LinkHover?
    /// Checks the pointer while it's on a link.
    var hoverTimer: Timer?
    /// Where the pointer is, in window coordinates (nil: the real pointer). Checks put in their own.
    var pointerLocation: (() -> NSPoint)?
    /// Previews show only in the key window of the active app (checks' quiet windows never are).
    var linkPreviewNeedsKeyWindow = true

    override func keyDown(with event: NSEvent) {
        endLinkPreview()
        endNoteHover()
        if highlightKeyDown(event) { return }
        super.keyDown(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if let cursor = resizeCursor(for: event) { cursor.set(); return }
        if isOverLinkPreview(convert(event.locationInWindow, from: nil)) { NSCursor.pointingHand.set(); return }
        if isOverPageBox(event) { return }
        if noteSpot(atView: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set(); return }
        guard isPointerOnPage(event.locationInWindow) else { NSCursor.arrow.set(); return }   // covered (see mouseMoved)
        super.cursorUpdate(with: event)
    }

    private func isOverPageBox(_ event: NSEvent) -> Bool {
        pageBox.isShown && pageBox.frame.contains(convert(event.locationInWindow, from: nil))
    }

    // MARK: Page box ("10 / 120" at the bottom right; see PageBox.swift)

    let pageBox = PageBoxView()
    /// While a scanned book's text is being read: the progress box at the bottom left (OCRInterface.swift).
    var readingBox: OCRProgressView?
    private var pageBoxHovered = false
    private var watchedClip: NSClipView?
    private var lastScrollOrigin: NSPoint?
    /// The page area's size and the zoom at the last notice. When either changes (the view was resized for a
    /// split, the window, a sidebar; or zoomed), PDFKit re-fits the page over several steps, and that isn't
    /// the reader scrolling: movement until `refitUntil` doesn't show the box.
    private var lastClipSize: NSSize?
    private var lastScale: CGFloat?
    private var refitUntil: CFTimeInterval = 0
    /// How long the box stays after the page stops moving, and after the pointer leaves it.
    private static let pageBoxLinger: TimeInterval = 1.2
    private static let pageBoxHoverLinger: TimeInterval = 0.6

    /// After the PDF changes (or goes): forget what the page box and link preview kept about the old one. A notice,
    /// not an override of `document`: PDFKit reads `document` on its own queues, and a main-actor override stops
    /// the app there (Swift checks where it's called from). A note box has already saved and closed by then: a
    /// view's PDF changes only when its tab is unloaded, after the view has left the window (`viewWillMove`).
    @objc private func documentChanged(_ notification: Notification) {
        endLinkPreview()
        lastScrollOrigin = nil
        lastClipSize = nil
        lastScale = nil
        watchScrolling()
        refreshPageBox()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        endLinkPreview()
        watchScrolling()
        refreshPageBox()
    }

    /// PDFKit adds its own views; keep the box, and the link preview over it, on top of them.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard subview !== pageBox, subview !== linkPreview, subview !== linkAddress, subview !== noteBubble,
              subview !== noteEditor, subview !== readingBox else { return }
        if pageBox.superview === self { addSubview(pageBox) }
        if let readingBox, readingBox.superview === self { addSubview(readingBox) }
        if let linkPreview { addSubview(linkPreview) }
        if let linkAddress { addSubview(linkAddress) }
        if let noteBubble, noteBubble.superview === self { addSubview(noteBubble) }
        if let noteEditor { addSubview(noteEditor) }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        placePageBox()
        placeReadingBox()
    }

    private func setUpPageBox() {
        pageBox.onCommit = { [weak self] text in self?.goToTypedPage(text) }
        pageBox.onCancel = { [weak self] in self?.finishPageEntry() }
        pageBox.onLeft = { [weak self] in self?.finishPageEntry(refocus: false) }
        pageBox.onHover = { [weak self] inside in self?.pageBoxHoverChanged(inside) }
        pageBox.onBeginEditing = { [weak self] in
            self?.showPageBox(linger: nil)
            self?.placePageBox()
        }
        addSubview(pageBox)
    }

    /// Bottom right, clear of a legacy scroll bar, like the find bar at the top right.
    private func placePageBox() {
        let scroller = NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let width = min(pageBox.fittingWidth, max(0, bounds.width - 2 * FindLook.margin))
        let height = FindLook.height
        let x = bounds.maxX - scroller - FindLook.margin - width
        let y = isFlipped ? bounds.maxY - FindLook.margin - height : bounds.minY + FindLook.margin
        pageBox.frame = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    private func watchScrolling() {
        guard let clip = documentView?.enclosingScrollView?.contentView, clip !== watchedClip else { return }
        if let watchedClip {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: watchedClip)
        }
        watchedClip = clip
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(pageScrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: clip)
    }

    /// The page moved: show the box with the page now on screen. Only scrolling and jumps count: not the
    /// first layout of a newly shown page, not PDFKit re-fitting the page after a resize or zoom, and not the
    /// sub-point nudges PDFKit makes when a view goes back on screen.
    @objc private func pageScrolled(_ notification: Notification) {
        guard let clip = watchedClip else { return }
        let origin = clip.bounds.origin, size = clip.frame.size, scale = scaleFactor
        let now = CACurrentMediaTime()
        if let lastClipSize, let lastScale, lastClipSize != size || lastScale != scale { refitUntil = now + 0.3 }
        let last = lastScrollOrigin
        lastScrollOrigin = origin
        lastClipSize = size
        lastScale = scale
        guard let last, abs(origin.x - last.x) >= 1 || abs(origin.y - last.y) >= 1 else { return }
        reportLinkJumpIfMoved()   // PDFKit following a clicked link, after the click
        endLinkPreview()   // the link moved out from under the pointer
        endNoteHover()
        placeNoteEditor()  // a note box moves with what it belongs to
        refreshPageBox()   // keep the number right either way
        if now >= refitUntil { showPageBox(linger: Self.pageBoxLinger) }
    }

    /// The page last seen by `pageChanged`.
    private var lastNoticedPage: PDFPage?

    /// In the layouts that show one page or spread at a time, turning the page can leave the scroll position where it
    /// was, so the clip view says nothing (`pageScrolled`): the page changing counts as movement too. Not a view's
    /// first page, nor while PDFKit is re-fitting the page.
    @objc private func pageChanged(_ notification: Notification) {
        let page = currentPage
        defer { lastNoticedPage = page }
        guard displayMode == .singlePage || displayMode == .twoUp, lastScrollOrigin != nil,
              let last = lastNoticedPage, last !== page else { return }
        reportLinkJumpIfMoved()
        endLinkPreview()
        endNoteHover()
        placeNoteEditor()
        refreshPageBox()
        if CACurrentMediaTime() >= refitUntil { showPageBox(linger: Self.pageBoxLinger) }
    }

    /// Puts the page now on screen in the box.
    func refreshPageBox() {
        guard let document, let page = currentPage else { return }
        let index = document.index(for: page)
        guard index != NSNotFound else { return }
        let text = PageNumbers.text(label: document.pageLabel(at: index), index: index, count: document.pageCount)
        pageBox.show(number: text.number, detail: text.detail)
        placePageBox()
    }

    /// Shows the box; with `linger`, it fades that long after (unless the pointer is on it or a page is
    /// being typed).
    private func showPageBox(linger: TimeInterval?) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hidePageBoxIfIdle), object: nil)
        setPageBox(shown: true)
        if let linger { perform(#selector(hidePageBoxIfIdle), with: nil, afterDelay: linger) }
    }

    @objc private func hidePageBoxIfIdle() {
        guard !pageBoxHovered, !pageBox.isEditing else { return }
        setPageBox(shown: false)
    }

    private func setPageBox(shown: Bool) {
        guard pageBox.isShown != shown else { return }
        pageBox.isShown = shown
        let animate = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let box = pageBox
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.15 : 0
            box.animator().alphaValue = shown ? 1 : 0
        }
    }

    private func pageBoxHoverChanged(_ inside: Bool) {
        pageBoxHovered = inside
        if inside {
            refreshPageBox()
            showPageBox(linger: nil)
        } else if !pageBox.isEditing {
            showPageBox(linger: Self.pageBoxHoverLinger)
        }
    }

    /// ⌥⌘G: shows the box with the page number selected, ready to type the page to go to.
    func beginPageEntry() {
        refreshPageBox()
        showPageBox(linger: nil)
        pageBox.beginEditing()
        placePageBox()   // a little wider while typing
    }

    /// Return in the box: goes to the page typed (a printed page number first, else the file's own page).
    /// A jump ⌘[ can undo. A page that doesn't exist beeps and leaves the number to fix.
    func goToTypedPage(_ text: String) {
        guard let document, document.pageCount > 0 else { return }
        let labels = (0..<document.pageCount).map { document.pageLabel(at: $0) ?? "\($0 + 1)" }
        let current = currentPage.map { document.index(for: $0) } ?? 0
        guard let index = PageNumbers.page(for: text, labels: labels, current: current),
              let page = document.page(at: index) else {
            NSSound.beep()
            return
        }
        finishPageEntry()
        recordingJump { go(to: page) }
        refreshPageBox()
        showPageBox(linger: Self.pageBoxLinger)
    }

    /// Stops typing (Esc, or after going): keys go back to the page. Without `refocus`, something else took the
    /// keys (a click elsewhere, the ⌘K bar, the find bar): taking them back mid-way would undo that (in a split, it
    /// even moved the reader into this half).
    func finishPageEntry(refocus: Bool = true) {
        guard pageBox.isEditing else { return }
        pageBox.endEditing()
        if refocus { window?.makeFirstResponder(self) }
        refreshPageBox()
        if !pageBoxHovered { showPageBox(linger: Self.pageBoxHoverLinger) }
    }

    private func resizeCursor(for event: NSEvent) -> NSCursor? {
        (window?.contentView as? ReaderContentView)?.resizeCursor(atWindowPoint: event.locationInWindow)
    }

    // MARK: Copying (CopyText.swift)

    /// Where copied text goes (checks use their own pasteboard, so the owner's clipboard is left alone).
    var copyPasteboard = NSPasteboard.general

    /// ⌘C (and the page's right-click Copy): the selection as clean paragraphs, unless that's turned off.
    override func copy(_ sender: Any?) {
        guard let selection = currentSelection else { super.copy(sender); return }
        if Preferences.copiesCleanText, let text = CleanText.text(of: selection), !text.isEmpty {
            copyPasteboard.clearContents()
            copyPasteboard.setString(text, forType: .string)
            return
        }
        // PDFKit's own Copy crashes on a selection with a line that has no place on its page: such a selection is
        // copied as laid out instead, without those lines.
        guard selection.selectionsByLine().contains(where: CleanText.isUnplaced) else { super.copy(sender); return }
        copyAsLaidOut(sender)
    }

    /// Edit ▸ Copy As Laid Out (⌥⌘C): the selection as PDFKit gives it, line breaks and all.
    @objc func copyAsLaidOut(_ sender: Any?) {
        guard let selection = currentSelection, let text = CleanText.laidOutText(of: selection), !text.isEmpty else {
            NSSound.beep()
            return
        }
        copyPasteboard.clearContents()
        copyPasteboard.setString(text, forType: .string)
    }

    // MARK: Page colours (PageColors.swift)

    /// The page colours this view's pages were last drawn in (the theme, and whether figures are left alone).
    private(set) var drawnColors = PageColors.current

    /// New page colours (another theme, an edited one, figures on or off): draw the pages on screen again (pages
    /// drawn later follow by themselves).
    @objc private func settingsChanged(_ notification: Notification) {
        let newColors = PageColors.current != drawnColors
        // New highlight colours only matter to pages that have highlights.
        let newPalette = HighlightColors.current != drawnPalette && document.map(HighlightMarks.hasMarks) == true
        drawnPalette = HighlightColors.current
        guard newColors || newPalette else { return }
        drawnColors = PageColors.current
        endLinkPreview()   // drawn in the old colours
        needsDisplay = true
    }

    // MARK: Fit page (⌘0)

    /// Whether the zoom keeps the whole page in view. Set by ⌘0; while it's on, a change of the view's size
    /// (the window, a sidebar, a split) fits the page again. Any other zoom (a pinch, PDFKit's own menu) ends it.
    private(set) var fitsPage = false
    /// The zoom the page was last fitted at, to tell it apart from other zooms.
    private var fitScale: CGFloat?
    private var settingFitScale = false

    /// The page in the middle of the view.
    private var middlePage: PDFPage? { page(for: NSPoint(x: bounds.midX, y: bounds.midY), nearest: true) }

    /// ⌘0: zooms so the whole page in the middle of the view fits, and centres it.
    func fitPage() {
        guard let page = middlePage, applyFitPageScale(for: page) else { return }
        layoutDocumentView()
        center(page)
    }

    /// Sets the zoom at which `page` (with the gaps around it) fills the view's height or width, whichever comes
    /// first, and keeps fitting from now on. False if the view has no room yet.
    @discardableResult
    func applyFitPageScale(for page: PDFPage) -> Bool {
        guard let scrollView = documentView?.enclosingScrollView else { return false }
        // The visible area, less a vertical scroll bar when scroll bars are always shown.
        let area = NSScrollView.contentSize(
            forFrameSize: scrollView.frame.size, horizontalScrollerClass: nil,
            verticalScrollerClass: scrollView.hasVerticalScroller ? NSScroller.self : nil,
            borderType: scrollView.borderType, controlSize: .regular, scrollerStyle: scrollView.scrollerStyle)
        var size = page.bounds(for: displayBox).size
        if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }
        // The gaps between pages grow with the zoom, like the page. With two pages, a row is two pages, each
        // with its gaps; one page (or spread) at a time, the document is exactly what's shown.
        let gaps = displaysPageBreaks ? pageBreakMargins : NSEdgeInsetsZero
        var width = size.width + gaps.left + gaps.right, height = size.height + gaps.top + gaps.bottom
        if pageLayout == .twoPagesContinuous { width *= 2 }
        if !pageLayout.isContinuous, let document = documentView?.frame.size, document.width > 0, document.height > 0 {
            (width, height) = (document.width, document.height)
        }
        guard area.width >= 1, area.height >= 1, width > 0, height > 0 else { return false }
        settingFitScale = true
        autoScales = false
        scaleFactor = min(area.width / width, area.height / height)
        settingFitScale = false
        fitScale = scaleFactor   // as PDFKit took it (it keeps the zoom within its limits)
        fitsPage = true
        return true
    }

    /// Scrolls so `page` is in the middle of the view.
    private func center(_ page: PDFPage) {
        guard let documentView, let scrollView = documentView.enclosingScrollView else { return }
        let clip = scrollView.contentView
        let rect = documentView.convert(convert(page.bounds(for: displayBox), from: page), from: self)
        let size = clip.bounds.size
        let wanted = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Centres the page in the middle of the view if all of it is in view (not when the reader had scrolled
    /// part-way to the next page).
    func centerPageIfWhollyInView() {
        guard let page = middlePage, let clip = documentView?.enclosingScrollView?.contentView else { return }
        let rect = convert(page.bounds(for: displayBox), from: page)
        if convert(clip.bounds, from: clip).insetBy(dx: -1, dy: -1).contains(rect) { center(page) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.size
        let page = fitsPage && newSize != old ? middlePage : nil
        if newSize != old { endLinkPreview() }
        super.setFrameSize(newSize)
        guard let page, applyFitPageScale(for: page) else { return }
        layoutDocumentView()
        center(page)
    }

    override var autoScales: Bool {
        didSet { if autoScales { fitsPage = false } }
    }

    @objc private func scaleChanged(_ notification: Notification) {
        endLinkPreview()
        guard fitsPage, !settingFitScale, let fitScale, abs(scaleFactor - fitScale) > 0.0001 else { return }
        fitsPage = false
    }
    /// A click on a link to somewhere in this PDF, until PDFKit follows it: where the reader was, the page the link
    /// goes to, where the button went down, and until when a move of the page counts as following it.
    private struct LinkClick {
        let from: ReadingPosition
        let target: Int
        let downAt: NSPoint
        let until: CFTimeInterval
    }
    private var linkClick: LinkClick?
    /// How long after a click on a link PDFKit may take to follow it.
    static let linkFollowWait: CFTimeInterval = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        turnOffPageAnalysis()
        registerForDraggedTypes([.fileURL])
        setUpPageBox()
        NotificationCenter.default.addObserver(self, selector: #selector(documentChanged(_:)), name: .PDFViewDocumentChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(scaleChanged(_:)), name: .PDFViewScaleChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: Preferences.didChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Runs `move` (which scrolls the page) and, if the page ended up somewhere else, reports a jump.
    func recordingJump(_ move: () -> Void) {
        let from = readingPosition
        move()
        if let from, let now = readingPosition, now.isFar(from: from) { onJump?(from) }
    }

    // A click on a link: PDFKit follows it itself, after the click is over, on a later turn: about 1 ms later in the
    // checks, but ~30 ms later in the owner's Lookup, past the one turn this used to wait, so the jump went
    // unrecorded and ⌘[ had nowhere to go. So: remember where the reader was, and report a jump when the page moves
    // (`pageScrolled` checks each move) to where the link goes, within `linkFollowWait`.
    override func mouseDown(with event: NSEvent) {
        endLinkPreview()
        linkClick = nil
        cancelPendingFreeNote()   // a second click: a double-click, not a note
        if highlightMouseDown(event) { return }   // a note icon or a pencil
        if let link = internalLink(at: convert(event.locationInWindow, from: nil)), let from = readingPosition,
           let document, let target = link.destination.page {
            linkClick = LinkClick(from: from, target: document.index(for: target), downAt: event.locationInWindow,
                                  until: CACurrentMediaTime() + Self.linkFollowWait)
        }
        super.mouseDown(with: event)
        reportLinkJumpIfMoved()
    }

    override func mouseDragged(with event: NSEvent) {
        if highlightMouseDragged(event) { return }   // moving a note
        dropLinkClickIfDragged(event)
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if highlightMouseUp(event) { return }
        dropLinkClickIfDragged(event)
        super.mouseUp(with: event)
        reportLinkJumpIfMoved()
        markerMouseUp(event)   // marker mode: the selection becomes a highlight
    }

    /// A drag that starts on a link selects text and follows nothing, so the page moving while it scrolls isn't a jump.
    private func dropLinkClickIfDragged(_ event: NSEvent) {
        guard let click = linkClick else { return }
        if hypot(event.locationInWindow.x - click.downAt.x, event.locationInWindow.y - click.downAt.y) > 4 { linkClick = nil }
    }

    /// After a click on a link: once the page has moved away from where the reader was and the link's page is in
    /// view, PDFKit has followed it, and that's the jump ⌘[ undoes. Nothing after `linkFollowWait`.
    func reportLinkJumpIfMoved() {
        guard let click = linkClick else { return }
        guard CACurrentMediaTime() <= click.until else { linkClick = nil; return }
        guard let now = readingPosition, now.isFar(from: click.from), pagesInView?.contains(click.target) == true else { return }
        linkClick = nil
        onJump?(click.from)
    }

    /// Whether the event is on a link to a place in this PDF (not a web link).
    func isLinkInsidePDF(at event: NSEvent) -> Bool {
        internalLink(at: convert(event.locationInWindow, from: nil)) != nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { PDFDrop.open(sender, droppedOn: self) }
}

/// Shared drag-and-drop handling: accept PDF files and open them as tabs in the drop window.
@MainActor
enum PDFDrop {
    static func urls(in info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.pdf.identifier],
        ]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    static func operation(for info: NSDraggingInfo) -> NSDragOperation {
        urls(in: info).isEmpty ? [] : .copy
    }

    static func open(_ info: NSDraggingInfo, droppedOn view: NSView) -> Bool {
        let urls = urls(in: info)
        guard !urls.isEmpty else { return false }
        let reader = view.window?.windowController as? ReaderWindowController
        // Open after the drop finishes, so an error alert can't stall the drag in Finder.
        DispatchQueue.main.async {
            (NSApp.delegate as? AppDelegate)?.open(urls, in: reader)
        }
        return true
    }
}
