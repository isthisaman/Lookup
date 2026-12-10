import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for page colours: themes (built in and the owner's own) drawn on a page with known colours, the
// name rule, the ⇧⌘D order, saving, and leaving figures as they are.
launchStart = CFAbsoluteTimeGetCurrent()
setvbuf(stdout, nil, _IONBF, 0)   // print as it goes (a crash would otherwise lose the lines before it)

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()
typealias Pixel = (r: Int, g: Int, b: Int)
func near(_ a: Pixel, _ b: Pixel, _ slack: Int = 3) -> Bool {
    abs(a.r - b.r) <= slack && abs(a.g - b.g) <= slack && abs(a.b - b.b) <= slack
}
func bytes(_ color: ThemeColor) -> Pixel { (Int((color.r * 255).rounded()), Int((color.g * 255).rounded()), Int((color.b * 255).rounded())) }
/// The raw sRGB bytes of an opaque image at pixel (x, y from the top), straight from its data (no colour conversion).
func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> Pixel {
    let data = image.dataProvider!.data! as Data
    let at = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
    return (Int(data[at]), Int(data[at + 1]), Int(data[at + 2]))
}

// A 400×300 page: white, with black, red, mid-grey and blue squares (page space, y up).
let squares: [(String, NSColor, NSRect)] = [
    ("black", .black, NSRect(x: 20, y: 200, width: 60, height: 60)),
    ("red", NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), NSRect(x: 120, y: 200, width: 60, height: 60)),
    ("grey", NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), NSRect(x: 220, y: 200, width: 60, height: 60)),
    ("blue", NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), NSRect(x: 320, y: 200, width: 60, height: 60)),
]
let picture = NSImage(size: NSSize(width: 400, height: 300), flipped: false) { rect in
    NSColor.white.setFill(); rect.fill()
    for (_, color, square) in squares { color.setFill(); square.fill() }
    return true
}
func middle(_ name: String) -> NSPoint { let r = squares.first { $0.0 == name }!.2; return NSPoint(x: r.midX, y: r.midY) }
let paperSpot = NSPoint(x: 200, y: 100)

