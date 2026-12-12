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
            swapPanel(oldValue, for: findBar)
        }
    }

    /// Marker mode's palette (HighlightViews.swift) while it's on: at the page's right edge (the half you're in),
    /// halfway down; over the pages, under the ⌘K bar.
    var markerPalette: NSView? {
        didSet {
            guard markerPalette !== oldValue else { return }
            swapPanel(oldValue, for: markerPalette)
        }
    }

    /// A panel over the pages changed: the old one goes, the new one goes under the ⌘K bar (if open).
    private func swapPanel(_ old: NSView?, for new: NSView?) {
        old?.removeFromSuperview()
        if let new {
            if let overlay { addSubview(new, positioned: .below, relativeTo: overlay) } else { addSubview(new) }
        }
        relayout()
    }

    /// Where a panel against the page's right edge ends (the find bar, the marker palette): against the window's
    /// right edge when the page reaches it (where it ends once a slide is over, so the panel doesn't drift while a bar
    /// slides), clear of a legacy scroll bar.
    private func panelRight(focused: NSRect, page: NSRect) -> CGFloat {
        let reachesRight = focused.maxX >= page.maxX - 0.5
        return (reachesRight ? bounds.width : focused.maxX) - FindLook.legacyScrollerWidth - FindLook.margin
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
        banner.fade(to: 1, duration: 0.12)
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
        banner.fade(to: 0, duration: 0.25)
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

        // The sidebar's edge, shown or peeking: one width for both (a peek lies over the page, so the page doesn't
        // move while it's dragged).
        resizeHandle.onDrag = { [weak self] point in
            guard let self else { return }
            draggingSidebar = true
            cancelUnpeek()   // the pointer may run past the edge while dragging: the peek stays
            sidebarWidth = min(max(point.x, Self.minSidebarWidth), maxSidebarWidthForWindow)
            relayout()
        }
        resizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            Preferences.sidebarWidth = Double(sidebarWidth)
            guard draggingSidebar else { return }
            draggingSidebar = false
            // Let go off a peeking sidebar: it slides away as if the pointer had just left it.
            if peeking, let window, !isOverPeekingSidebar(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
                scheduleUnpeek()
            }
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
    /// The sidebar's edge is being dragged (a peek stays meanwhile).
    private var draggingSidebar = false
    private static let edgeWidth: CGFloat = 6
    private static let peekDelay: TimeInterval = 0.12     // passing over the edge on the way in doesn't count
    private static let unpeekDelay: TimeInterval = 0.25

    /// Where the tab bar wants to be: shown, or hidden unless it's peeking.
    private var tabsTarget: CGFloat { tabsHidden && !peeking ? 0 : 1 }

    private var canPeek: Bool {
        revealsSidebarAtEdge && position == .side && tabsHidden && overlay == nil && startView == nil && window?.isKeyWindow == true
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
        if isOverPeekingSidebar(convert(event.locationInWindow, from: nil)) { cancelUnpeek() } else { scheduleUnpeek() }
    }

    /// Whether a point is on the peeking sidebar or its resize strip (which reaches a few points past its edge).
    private func isOverPeekingSidebar(_ point: NSPoint) -> Bool {
        bounds.contains(point) && point.x <= max(currentSidebarWidth + 1, resizeHandle.isHidden ? 0 : resizeHandle.frame.maxX)
    }

    override func mouseExited(with event: NSEvent) {
        guard peeking, event.trackingArea === peekTracking else { return super.mouseExited(with: event) }
        scheduleUnpeek()   // the pointer left the window
    }

    private func scheduleUnpeek() {
        guard !unpeekPending, !draggingSidebar else { return }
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
        if draggingSidebar || isOverPeekingSidebar(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { return }   // it came back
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
        // The sidebar's edge can be dragged when it's fully out, shown or peeking.
        resizeHandle.isHidden = !(position == .side && tabsReveal == 1)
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
        // While the sidebar peeks over the panel, the panel's edge stays put (the owner's choice: it would be dragged by
        // mistake, aiming for the sidebar's), and where the sidebar covers it it mustn't take the clicks for the tabs.
        contentsResizeHandle.isHidden = contentsReveal != 1 || overlaying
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
            // In the top-right corner of the page (the half you're in).
            let right = panelRight(focused: focusedFrame, page: pageFrame)
            let width = max(0, min(FindLook.width, right - focusedFrame.minX - FindLook.margin))
            findBar.frame = NSRect(x: right - width, y: focusedFrame.minY + FindLook.margin, width: width, height: FindLook.height)
        }
        if let palette = markerPalette as? MarkerPaletteView {
            // At the page's right edge, as the find bar; centred on the page's height.
            let right = panelRight(focused: focusedFrame, page: pageFrame)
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
        if let startView {
            // A window with no tabs yet: only the blank window's choices, no sidebar, panel or resize strips.
            for view in [bar, divider, resizeHandle, edgeZone, contentsPanel, contentsDivider, contentsResizeHandle] as [NSView] {
                view.isHidden = true
            }
            startView.frame = NSRect(x: 0, y: top, width: bounds.width, height: belowTitlebar)
        }
        if let overlay {
            overlay.frame = bounds
            overlay.topInset = top
        }
    }

    // MARK: Blank window
    //
    // Lookup opened by itself shows a window with no tabs yet: Open PDF… and Restore Last Session in the middle
    // (StartView.swift). The first tab takes it away.

    private(set) var startView: StartView?

    /// Puts the blank window's choices in the window, or takes them away (nil).
    func showStart(_ view: StartView?) {
        startView?.removeFromSuperview()
        startView = view
        if let view {
            if let overlay { addSubview(view, positioned: .below, relativeTo: overlay) } else { addSubview(view) }
        }
        relayout()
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
