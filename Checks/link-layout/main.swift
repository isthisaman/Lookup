import AppKit
import PDFKit

// Window-free checks for link previews: which part of the target page is drawn, and where the panel goes.
let launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}
func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }

typealias L = LinkPreviewLayout
let look = LinkPreviewLook.self
let page = NSRect(x: 0, y: 0, width: 612, height: 792)
let size = NSSize(width: look.maxSize.width - 2 * look.inset, height: look.maxSize.height - 2 * look.inset)   // the largest image

// What part of the page.
let r = L.region(target: NSPoint(x: 90, y: 600), pageBox: page, zoom: 1.5, size: size)
check("starts a little left of and above the target", close(r.minX, 90 - look.contextLeft) && close(r.maxY, 600 + look.contextAbove), "\(r)")
check("as big as the panel at the zoom", close(r.width, size.width / 1.5) && close(r.height, size.height / 1.5), "\(r.size)")
let z2 = L.region(target: NSPoint(x: 90, y: 600), pageBox: page, zoom: 2, size: size)
check("a bigger zoom shows less of the page", close(z2.width, size.width / 2) && close(z2.height, size.height / 2))
let right = L.region(target: NSPoint(x: 560, y: 600), pageBox: page, zoom: 1.5, size: size)
check("near the right edge: moved left to stay on the page", close(right.maxX, 612), "\(right)")
let top = L.region(target: NSPoint(x: 90, y: 790), pageBox: page, zoom: 1.5, size: size)
check("near the top: starts at the page's top", close(top.maxY, 792), "\(top)")
let bottom = L.region(target: NSPoint(x: 90, y: 20), pageBox: page, zoom: 1.5, size: size)
check("near the bottom: starts at the target, runs on past the page (the next page follows)",
      close(bottom.maxY, 20 + look.contextAbove) && bottom.minY < 0, "\(bottom)")
let unspecified = kPDFDestinationUnspecifiedValue
let fitWidth = L.region(target: NSPoint(x: unspecified, y: 500), pageBox: page, zoom: 1.5, size: size)
check("no x (a fit-width link): the page's left edge", close(fitWidth.minX, 0) && close(fitWidth.maxY, 510), "\(fitWidth)")
let pageOnly = L.region(target: NSPoint(x: unspecified, y: unspecified), pageBox: page, zoom: 1.5, size: size)
check("no point at all: the top of the page", close(pageOnly.minX, 0) && close(pageOnly.maxY, 792), "\(pageOnly)")
let small = NSRect(x: 0, y: 0, width: 300, height: 100)
let tiny = L.region(target: NSPoint(x: 10, y: 90), pageBox: small, zoom: 1, size: size)
check("a page smaller than the panel: all of it", tiny == small, "\(tiny)")
let offset = NSRect(x: 30, y: 40, width: 552, height: 712)   // a crop box that doesn't start at 0
let cropped = L.region(target: NSPoint(x: 35, y: 748), pageBox: offset, zoom: 1.5, size: size)
check("a crop box away from 0: stays inside it", cropped.minX >= 30 && cropped.maxY <= 752, "\(cropped)")

// Where the panel goes (y up).
let bounds = NSRect(x: 0, y: 0, width: 900, height: 800)
let content = size
let link = NSRect(x: 300, y: 400, width: 40, height: 14)
let above = L.frame(link: link, pointerX: 320, content: content, bounds: bounds)
check("above the link when there's room", above?.minY == link.maxY + look.gap && above?.height == look.maxSize.height, "\(String(describing: above))")
check("centred on the pointer", above.map { close($0.midX, 320) } == true, "\(String(describing: above))")
let nearTop = NSRect(x: 300, y: 650, width: 40, height: 14)
let below = L.frame(link: nearTop, pointerX: 320, content: content, bounds: bounds)
check("no room above: below the link", below?.maxY == nearTop.minY - look.gap && below?.height == look.maxSize.height, "\(String(describing: below))")
// 300pt tall, link at 140–154: 132pt free above, 126pt below, the panel wants 240.
let squeezed = L.frame(link: NSRect(x: 300, y: 140, width: 40, height: 14), pointerX: 320, content: content,
                       bounds: NSRect(x: 0, y: 0, width: 900, height: 300))
