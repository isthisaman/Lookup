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

    /// The PDF shown next to the tab bar (the selected tab's view).
    var pdfView: NSView? {
        didSet {
            guard pdfView !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let pdfView { addSubview(pdfView, positioned: .below, relativeTo: nil) }
            relayout()
        }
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

        // The panel sits below the sidebar, so it slides out from under the sidebar's edge.
        addSubview(contentsPanel)
        addSubview(contentsDivider)
        addSubview(bar)
        addSubview(divider)
        addSubview(resizeHandle)
        addSubview(contentsResizeHandle)
        addSubview(edgeZone)   // clicks pass through it

        resizeHandle.onDrag = { [weak self] x in
            guard let self else { return }
            sidebarWidth = min(max(x, Self.minSidebarWidth), maxSidebarWidthForWindow)
            relayout()
        }
        resizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            Preferences.sidebarWidth = Double(sidebarWidth)
        }
        contentsResizeHandle.onDrag = { [weak self] x in
            guard let self else { return }
            // The divider on the panel's right edge follows the pointer, like the sidebar's.
            contentsWidth = min(max(x - contentsLeftEdge(tabs: tabsReveal), Self.minContentsWidth), maxContentsWidthForWindow)
            relayout()
        }
        contentsResizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            Preferences.contentsWidth = Double(contentsWidth)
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
    private func dropPeek() {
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

    /// Widest the sidebar may be in this window: leaves room for the page (and an open contents panel).
    private var maxSidebarWidthForWindow: CGFloat {
        let reserved = Self.minPageWidth + (contentsShown ? Self.minContentsWidth + 1 : 0)
        return max(Self.minSidebarWidth, min(Self.maxSidebarWidth, bounds.width - reserved))
    }

    /// Widest the contents panel may be next to the sidebar, leaving room for the page.
    private var maxContentsWidthForWindow: CGFloat {
        let sidebar = position == .side && !tabsHidden ? currentSidebarWidth + 1 : 0
        return max(Self.minContentsWidth, min(Self.maxContentsWidth, bounds.width - Self.minPageWidth - sidebar - 1))
    }

    private var currentSidebarWidth: CGFloat { min(sidebarWidth, maxSidebarWidthForWindow) }
    private var currentContentsWidth: CGFloat { min(contentsWidth, maxContentsWidthForWindow) }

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
        }

        let pageFrame = currentPageFrame()
        pdfView?.frame = pageFrame
        if let findBar {
            // Against the window's right edge (where the page always ends once a slide is over), clear of a
            // legacy scroll bar, so it doesn't drift while a bar slides.
            let scroller = NSScroller.preferredScrollerStyle == .legacy
                ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let right = bounds.width - scroller - FindLook.margin
            let width = max(0, min(FindLook.width, right - pageFrame.minX - FindLook.margin))
            findBar.frame = NSRect(x: right - width, y: pageFrame.minY + FindLook.margin, width: width, height: FindLook.height)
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

/// Thin invisible strip on the edge of the sidebar or the contents panel; drag it to resize the bar.
@MainActor
private final class ResizeHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        onDrag?(superview.convert(event.locationInWindow, from: nil).x)
    }
    override func mouseUp(with event: NSEvent) { onDragEnd?() }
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
    /// Called with where the reader was when a jump moved the page.
    var onJump: ((ReadingPosition) -> Void)?
    /// Where the reader was when a link to somewhere in this PDF was clicked, until the page moves.
    private var linkClickedFrom: ReadingPosition?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Runs `move` (which scrolls the page) and, if the page ended up somewhere else, reports a jump.
    func recordingJump(_ move: () -> Void) {
        let from = readingPosition
        move()
        if let from, let now = readingPosition, now.isFar(from: from) { onJump?(from) }
    }

    // A click on a link: PDFKit follows it itself, during or right after the click. Rather than depend
    // on how, remember where the reader was and report a jump once the page has moved.
    override func mouseDown(with event: NSEvent) {
        linkClickedFrom = isLinkInsidePDF(at: event) ? readingPosition : nil
        super.mouseDown(with: event)
        reportLinkJumpIfMoved()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        reportLinkJumpIfMoved()
        guard linkClickedFrom != nil else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.reportLinkJumpIfMoved()
                self?.linkClickedFrom = nil   // the link went nowhere (or the click was a drag)
            }
        }
    }

    private func reportLinkJumpIfMoved() {
        guard let from = linkClickedFrom, let now = readingPosition, now.isFar(from: from) else { return }
        linkClickedFrom = nil
        onJump?(from)
    }

    /// Whether the event is on a link to a place in this PDF (not a web link).
    func isLinkInsidePDF(at event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false),
              let annotation = page.annotation(at: convert(point, to: page)) else { return false }
        return annotation.destination != nil || annotation.action is PDFActionGoTo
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
