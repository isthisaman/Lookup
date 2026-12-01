import AppKit
import PDFKit

// Link previews: rest the pointer on a link to another place in the PDF (a citation, an equation, a figure) and a
// small panel above it shows where the link goes, at the reader's zoom. Move the pointer into the panel and scroll
// there to read on (onto the next pages too); click it to go there. A web link shows its address instead, in a
// one-line box. Both are subviews of the page view, like the page box, so each half of a split has its own. Nothing
// is made until the first one shows, and the panel holds one image, let go when it hides.

/// Every value that sets how link previews look and behave.
enum LinkPreviewLook {
    /// How long the pointer has to rest on a link (Settings ▸ General).
    @MainActor static var delay: TimeInterval { Double(Preferences.linkPreviewDelay) / 1000 }
    /// How often the pointer is checked while waiting out the delay, or while it's away from a shown preview
    /// (the leave grace). Once a preview shows (or couldn't), it's only checked `restingCheckInterval` apart, for
    /// the pointer leaving the window or the app losing focus.
    static let checkInterval: TimeInterval = 0.05
    static let restingCheckInterval: TimeInterval = 0.25
    /// Once a preview shows, the pointer may be off both the link and the panel this long (on its way between them).
    static let leaveGrace: TimeInterval = 0.15
    /// The panel's largest size on screen, border included (Settings ▸ General).
    @MainActor static var maxSize: NSSize {
        NSSize(width: Preferences.linkPreviewWidth, height: Preferences.linkPreviewHeight)
    }
    /// With less room than this above and below the link, no preview shows.
    static let minHeight: CGFloat = 60
    /// The target page is drawn at the reader's zoom, kept within this range.
    static let zoomRange: ClosedRange<CGFloat> = 1...2
    /// Space between the link and the panel, and the least space from the page view's edges.
    static let gap: CGFloat = 6
    static let margin: CGFloat = 8
    /// The dark frame around the page image (the find bar's colour).
    static let inset: CGFloat = 2
    /// Page space shown left of and above the link's target point, for context.
    static let contextLeft: CGFloat = 12
    static let contextAbove: CGFloat = 10
    /// Page points between one page and the next when scrolling on (the reader's page-area colour).
    static let pageGap: CGFloat = 8
    /// One step of a mouse wheel, in points (a trackpad gives points itself).
    static let wheelStep: CGFloat = 12
    /// The address box for a web link: its height, text size and the space left and right of the text. Its width
    /// follows the address, up to the preview's largest width.
    static let addressHeight: CGFloat = 26
    static let addressFontSize: CGFloat = 12
    static let addressPadding: CGFloat = 10
    static let fadeIn: TimeInterval = 0.1
}

/// Where a preview is in the PDF: the page, how far below that page's top the panel's top is (page points; from the
/// page's height on, it's in the gap below the page), and how far right of the page's left edge.
struct LinkPreviewPosition: Equatable, Sendable {
    var page: Int
    var down: CGFloat
    var left: CGFloat
}

/// What a preview shows and where it goes. Pure, so the checks need no window.
enum LinkPreviewLayout {
    /// The part of the target page to show first, in page space: starting a little left of and above the link's
    /// target point (the spot clicking would bring to the top of the window), `size` big on screen at `zoom`. Below
    /// the page's bottom it runs on to the next page. An unspecified coordinate (`kPDFDestinationUnspecifiedValue`,
    /// as in a "fit width" link) means the page's left edge or its top.
    nonisolated static func region(target: NSPoint, pageBox: NSRect, zoom: CGFloat, size: NSSize) -> NSRect {
        let unspecified = kPDFDestinationUnspecifiedValue
        let x = target.x == unspecified || !target.x.isFinite ? pageBox.minX : target.x
        let y = target.y == unspecified || !target.y.isFinite ? pageBox.maxY : target.y
        let width = min(size.width / zoom, pageBox.width), height = min(size.height / zoom, pageBox.height)
        let left = min(max(pageBox.minX, x - LinkPreviewLook.contextLeft), pageBox.maxX - width)
        let top = min(max(pageBox.minY, y + LinkPreviewLook.contextAbove), pageBox.maxY)
        return NSRect(x: left, y: top - height, width: width, height: height)
    }

