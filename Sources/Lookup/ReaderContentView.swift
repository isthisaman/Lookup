import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Root view of a reader window: the tab bar (side or top) plus the selected PDF.
/// The window's title bar is transparent, so the sidebar runs to the top edge under the window buttons.
@MainActor
final class ReaderContentView: NSView {
    let tabStrip = TabStripView()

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

    private let bar = ColorView(color: Theme.sidebar)
    private let divider = ColorView(color: Theme.divider)
    private let resizeHandle = ResizeHandle()
    private var position: Preferences.TabPosition = .side
    private var sidebarWidth = CGFloat(Preferences.sidebarWidth)

    /// How much of the tab bar is showing: 1 = fully shown, 0 = hidden. Animated by `setTabs`.
    private var reveal: CGFloat = 1 {
        didSet { relayout() }
    }
    private var revealAnimation: RevealAnimation?
    private var displayLink: CADisplayLink?
    private static let reportsTiming = ProcessInfo.processInfo.environment["LOOKUP_TIMING"] != nil

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.content.cgColor
        bar.addSubview(tabStrip)

        addSubview(bar)
        addSubview(divider)
        addSubview(resizeHandle)

        resizeHandle.onDrag = { [weak self] x in
            guard let self else { return }
            sidebarWidth = min(max(x, Self.minSidebarWidth), maxSidebarWidthForWindow)
            relayout()
        }
        resizeHandle.onDragEnd = { [weak self] in
            guard let self else { return }
            Preferences.sidebarWidth = Double(sidebarWidth)
        }
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Puts the tab bar at `position`, or hides it. With `animated`, hiding and showing slide.
    func setTabs(position: Preferences.TabPosition, hidden: Bool, animated: Bool) {
        let target: CGFloat = hidden ? 0 : 1
        let positionChanged = position != self.position
        self.position = position
        tabStrip.orientation = position == .side ? .vertical : .horizontal

        // A slide reversed halfway through takes half the time.
        let duration = Preferences.tabBarAnimationDuration * Double(abs(target - reveal))
        let shouldAnimate = animated && !positionChanged && duration > 0
            && window?.occlusionState.contains(.visible) == true
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate {
            startRevealAnimation(to: target, duration: duration)
        } else {
            stopRevealAnimation()
            reveal = target   // didSet lays everything out
        }
    }

    /// Jumps any running slide to its end (e.g. when the window closes).
    func finishAnimations() {
        guard let animation = revealAnimation else { return }
        stopRevealAnimation()
        reveal = animation.to
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        relayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { finishAnimations() }
        relayout()
    }

    // MARK: Show/hide animation
    //
    // Driven by the screen's display link: each frame sets `reveal`, which re-runs the same
    // layout code, so the bar and the page slide together.