check("room on neither side: the roomier one (above), shorter",
      squeezed.map { $0.minY == 160 && $0.maxY == 300 - look.margin && $0.height == 132 } == true, "\(String(describing: squeezed))")
let squeezedLow = L.frame(link: NSRect(x: 300, y: 170, width: 40, height: 14), pointerX: 320, content: content,
                          bounds: NSRect(x: 0, y: 0, width: 900, height: 300))
check("room on neither side, more below: below, shorter",
      squeezedLow.map { $0.maxY == 164 && $0.minY == look.margin } == true, "\(String(describing: squeezedLow))")
check("too little room either way: no preview",
      L.frame(link: NSRect(x: 300, y: 40, width: 40, height: 14), pointerX: 320, content: content,
              bounds: NSRect(x: 0, y: 0, width: 900, height: 120)) == nil)
let leftEdge = L.frame(link: NSRect(x: 10, y: 300, width: 40, height: 14), pointerX: 20, content: content, bounds: bounds)
check("near the left edge: kept inside", leftEdge?.minX == look.margin, "\(String(describing: leftEdge))")
let rightEdge = L.frame(link: NSRect(x: 860, y: 300, width: 30, height: 14), pointerX: 880, content: content, bounds: bounds)
check("near the right edge: kept inside", rightEdge?.maxX == 900 - look.margin, "\(String(describing: rightEdge))")
let narrow = L.frame(link: link, pointerX: 200, content: content, bounds: NSRect(x: 0, y: 0, width: 400, height: 800))
check("a narrow view (a split half): as wide as it allows", narrow?.width == 400 - 2 * look.margin, "\(String(describing: narrow))")
let short = L.frame(link: link, pointerX: 320, content: NSSize(width: 300, height: 100), bounds: bounds)
check("a small image: a small panel", short?.width == 300 + 2 * look.inset && short?.height == 100 + 2 * look.inset, "\(String(describing: short))")

// Scrolling inside the preview (page points; the panel shows 400 × 160): across pages, kept in the document.
let gap = look.pageGap
let pages = [NSSize(width: 612, height: 792), NSSize(width: 612, height: 792), NSSize(width: 500, height: 700)]
func scroll(_ p: LinkPreviewPosition, right: CGFloat = 0, down: CGFloat, in sizes: [NSSize] = pages) -> LinkPreviewPosition {
    L.scrolled(p, right: right, down: down, view: NSSize(width: 400, height: 160), pageCount: sizes.count, pageSize: { sizes[$0] })
}
typealias P = LinkPreviewPosition
let p0 = P(page: 0, down: 100, left: 50)
check("down within a page", scroll(p0, down: 50) == P(page: 0, down: 150, left: 50))
check("into the gap after a page: still that page", scroll(p0, down: 695) == P(page: 0, down: 795, left: 50))
check("past the gap: the next page", scroll(p0, down: 700 + gap) == P(page: 1, down: 8, left: 50), "\(scroll(p0, down: 700 + gap))")
check("up past a page's top: the page before", scroll(P(page: 1, down: 20, left: 50), down: -30) == P(page: 0, down: 792 + gap - 10, left: 50))
check("not above the first page's top", scroll(p0, down: -500) == P(page: 0, down: 0, left: 50))
check("not past the last page's end", scroll(P(page: 2, down: 0, left: 0), down: 5000) == P(page: 2, down: 700 - 160, left: 0))
let shortEnd = [NSSize(width: 612, height: 792), NSSize(width: 612, height: 100)]
check("a last page shorter than the panel: starts on the page before, so the panel stays full",
      scroll(P(page: 1, down: 0, left: 0), down: 0, in: shortEnd) == P(page: 0, down: 792 + gap + 100 - 160, left: 0),
      "\(scroll(P(page: 1, down: 0, left: 0), down: 0, in: shortEnd))")
check("sideways: not past the left edge", scroll(p0, right: -100, down: 0).left == 0)
check("sideways: not past the right edge", scroll(p0, right: 1000, down: 0).left == 612 - 400)
check("a narrower page: kept within it", scroll(P(page: 2, down: 0, left: 200), down: 0).left == 100)

exit(failures == 0 ? 0 : 1)