    /// The panel's frame (y up, in `bounds`) for `content` (inside the frame): above the link if it fits there,
    /// else below; with room for neither, on the roomier side, made shorter. Centred on the pointer, kept inside
    /// `bounds`. Nil when there's less than `minHeight` either way (the address box passes its own height: it
    /// never shrinks).
    nonisolated static func frame(link: NSRect, pointerX: CGFloat, content: NSSize, bounds: NSRect,
                                  minHeight: CGFloat = LinkPreviewLook.minHeight) -> NSRect? {
        let look = LinkPreviewLook.self
        let width = min(content.width + 2 * look.inset, bounds.width - 2 * look.margin)
        let wanted = content.height + 2 * look.inset
        let roomAbove = bounds.maxY - look.margin - (link.maxY + look.gap)
        let roomBelow = link.minY - look.gap - (bounds.minY + look.margin)
        let above: Bool, height: CGFloat
        if roomAbove >= wanted {
            (above, height) = (true, wanted)
        } else if roomBelow >= wanted {
            (above, height) = (false, wanted)
        } else {
            (above, height) = roomAbove >= roomBelow ? (true, roomAbove) : (false, roomBelow)
        }
        guard height >= minHeight, width >= min(look.minHeight, content.width + 2 * look.inset) else { return nil }
        let y = above ? link.maxY + look.gap : link.minY - look.gap - height
        let x = min(max(bounds.minX + look.margin, pointerX - width / 2), bounds.maxX - look.margin - width)
        return NSRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    /// A web link's address as the box shows it: the site it really goes to (never a "name@" before it, and a
    /// lookalike in another alphabet stays in its "xn--" form), without "https://" and "www.", then the path and
    /// query decoded (%20 → space), a bare site without its last "/"; an e-mail link's address alone; anything else
    /// as it is. Control and invisible formatting characters (such as a right-to-left override) are left out, so
    /// an address can't be made to read as another.
    nonisolated static func address(_ url: URL) -> String {
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), var site = parts.encodedHost
            else { return visible(url.absoluteString) }
            if site.lowercased().hasPrefix("www.") { site.removeFirst(4) }
            if let port = parts.port { site += ":\(port)" }
            var rest = parts.path
            if let query = parts.query { rest += "?" + query }
            if let fragment = parts.fragment { rest += "#" + fragment }
            if rest == "/" { rest = "" }
            return visible(site + rest)
        case "mailto":
            let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
            return visible(text.drop { $0 != ":" }.dropFirst())
        default:
            return visible(url.absoluteString)
        }
    }

    /// `text` without control and invisible formatting characters.
    nonisolated static func visible<Text: StringProtocol>(_ text: Text) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let kind = scalar.properties.generalCategory
            if kind != .control && kind != .format { kept.append(scalar) }
        }
        return String(kept)
    }

    /// `position` moved `right` and `down` (page points), onto other pages as needed, and kept in the document: not
    /// above the first page's top, not past the last page's bottom (`view` is what the panel shows, in page points),
    /// not past a page's sides. `pageSize` gives each page's size as shown (`PDFPage.shownSize`).
    nonisolated static func scrolled(_ position: LinkPreviewPosition, right: CGFloat, down: CGFloat, view: NSSize,
                                     pageCount: Int, pageSize: (Int) -> NSSize) -> LinkPreviewPosition {
        guard pageCount > 0 else { return position }
        let gap = LinkPreviewLook.pageGap
        var page = min(max(position.page, 0), pageCount - 1)
        var offset = position.down + down
        while page < pageCount - 1, offset >= pageSize(page).height + gap {
            offset -= pageSize(page).height + gap
            page += 1
        }
        while page > 0, offset < 0 {
            page -= 1
            offset += pageSize(page).height + gap
        }
        offset = max(0, offset)
        // The document mustn't end inside the panel: how much is there below the panel's top?
        var below = pageSize(page).height - offset, next = page + 1
        while below < view.height, next < pageCount {
            below += gap + pageSize(next).height
            next += 1
        }
        var back = max(0, view.height - below)
        while back > 0 {
            if offset >= back {
                offset -= back
                back = 0
            } else if page > 0 {
                back -= offset
                page -= 1
                offset = pageSize(page).height + gap
            } else {
                offset = 0
                back = 0
            }
        }
        let left = min(max(0, position.left + right), max(0, pageSize(page).width - view.width))
        return LinkPreviewPosition(page: page, down: offset, left: left)
    }
}

/// What a shown preview is drawn from, so a scroll can draw it again.
@MainActor
struct LinkPreviewContent {
    let document: PDFDocument
    var position: LinkPreviewPosition
    /// What the panel shows, in page points.
    let size: NSSize
    let zoom: CGFloat
    let box: PDFDisplayBox
}