MainActor.assumeIsolated {
    // A PDF of it, opened the way Lookup opens one: its pages come back as ThemedPage.
    let file = URL(fileURLWithPath: outDir).appendingPathComponent("colours.pdf")
    let made = PDFDocument()
    made.insert(PDFPage(image: picture)!, at: 0)
    made.write(to: file)
    let document = PDFDocument(url: file)!
    document.delegate = ThemedPages.shared
    check("a PDF opened with the delegate has ThemedPage pages", document.page(at: 0) is ThemedPage)
    let page = document.page(at: 0)!, box = page.bounds(for: .cropBox)

    /// The page drawn in `theme` at 1 pixel per point; the colour at a page point.
    func drawn(_ theme: PageTheme, figures: Bool = false, page: PDFPage = page) -> (NSPoint) -> Pixel {
        PageColors.use(PageColorsChoice(theme: theme, leavesFigures: figures))
        let box = page.bounds(for: .cropBox)
        let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: box.size))
        page.draw(with: .cropBox, to: context)
        let image = context.makeImage()!
        return { point in pixel(image, Int(point.x - box.minX), Int(box.maxY - point.y) - 1) }
    }

    let normal = drawn(.normal), plainRed = normal(middle("red"))
    check("Normal: as the page is", near(normal(paperSpot), (255, 255, 255)) && near(normal(middle("black")), (0, 0, 0))
          && plainRed.r > 200 && plainRed.g < 60 && plainRed.b < 60, "\(normal(paperSpot)) \(plainRed)")

    for theme in [PageTheme.sepia, .dark,
                  PageTheme.custom(name: "Yellow and blue", paper: ThemeColor(r: 1, g: 0.9, b: 0), ink: ThemeColor(r: 0, g: 0, b: 0.8)),
                  PageTheme.custom(name: "Amber night", paper: ThemeColor(r: 0.05, g: 0.1, b: 0.25), ink: ThemeColor(r: 1, g: 0.75, b: 0.3))] {
        let at = drawn(theme), paper = bytes(theme.paper), ink = bytes(theme.ink)
        check("\(theme.name): white paper becomes the paper colour", near(at(paperSpot), paper), "\(at(paperSpot)) vs \(paper)")
        check("\(theme.name): black text becomes the text colour", near(at(middle("black")), ink), "\(at(middle("black"))) vs \(ink)")
        let halfway = ((paper.r + ink.r) / 2, (paper.g + ink.g) / 2, (paper.b + ink.b) / 2)
        check("\(theme.name): grey lands halfway", near(at(middle("grey")), halfway, 4), "\(at(middle("grey"))) vs \(halfway)")
        let red = at(middle("red")), blue = at(middle("blue"))
        check("\(theme.name): red stays red", red.r > red.g + 40 && red.r > red.b + 40, "\(red)")
        check("\(theme.name): blue stays blue (the strongest channel; a tinted theme tints it)", blue.b > blue.r + 25 && blue.b > blue.g + 25,
              "\(blue)")
    }
    let darkBlue = drawn(.dark)(middle("blue"))
    check("Dark: blue stays blue (not the yellow a plain invert gives)", darkBlue.b > darkBlue.r + 40 && darkBlue.b > darkBlue.g + 20,
          "\(darkBlue)")

    // A link preview (drawn the same way) follows.
    PageColors.use(PageColorsChoice(theme: .dark, leavesFigures: false))
    let strip = LinkPreview.image(of: document, at: LinkPreviewPosition(page: 0, down: 150, left: 150), size: NSSize(width: 100, height: 50),
                                  zoom: 1, scale: 1, box: .cropBox)
    check("link previews follow", strip.map { near(pixel($0, 2, 2), bytes(PageTheme.dark.paper)) } == true)

    // Figures: a page with a small picture (an image object) and text; a page that is one picture (a scanned page).
    let figureFile = URL(fileURLWithPath: outDir).appendingPathComponent("figure.pdf")
    var media = CGRect(x: 0, y: 0, width: 400, height: 300)
    let pdf = CGContext(figureFile as CFURL, mediaBox: &media, nil)!
    let red = CGContext(data: nil, width: 20, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    red.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); red.fill(CGRect(x: 0, y: 0, width: 20, height: 16))
    pdf.beginPDFPage(nil)
    pdf.setFillColor(.black); pdf.fill(CGRect(x: 20, y: 20, width: 40, height: 40))   // "text", drawn into the page
    pdf.draw(red.makeImage()!, in: CGRect(x: 150, y: 100, width: 100, height: 80))   // the figure
    pdf.endPDFPage()
    pdf.beginPDFPage(nil)
    pdf.draw(red.makeImage()!, in: CGRect(x: 0, y: 0, width: 400, height: 300))       // a scanned page: one big picture
    pdf.endPDFPage()
    pdf.closePDF()
    let figures = PDFDocument(url: figureFile)!
    figures.delegate = ThemedPages.shared
    let withFigure = figures.page(at: 0) as! ThemedPage, scanned = figures.page(at: 1) as! ThemedPage
    let found = withFigure.figureRects(for: .cropBox)
    check("a picture on the page is found where it's drawn", found.count == 1
          && found.first.map { abs($0.minX - 150) < 0.5 && abs($0.minY - 100) < 0.5 && abs($0.width - 100) < 0.5 && abs($0.height - 80) < 0.5 } == true,
          "\(found)")
    check("a picture covering the whole page isn't a figure (a scanned page)", scanned.figureRects(for: .cropBox).isEmpty)
    let kept = drawn(.dark, figures: true, page: withFigure)
    check("dark, figures left alone: the picture keeps its colour", near(kept(NSPoint(x: 200, y: 140)), (255, 0, 0), 4),
          "\(kept(NSPoint(x: 200, y: 140)))")
    check("…the text around it is still recoloured", near(kept(NSPoint(x: 40, y: 40)), bytes(PageTheme.dark.ink))
          && near(kept(NSPoint(x: 300, y: 250)), bytes(PageTheme.dark.paper)), "\(kept(NSPoint(x: 40, y: 40))) \(kept(NSPoint(x: 300, y: 250)))")
    let notKept = drawn(.dark, figures: false, page: withFigure)(NSPoint(x: 200, y: 140))
    check("…while without it the picture is recoloured too (lighter red)", !near(notKept, (255, 0, 0), 4) && notKept.r > notKept.g, "\(notKept)")
    let scannedDark = drawn(.dark, figures: true, page: scanned)(NSPoint(x: 200, y: 150))
    check("a scanned page is recoloured even with figures left alone", !near(scannedDark, (255, 0, 0), 4), "\(scannedDark)")
    PageColors.use(PageColorsChoice(theme: .normal, leavesFigures: false))
}