    private func startRevealAnimation(to target: CGFloat, duration: CFTimeInterval) {
        revealAnimation = RevealAnimation(from: reveal, to: target, start: CACurrentMediaTime(), duration: duration)
        if displayLink == nil {
            let link = displayLink(target: self, selector: #selector(stepReveal(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func stepReveal(_ link: CADisplayLink) {
        guard var animation = revealAnimation else { return stopRevealAnimation() }
        let progress = min(1, max(0, (link.targetTimestamp - animation.start) / animation.duration))
        // Ease in and out (cubic): the bar starts and stops gently.
        let eased = progress < 0.5 ? 4 * progress * progress * progress : 1 - pow(-2 * progress + 2, 3) / 2
        let layoutStart = CACurrentMediaTime()
        reveal = animation.from + (animation.to - animation.from) * CGFloat(eased)
        animation.frames += 1
        animation.slowestLayout = max(animation.slowestLayout, CACurrentMediaTime() - layoutStart)
        revealAnimation = animation
        if progress >= 1 { stopRevealAnimation() }
    }

    private func stopRevealAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        if Self.reportsTiming, let animation = revealAnimation, animation.frames > 0 {
            print(String(format: "Lookup: tab bar slide %d frames in %.0f ms, slowest frame layout %.1f ms",
                         animation.frames, (CACurrentMediaTime() - animation.start) * 1000, animation.slowestLayout * 1000))
            fflush(stdout)
        }
        revealAnimation = nil
    }

    /// Widest the sidebar may be in this window: leaves at least 200pt for the page.
    private var maxSidebarWidthForWindow: CGFloat {
        max(Self.minSidebarWidth, min(Self.maxSidebarWidth, bounds.width - 200))
    }

    /// Height of the transparent title bar over the top of this view (0 in full screen).
    private var titlebarHeight: CGFloat {
        guard let window else { return 0 }
        return max(0, bounds.height - window.contentLayoutRect.height)
    }

    func relayout() {
        let bounds = self.bounds
        let top = titlebarHeight
        let belowTitlebar = max(0, bounds.height - top)
        let showing = reveal > 0
        bar.isHidden = !showing
        divider.isHidden = !showing
        resizeHandle.isHidden = !(position == .side && reveal == 1)

        if showing {
            switch position {
            case .side:
                // The sidebar slides in from the left edge.
                let width = currentSidebarWidth
                let visible = (width * reveal).rounded()
                bar.frame = NSRect(x: visible - width, y: 0, width: width, height: bounds.height)
                tabStrip.frame = NSRect(x: 0, y: top, width: width, height: belowTitlebar)
                divider.frame = NSRect(x: visible, y: 0, width: 1, height: bounds.height)
                resizeHandle.frame = NSRect(x: visible - 3, y: top, width: 7, height: belowTitlebar)
            case .top:
                // The bar (title-bar area plus tabs) slides down from the top edge.
                let barHeight = top + Self.topBarHeight
                let bottom = (barHeight * reveal).rounded()
                bar.frame = NSRect(x: 0, y: bottom - barHeight, width: bounds.width, height: barHeight)
                tabStrip.frame = NSRect(x: 0, y: top, width: bounds.width, height: Self.topBarHeight)
                divider.frame = NSRect(x: 0, y: bottom, width: bounds.width, height: 1)
                divider.isHidden = bottom < top          // no line across the title-bar area
            }
        }

        // While sliding, the page takes its final size once and then only moves, so PDFKit
        // doesn't re-render it every frame. What it uncovers is black, like the page background.
        var content = contentFrame(reveal: reveal)
        if let animation = revealAnimation { content.size = contentFrame(reveal: animation.to).size }
        pdfView?.frame = content
    }

    private var currentSidebarWidth: CGFloat { min(sidebarWidth, maxSidebarWidthForWindow) }

    /// Where the page sits when the tab bar is `reveal` shown (0 = hidden, 1 = shown).
    private func contentFrame(reveal: CGFloat) -> NSRect {
        let top = titlebarHeight
        guard reveal > 0 else {
            return NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        }
        switch position {
        case .side:
            let edge = (currentSidebarWidth * reveal).rounded() + 1
            return NSRect(x: edge, y: top, width: max(0, bounds.width - edge), height: max(0, bounds.height - top))
        case .top:
            let bottom = ((top + Self.topBarHeight) * reveal).rounded()
            let contentTop = max(top, bottom + 1)
            return NSRect(x: 0, y: contentTop, width: bounds.width, height: max(0, bounds.height - contentTop))
        }
    }

    // Dropping PDFs anywhere outside the page (e.g. on the tab bar) opens them as tabs.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { PDFDrop.open(sender, droppedOn: self) }
}

/// One run of the tab bar sliding in or out.
private struct RevealAnimation {
    let from: CGFloat
    let to: CGFloat
    let start: CFTimeInterval
    let duration: CFTimeInterval
    var frames = 0
    var slowestLayout: CFTimeInterval = 0
}

/// Thin invisible strip on the sidebar's edge; drag it to resize the sidebar.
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

/// PDFView that also accepts PDFs dragged onto the page.
final class ReaderView: PDFView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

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