/// The panel: the find bar's look around the page image. While shown it takes scrolls and clicks (the page view
/// says what they do); hidden, it lets everything through.
@MainActor
final class LinkPreviewView: NSView {
    private let pageLayer = CALayer()
    private(set) var isShown = false
    /// What it shows (nil while hidden, so the image's memory goes).
    private(set) var image: CGImage?
    private(set) var content: LinkPreviewContent?
    var onScroll: ((NSEvent) -> Void)?
    var onClick: (() -> Void)?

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
        pageLayer.backgroundColor = NSColor.white.cgColor
        pageLayer.contentsGravity = .resize
        pageLayer.cornerRadius = max(0, FindLook.cornerRadius - LinkPreviewLook.inset)
        pageLayer.masksToBounds = true
        layer?.addSublayer(pageLayer)
        alphaValue = 0
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { isShown && frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageLayer.frame = bounds.insetBy(dx: LinkPreviewLook.inset, dy: LinkPreviewLook.inset)
        CATransaction.commit()
    }

    func show(_ image: CGImage, content: LinkPreviewContent, frame: NSRect) {
        self.frame = frame
        update(image, content: content)
        isShown = true
        isHidden = false
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? LinkPreviewLook.fadeIn : 0
            animator().alphaValue = 1
        }
    }

    /// New contents in the same panel (after a scroll).
    func update(_ image: CGImage, content: LinkPreviewContent) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.image = image
        self.content = content
        pageLayer.contents = image
        pageLayer.frame = bounds.insetBy(dx: LinkPreviewLook.inset, dy: LinkPreviewLook.inset)
        CATransaction.commit()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        alphaValue = 0
        isHidden = true
        pageLayer.contents = nil
        image = nil
        content = nil
    }
}

enum LinkPreview {
    /// The panel's picture: `size` page points from `position` on, drawn at `zoom` × `scale` pixels per point. Pages
    /// are white; when it runs past a page's end, the gap and the next page follow, as in the reader. Each page is
    /// placed in its own drawing space: `draw(with:to:)` puts the page as shown (its box's corner at 0,0, turned by
    /// its rotation) there, so `position` counts from the shown page's top-left, whatever the box or rotation.
    @MainActor
    static func image(of document: PDFDocument, at position: LinkPreviewPosition, size: NSSize, zoom: CGFloat,
                      scale: CGFloat, box: PDFDisplayBox) -> CGImage? {
        let pixels = zoom * scale
        let width = Int((size.width * pixels).rounded()), height = Int((size.height * pixels).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(Theme.content.cgColor)   // between pages
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: pixels, y: pixels)
        var top = size.height   // where the next part goes, from the image's bottom
        var index = position.page, down = position.down
        while top > 0, index < document.pageCount, let page = document.page(at: index) {
            let shown = page.shownSize(box)
            if down < shown.height {
                let visible = min(shown.height - down, top)
                let left = min(position.left, max(0, shown.width - size.width))
                let part = NSRect(x: left, y: shown.height - down - visible,
                                  width: min(size.width, shown.width - left), height: visible)
                context.saveGState()
                context.translateBy(x: -part.minX, y: top - visible - part.minY)
                context.clip(to: part)
                context.setFillColor(.white)
                context.fill(part)
                page.draw(with: box, to: context)
                context.restoreGState()
                top -= visible
                down = shown.height
            }
            top -= LinkPreviewLook.pageGap - (down - shown.height)   // what's left of the gap below this page
            index += 1
            down = 0
        }
        return context.makeImage()
    }
}

extension PDFPage {
    /// The page's size as it's shown: its box, turned by its rotation.
    func shownSize(_ box: PDFDisplayBox) -> NSSize {
        let size = bounds(for: box).size
        return rotation % 180 == 0 ? size : NSSize(width: size.height, height: size.width)
    }
}