// Names: required, no two alike (ignoring capitals and spaces at the ends); a theme may keep its own name.
let mine = PageTheme.custom(name: "Night", paper: .black, ink: .white)
let all = PageTheme.builtIn + [mine]
check("names: an empty one is refused", PageTheme.nameProblem("", among: all) == "A theme needs a name.")
check("names: spaces only are refused", PageTheme.nameProblem("   ", among: all) == "A theme needs a name.")
check("names: a built-in theme's name is taken", PageTheme.nameProblem(" dark ", among: all) == "There’s already a theme called “Dark”.",
      PageTheme.nameProblem(" dark ", among: all) ?? "fine")
check("names: one of yours is taken too", PageTheme.nameProblem("NIGHT", among: all) != nil)
check("names: a new one is fine", PageTheme.nameProblem("Paper", among: all) == nil)
check("names: editing a theme, its own name is fine", PageTheme.nameProblem("night", among: all, editing: mine.id) == nil)
check("names: …but not another's", PageTheme.nameProblem("Sepia", among: all, editing: mine.id) != nil)
check("a new theme's name loses its outer spaces; it isn't built in",
      PageTheme.custom(name: "  Paper  ", paper: .white, ink: .black).name == "Paper" && !mine.isBuiltIn)

// ⇧⌘D: Normal → Sepia → Dark → yours → Normal.
check("next: Normal → Sepia → Dark → yours → Normal", PageTheme.normal.next(in: all).id == "sepia" && PageTheme.sepia.next(in: all).id == "dark"
      && PageTheme.dark.next(in: all).id == mine.id && mine.next(in: all).id == "normal")

// Saving: themes and the choice round-trip; a deleted theme's choice falls back to Normal.
let defaults = UserDefaults(suiteName: "local.lookup.check.page-colors")!
defaults.removePersistentDomain(forName: "local.lookup.check.page-colors")
defaults.set(try! JSONEncoder().encode([mine]), forKey: PageThemeStorage.themesKey)
defaults.set(mine.id, forKey: PageThemeStorage.choiceKey)
defaults.set(true, forKey: PageThemeStorage.figuresKey)
check("saved: themes come back as they were", PageThemeStorage.customThemes(in: defaults) == [mine])
check("saved: the choice (and figures) come back", PageThemeStorage.choice(in: defaults) == PageColorsChoice(theme: mine, leavesFigures: true))
defaults.set("sepia", forKey: PageThemeStorage.choiceKey)
check("saved: a choice made before custom themes (\"sepia\") still loads", PageThemeStorage.choice(in: defaults).theme == .sepia)
defaults.set(try! JSONEncoder().encode([PageTheme]()), forKey: PageThemeStorage.themesKey)
defaults.set(mine.id, forKey: PageThemeStorage.choiceKey)
check("saved: a deleted theme's choice is Normal", PageThemeStorage.choice(in: defaults).theme == .normal)
defaults.removePersistentDomain(forName: "local.lookup.check.page-colors")

// Read from other threads (PDFKit draws pages there) while it's changed on this one.
let group = DispatchGroup()
for _ in 0..<8 {
    group.enter()
    DispatchQueue.global().async {
        for _ in 0..<2000 { _ = PageColors.current }
        group.leave()
    }
}
for i in 0..<2000 { PageColors.use(PageColorsChoice(theme: PageTheme.builtIn[i % 3], leavesFigures: i % 2 == 0)) }
group.wait()
PageColors.use(PageColorsChoice(theme: .normal, leavesFigures: false))
check("read from many threads while changing: no crash", PageColors.current.theme == .normal)

exit(failures == 0 ? 0 : 1)
