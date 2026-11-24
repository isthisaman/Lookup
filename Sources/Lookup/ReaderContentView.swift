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
    private var tabsHidden = false
    private var sidebarWidth = CGFloat(Preferences.sidebarWidth)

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

    func setTabs(position: Preferences.TabPosition, hidden: Bool) {
        self.position = position
        tabsHidden = hidden
        tabStrip.orientation = position == .side ? .vertical : .horizontal
        relayout()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        relayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        relayout()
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
        var content = NSRect(x: 0, y: top, width: bounds.width, height: belowTitlebar)
        bar.isHidden = tabsHidden
        divider.isHidden = tabsHidden
        resizeHandle.isHidden = tabsHidden || position == .top

        if !tabsHidden {
            switch position {
            case .side:
                let width = min(sidebarWidth, maxSidebarWidthForWindow)
                bar.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
                tabStrip.frame = NSRect(x: 0, y: top, width: width, height: belowTitlebar)
                divider.frame = NSRect(x: width, y: 0, width: 1, height: bounds.height)
                resizeHandle.frame = NSRect(x: width - 3, y: top, width: 7, height: belowTitlebar)
                content = NSRect(x: width + 1, y: top, width: max(0, bounds.width - width - 1), height: belowTitlebar)
            case .top:
                let barHeight = top + Self.topBarHeight
                bar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
                tabStrip.frame = NSRect(x: 0, y: top, width: bounds.width, height: Self.topBarHeight)
                divider.frame = NSRect(x: 0, y: barHeight, width: bounds.width, height: 1)
                content = NSRect(x: 0, y: barHeight + 1, width: bounds.width, height: max(0, bounds.height - barHeight - 1))
            }
        }
        pdfView?.frame = content
    }

    // Dropping PDFs anywhere outside the page (e.g. on the tab bar) opens them as tabs.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { PDFDrop.operation(for: sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { PDFDrop.open(sender, droppedOn: self) }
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