/// A web link's address, one line in the find bar's look (cut short in the middle when too long). Never takes clicks:
/// clicking the link opens it, as always.
@MainActor
final class LinkAddressView: NSView {
    private let label = NSTextField(labelWithString: "")
    private(set) var isShown = false
    var text: String { label.stringValue }
    /// Whether the address is too long for the box, so it shows cut short in the middle ("…").
    var isCutInMiddle: Bool {
        label.lineBreakMode == .byTruncatingMiddle && label.maximumNumberOfLines == 1
            && label.intrinsicContentSize.width > label.frame.width + 0.5
    }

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
        label.font = .systemFont(ofSize: LinkPreviewLook.addressFontSize)
        label.textColor = Theme.selectedText
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        addSubview(label)
        alphaValue = 0
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// How wide the box would be to show `text` whole.
    func width(for text: String) -> CGFloat {
        label.stringValue = text
        return (label.intrinsicContentSize.width + 2 * LinkPreviewLook.addressPadding).rounded(.up)
    }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: LinkPreviewLook.addressPadding, y: ((bounds.height - height) / 2).rounded(),
                             width: max(0, bounds.width - 2 * LinkPreviewLook.addressPadding), height: height)
    }

    func show(_ text: String, frame: NSRect) {
        label.stringValue = text
        self.frame = frame
        needsLayout = true
        layoutSubtreeIfNeeded()
        isShown = true
        isHidden = false
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? LinkPreviewLook.fadeIn : 0
            animator().alphaValue = 1
        }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        alphaValue = 0
        isHidden = true
    }
}

/// Where a link under the pointer goes: a place in this PDF (previewed) or a web address (shown as text).
enum LinkTarget {
    case place(PDFDestination)
    case address(URL)
}

/// The link the pointer is on (waiting out the delay, or previewed): since when, and since when it's been off both
/// the link and its panel (a shown preview waits `leaveGrace` before going).
@MainActor
struct LinkHover {
    let annotation: PDFAnnotation
    let since: CFTimeInterval
    var leftAt: CFTimeInterval?
    /// Whether the preview (or address) has been tried: once per hover, even if there was no room to show it.
    var tried = false
}

// MARK: - The page view's side

extension ReaderView {
    /// The link at `point` (view coordinates) and where it goes: a place in this PDF (a destination or a go-to
    /// action) or a web address (a URL, or a URL action). Nil for anything else.
    func linkTarget(at point: NSPoint) -> (annotation: PDFAnnotation, target: LinkTarget)? {
        guard let page = page(for: point, nearest: false),
              let annotation = page.annotation(at: convert(point, to: page)) else { return nil }
        if let destination = annotation.destination { return (annotation, .place(destination)) }
        if let goTo = annotation.action as? PDFActionGoTo { return (annotation, .place(goTo.destination)) }
        if let url = annotation.url ?? (annotation.action as? PDFActionURL)?.url { return (annotation, .address(url)) }
        return nil
    }

    /// A link to another place in this PDF at `point` (view coordinates): the link and where it goes.
    func internalLink(at point: NSPoint) -> (annotation: PDFAnnotation, destination: PDFDestination)? {
        guard let link = linkTarget(at: point), case .place(let destination) = link.target else { return nil }
        return (link.annotation, destination)
    }

    /// Whether `point` (view coordinates) is on the shown preview.
    func isOverLinkPreview(_ point: NSPoint) -> Bool {
        guard let preview = linkPreview, preview.isShown else { return false }
        return preview.frame.contains(point)
    }

    /// The pointer moved to `windowPoint` (nil: somewhere no preview should show, such as a resize strip). On a
    /// link, the preview shows once the pointer has rested there for `LinkPreviewLook.delay`; on the shown panel
    /// (or the gap between it and the link) it stays.
    func linkHover(at windowPoint: NSPoint?) {
        guard Preferences.showsLinkPreviews, let windowPoint, isPointerOnPage(windowPoint) else { leaveLink(); return }
        let point = convert(windowPoint, from: nil)
        if isNearLinkPreview(point) { hoveredLink?.leftAt = nil; return }
        guard let link = linkTarget(at: point)?.annotation else { leaveLink(); return }
        if hoveredLink?.annotation === link { hoveredLink?.leftAt = nil; return }
        endLinkPreview()
        hoveredLink = LinkHover(annotation: link, since: CACurrentMediaTime())
        watchPointer(every: LinkPreviewLook.checkInterval)
    }

    /// Checks the pointer every `interval` from now on (a repeating timer, kept if it already has that pace).
    private func watchPointer(every interval: TimeInterval) {
        if let hoverTimer, hoverTimer.isValid, hoverTimer.timeInterval == interval { return }
        hoverTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLinkHover() }
        }
        timer.tolerance = interval / 4
        hoverTimer = timer
    }

    /// Hides the preview or address box (if any) and stops watching the pointer.
    func endLinkPreview() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoveredLink = nil
        linkPreview?.hide()
        linkAddress?.hide()
    }

    /// The pointer is off the link and its panel: a preview still waiting is dropped; a shown one goes once the
    /// pointer has stayed away `leaveGrace` (checked by the timer).
    private func leaveLink() {
        guard linkPreview?.isShown == true, hoveredLink != nil else { endLinkPreview(); return }
        if hoveredLink?.leftAt == nil { hoveredLink?.leftAt = CACurrentMediaTime() }
        watchPointer(every: LinkPreviewLook.checkInterval)
    }

    /// On the shown panel, or close enough to be on the way to it from the link (the gap between them).
    private func isNearLinkPreview(_ point: NSPoint) -> Bool {
        guard let preview = linkPreview, preview.isShown else { return false }
        let reach = LinkPreviewLook.gap + 2
        return preview.frame.insetBy(dx: -reach, dy: -reach).contains(point)
    }

    /// Whether nothing (a panel, a peeking sidebar, the ⌘K bar, the page box, a note box, the reading progress box)
    /// covers the page at `windowPoint`. (The link preview counts as the page: the pointer may rest on it.)
    func isPointerOnPage(_ windowPoint: NSPoint) -> Bool {
        guard let content = window?.contentView,
              let hit = content.hitTest(content.superview?.convert(windowPoint, from: nil) ?? windowPoint) else { return false }
        let covers: [NSView?] = [pageBox, noteEditor, readingBox]
        return hit.isDescendant(of: self) && !covers.contains { $0.map { hit.isDescendant(of: $0) } ?? false }
    }

    /// While the pointer is on a link or its preview: still there (and the window still in front)? Then show the
    /// preview once the delay has passed; otherwise end it.
    private func checkLinkHover() {
        guard let hovered = hoveredLink, Preferences.showsLinkPreviews, let window,
              !linkPreviewNeedsKeyWindow || (window.isKeyWindow && NSApp.isActive) else { endLinkPreview(); return }
        let windowPoint = pointerLocation?() ?? window.mouseLocationOutsideOfEventStream
        let point = convert(windowPoint, from: nil)
        let onPage = isPointerOnPage(windowPoint)
        if onPage, isNearLinkPreview(point) {
            hoveredLink?.leftAt = nil
            watchPointer(every: LinkPreviewLook.restingCheckInterval)
            return
        }
        guard onPage, let here = linkTarget(at: point), here.annotation === hovered.annotation else {
            guard linkPreview?.isShown == true else { endLinkPreview(); return }
            let left = hovered.leftAt ?? CACurrentMediaTime()
            hoveredLink?.leftAt = left
            if CACurrentMediaTime() - left >= LinkPreviewLook.leaveGrace { endLinkPreview(); return }
            watchPointer(every: LinkPreviewLook.checkInterval)   // the grace needs a quick check
            return
        }
        hoveredLink?.leftAt = nil
        if hovered.tried {
            watchPointer(every: LinkPreviewLook.restingCheckInterval)
            return
        }
        guard CACurrentMediaTime() - hovered.since >= LinkPreviewLook.delay else { return }
        hoveredLink?.tried = true
        switch here.target {
        case .place(let destination): showLinkPreview(of: here.annotation, going: destination, pointerX: point.x)
        case .address(let url): showLinkAddress(url, of: here.annotation, pointerX: point.x)
        }
        watchPointer(every: LinkPreviewLook.restingCheckInterval)
    }

    /// A web link's address in a one-line box, placed like a preview (above the link if there's room).
    private func showLinkAddress(_ url: URL, of link: PDFAnnotation, pointerX: CGFloat) {
        guard let source = link.page else { return }
        let look = LinkPreviewLook.self
        let box = linkAddress ?? {
            let made = LinkAddressView()
            linkAddress = made   // before adding it, so didAddSubview leaves it on top
            addSubview(made)
            return made
        }()
        let text = LinkPreviewLayout.address(url)
        let size = NSSize(width: min(box.width(for: text), look.maxSize.width), height: look.addressHeight)
        let inner = NSSize(width: size.width - 2 * look.inset, height: size.height - 2 * look.inset)
        guard let frame = LinkPreviewLayout.frame(link: upright(convert(link.bounds, from: source)), pointerX: pointerX,
                                                  content: inner, bounds: NSRect(origin: .zero, size: bounds.size),
                                                  minHeight: size.height) else { return }
        box.show(text, frame: upright(frame))
    }

    private func showLinkPreview(of link: PDFAnnotation, going destination: PDFDestination, pointerX: CGFloat) {
        // A turned page would need the drawing turned too; links into those are rare enough to skip.
        guard let source = link.page, let target = destination.page, target.rotation % 360 == 0, let window,
              let document else { return }
        let look = LinkPreviewLook.self
        let zoom = min(max(scaleFactor, look.zoomRange.lowerBound), look.zoomRange.upperBound)
        let box = target.bounds(for: displayBox)
        let room = NSSize(width: min(look.maxSize.width, bounds.width - 2 * look.margin) - 2 * look.inset,
                          height: look.maxSize.height - 2 * look.inset)
        guard room.width > 0 else { return }
        let wanted = LinkPreviewLayout.region(target: destination.point, pageBox: box, zoom: zoom, size: room)
        let area = NSRect(origin: .zero, size: bounds.size)
        guard let frame = LinkPreviewLayout.frame(link: upright(convert(link.bounds, from: source)), pointerX: pointerX,
                                                  content: NSSize(width: wanted.width * zoom, height: wanted.height * zoom),
                                                  bounds: area) else { return }
        let fits = NSSize(width: frame.width - 2 * look.inset, height: frame.height - 2 * look.inset)
        let region = LinkPreviewLayout.region(target: destination.point, pageBox: box, zoom: zoom, size: fits)
        let kind = displayBox   // for the closure below
        let start = LinkPreviewPosition(page: document.index(for: target), down: box.maxY - region.maxY,
                                        left: region.minX - box.minX)
        let position = LinkPreviewLayout.scrolled(start, right: 0, down: 0, view: region.size, pageCount: document.pageCount,
                                                  pageSize: { document.page(at: $0)?.shownSize(kind) ?? .zero })
        let content = LinkPreviewContent(document: document, position: position, size: region.size, zoom: zoom, box: kind)
        guard let image = LinkPreview.image(of: document, at: position, size: region.size, zoom: zoom,
                                            scale: window.backingScaleFactor, box: kind) else { return }
        let preview = linkPreview ?? {
            let made = LinkPreviewView()
            linkPreview = made   // before adding it, so didAddSubview leaves it on top
            addSubview(made)
            made.onScroll = { [weak self] event in self?.scrollLinkPreview(with: event) }
            made.onClick = { [weak self] in self?.goToLinkPreview() }
            return made
        }()
        preview.show(image, content: content, frame: upright(frame))
    }

    /// A scroll over the shown preview moves what it shows (the page itself stays put).
    func scrollLinkPreview(with event: NSEvent) {
        guard let preview = linkPreview, var content = preview.content, let window else { return }
        let step = event.hasPreciseScrollingDeltas ? 1 : LinkPreviewLook.wheelStep
        let document = content.document, box = content.box
        let moved = LinkPreviewLayout.scrolled(content.position, right: -event.scrollingDeltaX * step / content.zoom,
                                               down: -event.scrollingDeltaY * step / content.zoom, view: content.size,
                                               pageCount: document.pageCount,
                                               pageSize: { document.page(at: $0)?.shownSize(box) ?? .zero })
        guard moved != content.position else { return }
        content.position = moved
        guard let image = LinkPreview.image(of: document, at: moved, size: content.size, zoom: content.zoom,
                                            scale: window.backingScaleFactor, box: box) else { return }
        preview.update(image, content: content)
    }

    /// A click on the preview: the page goes where the preview is (its top-left at the window's top), as a jump ⌘[
    /// can undo. In a split, this half becomes the current one first, as a click on a link would make it.
    func goToLinkPreview() {
        guard let content = linkPreview?.content, var target = content.document.page(at: content.position.page) else { return }
        var shown = target.shownSize(content.box), down = content.position.down
        if down >= shown.height, let next = content.document.page(at: content.position.page + 1) {   // in the gap
            target = next
            shown = next.shownSize(content.box)
            down = 0
        }
        // From the shown page's top-left back to page space (undoing the box's corner and the rotation).
        let point = NSPoint(x: min(content.position.left, shown.width), y: shown.height - min(down, shown.height))
            .applying(target.transform(for: content.box).inverted())
        window?.makeFirstResponder(self)
        endLinkPreview()
        recordingJump { go(to: PDFDestination(page: target, at: point)) }
    }

    /// A rect in this view with y going up (the layout's way), from a flipped view's or back again.
    private func upright(_ rect: NSRect) -> NSRect {
        guard isFlipped else { return rect }
        return NSRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }
}
