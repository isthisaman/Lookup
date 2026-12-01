import Accelerate
import AppKit
import PDFKit
import os

// Page colours: a theme says what white paper and black text become (everything between in proportion). Normal, Sepia
// and Dark are built in; the owner can make, edit and delete their own (Settings ▸ General, View ▸ Page Colours).
// Every PDF Lookup opens makes its pages `ThemedPage`s, which recolour themselves as they're drawn, so the reader, link
// previews and anything else that draws a page all follow. PDFKit draws page tiles on background threads, so the
// choice is kept where any thread can read it (`PageColors.current`).

/// A colour as a theme keeps it: sRGB, 0…1 per channel.
struct ThemeColor: Codable, Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        (self.r, self.g, self.b) = (min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1))
    }

    init(hex: UInt32) {
        self.init(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255, b: Double(hex & 0xFF) / 255)
    }

    /// From a colour well's colour (any colour space), in sRGB.
    init(_ color: NSColor) {
        let srgb = color.usingColorSpace(.sRGB) ?? .black
        self.init(r: Double(srgb.redComponent), g: Double(srgb.greenComponent), b: Double(srgb.blueComponent))
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    static let white = ThemeColor(r: 1, g: 1, b: 1)
    static let black = ThemeColor(r: 0, g: 0, b: 0)
}

/// A page-colour theme: what white paper and black text become. Every pixel's lightness is mapped between the two
/// (a mid grey lands halfway) and its own colourfulness is kept, so a red link stays red on any paper.
struct PageTheme: Codable, Equatable, Sendable {
    /// "normal", "sepia", "dark", or a made-up one for the owner's own themes (kept when renamed).
    var id: String
    var name: String
    var paper: ThemeColor
    var ink: ThemeColor

    static let normal = PageTheme(id: "normal", name: "Normal", paper: .white, ink: .black)
    static let sepia = PageTheme(id: "sepia", name: "Sepia", paper: ThemeColor(hex: 0xF4ECD8), ink: ThemeColor(hex: 0x5B4636))
    static let dark = PageTheme(id: "dark", name: "Dark", paper: ThemeColor(hex: 0x1E1E1E), ink: ThemeColor(hex: 0xDCDCDC))
    static let builtIn = [normal, sepia, dark]

    var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }
    var recolours: Bool { id != Self.normal.id }

    /// One of the owner's own, named `name` (spaces at the ends dropped).
    static func custom(name: String, paper: ThemeColor, ink: ThemeColor) -> PageTheme {
        PageTheme(id: UUID().uuidString, name: name.trimmingCharacters(in: .whitespacesAndNewlines), paper: paper, ink: ink)
    }

    /// What's wrong with `name` for a theme, or nil: every theme needs a name, and no two may share one (ignoring
    /// capitals and spaces at the ends). `editing` is the theme being renamed: its own name is fine.
    static func nameProblem(_ name: String, among themes: [PageTheme], editing id: String? = nil) -> String? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if wanted.isEmpty { return "A theme needs a name." }
        if let other = themes.first(where: { theme in
            theme.id != id && theme.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(wanted) == .orderedSame
        }) {
            return "There’s already a theme called “\(other.name)”."
        }
        return nil
    }

    /// The theme after this one in `themes` (wrapping round), for ⇧⌘D.
    func next(in themes: [PageTheme]) -> PageTheme {
        guard let index = themes.firstIndex(where: { $0.id == id }) else { return themes.first ?? .normal }
        return themes[(index + 1) % themes.count]
    }
}

/// What pages are drawn in: the theme, and whether figures and images are left as they are.
struct PageColorsChoice: Equatable, Sendable {
    var theme: PageTheme
    var leavesFigures: Bool
}

/// Where themes and the choice are kept in UserDefaults, read from any thread.
enum PageThemeStorage {
    nonisolated static let themesKey = "pageThemes", choiceKey = "pageColors", figuresKey = "pageColorsLeaveFigures"

    /// The owner's own themes, in the order they were made.
    nonisolated static func customThemes(in defaults: UserDefaults) -> [PageTheme] {
        guard let data = defaults.data(forKey: themesKey) else { return [] }
        return (try? JSONDecoder().decode([PageTheme].self, from: data)) ?? []
    }

    /// What's chosen now (a theme that's gone means Normal).
    nonisolated static func choice(in defaults: UserDefaults) -> PageColorsChoice {
        let id = defaults.string(forKey: choiceKey) ?? PageTheme.normal.id
        let theme = (PageTheme.builtIn + customThemes(in: defaults)).first { $0.id == id } ?? .normal
        return PageColorsChoice(theme: theme, leavesFigures: defaults.bool(forKey: figuresKey))
    }
}

enum PageColors {
    /// What pages are drawn in now. Read from any thread; follows Preferences (`Preferences.changed()` sets it).
    nonisolated static var current: PageColorsChoice { store.withLock { $0 } }

    nonisolated static func use(_ choice: PageColorsChoice) { store.withLock { $0 = choice } }

    private static let store = OSAllocatedUnfairLock(initialState: PageThemeStorage.choice(in: .standard))
}

/// A PDF page that recolours itself as it's drawn, in the theme in use.
final class ThemedPage: PDFPage {
    // PDFKit makes these pages itself, past Swift's initialisers, so this class keeps no stored properties of its
    // own: per-page data hangs off the page as an associated object (a stored property read as zeroes and crashed).

    /// How many times pages have been drawn so far (checks see a colour change redraw the page on screen).
    nonisolated static var drawCount: Int { draws.withLock { $0 } }
    private static let draws = OSAllocatedUnfairLock(initialState: 0)

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        Self.draws.withLock { $0 += 1 }
        let choice = PageColors.current
        let marks = self.marks
        let palette = HighlightColors.current
        // Highlights that take on the page colours are drawn before the recolouring, so they're recoloured with it.
        let marksInside = marks != nil && palette.followsPageColors
        guard choice.theme.recolours, ThemedPage.drawRecoloured(in: context, as: choice.theme, { inner in
            self.drawContent(box, in: inner)
            if marksInside, let marks { self.drawHighlights(marks, palette: palette, box: box, in: inner) }
        }) else {
            drawContent(box, in: context)
            if let marks {
                drawHighlights(marks, palette: palette, box: box, in: context)
                drawNoteIcons(marks, palette: palette, box: box, in: context)
            }
            return
        }
        if choice.leavesFigures {
            let figures = figureRects(for: box)
            if !figures.isEmpty {
                // Figures as they are, on white: drawn again inside them.
                drawPlain(in: figures, box: box, context: context) {
                    if marksInside, let marks { drawHighlights(marks, palette: palette, box: box, in: context) }
                }
            }
        }
        guard let marks else { return }
        if !palette.followsPageColors {
            // Highlights in their own colours, like a marker on the printed page: the page as it is (on white)
            // inside them, then the colour over it.
            let rects = shownRects(marks.highlights.flatMap(\.rects), box: box)
            if !rects.isEmpty {
                drawPlain(in: rects, box: box, context: context)
                drawHighlights(marks, palette: palette, box: box, in: context)
            }
        }
        drawNoteIcons(marks, palette: palette, box: box, in: context)
    }

    /// The page as it is, on white, inside `rects` only (over the recoloured page: figures left alone, highlights in
    /// their own colours), with `extra` drawn there too.
    private func drawPlain(in rects: [CGRect], box: PDFDisplayBox, context: CGContext, extra: () -> Void = {}) {
        context.saveGState()
        context.clip(to: rects)
        context.setFillColor(.white)
        context.fill(rects)
        drawContent(box, in: context)
        extra()
        context.restoreGState()
    }

    /// The page itself. A scanned book's text copy draws the original's scan first, underneath its invisible text
    /// and its annotations (copied from the original); PDFKit's own drawing paints no background, so the scan shows.
    /// Drawing the original's CoreGraphics page this way matched PDFKit's drawing of it pixel for pixel.
    private func drawContent(_ box: PDFDisplayBox, in context: CGContext) {
        if let scan = ScanSources.original(under: self) {
            context.saveGState()
            context.concatenate(transform(for: box))
            context.clip(to: bounds(for: box))
            context.drawPDFPage(scan)
            context.restoreGState()
        }
        super.draw(with: box, to: context)
    }

    /// Draws `draw` into `context`'s clip, recoloured: first into a bitmap of the clip's size in device pixels (on
    /// white), whose pixels are then mapped (`recolourPixels`), then that picture into `context`. False (and nothing
    /// drawn) if there's nothing to draw into.
    nonisolated static func drawRecoloured(in context: CGContext, as theme: PageTheme, _ draw: (CGContext) -> Void) -> Bool {
        let clip = context.boundingBoxOfClipPath
        guard !clip.isNull, !clip.isInfinite, clip.width > 0, clip.height > 0 else { return false }
        let toDevice = context.userSpaceToDeviceSpaceTransform
        let device = clip.applying(toDevice).integral
        guard device.width >= 1, device.height >= 1, device.width * device.height <= 100_000_000,
              let bitmap = CGContext(data: nil, width: Int(device.width), height: Int(device.height), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        bitmap.setFillColor(.white)
        bitmap.fill(CGRect(x: 0, y: 0, width: device.width, height: device.height))
        // The same drawing as in `context`, moved so the clip's corner is the bitmap's.
        bitmap.translateBy(x: -device.minX, y: -device.minY)
        bitmap.concatenate(toDevice)
        bitmap.clip(to: clip)
        draw(bitmap)
        recolourPixels(of: bitmap, as: theme)
        guard let picture = bitmap.makeImage() else { return false }
        context.saveGState()
        context.concatenate(toDevice.inverted())   // draw in device pixels, one to one
        context.interpolationQuality = .none
        context.draw(picture, in: device)
        context.restoreGState()
        return true
    }

    /// Maps every pixel of an 8-bit RGBA bitmap: its lightness Y (luma) from black…white to ink…paper, keeping its
    /// colourfulness (c − Y): out = ink + (paper − ink)·Y + (c − Y). A grey lands exactly on the theme's colours;
    /// a colour keeps its hue. That's one affine transform of (r, g, b), done by vImage.
    nonisolated static func recolourPixels(of bitmap: CGContext, as theme: PageTheme) {
        guard let data = bitmap.data else { return }
        let luma = [0.2126, 0.7152, 0.0722]
        let paper = [theme.paper.r, theme.paper.g, theme.paper.b], ink = [theme.ink.r, theme.ink.g, theme.ink.b]
        let divisor: Int32 = 4096
        // out[j] = Σ_i in[i]·matrix[i*4 + j] + bias[j], over divisor; channels in memory order R, G, B, A.
        var matrix = [Int16](repeating: 0, count: 16)
        for i in 0..<3 {
            for j in 0..<3 {
                let weight = (i == j ? 1 : 0) + (paper[j] - ink[j] - 1) * luma[i]
                matrix[i * 4 + j] = Int16((weight * Double(divisor)).rounded())
            }
        }
        matrix[15] = Int16(divisor)   // alpha as it is
        var bias = (0..<3).map { Int32((ink[$0] * 255 * Double(divisor)).rounded()) } + [0]
        var buffer = vImage_Buffer(data: data, height: vImagePixelCount(bitmap.height), width: vImagePixelCount(bitmap.width),
                                   rowBytes: bitmap.bytesPerRow)
        vImageMatrixMultiply_ARGB8888(&buffer, &buffer, &matrix, divisor, nil, &bias, vImage_Flags(kvImageNoFlags))
    }

    /// The page's pictures and embedded figures where `draw(with:to:)` draws them (the box's corner at 0,0, turned),
    /// without any that cover most of the page: that's a scanned page, recoloured like text.
    func figureRects(for box: PDFDisplayBox) -> [CGRect] {
        let found: [CGRect]
        if let known = objc_getAssociatedObject(self, Self.figuresKey) as? FigureRects {
            found = known.rects
        } else {   // two tiles of a page drawn at once may both look: harmless, the answer is the same
            found = pageRef.map(PageFigures.rects(on:)) ?? []
            objc_setAssociatedObject(self, Self.figuresKey, FigureRects(found), .OBJC_ASSOCIATION_RETAIN)
        }
        let shown = CGRect(origin: .zero, size: shownSize(box)), toShown = transform(for: box)
        return found.map { $0.applying(toShown) }.filter { rect in
            let inside = rect.intersection(shown)
            return !inside.isEmpty && inside.width * inside.height < PageFigures.wholePage * shown.width * shown.height
        }
    }

    private nonisolated(unsafe) static let figuresKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))

    private final class FigureRects: NSObject, @unchecked Sendable {
        let rects: [CGRect]
        init(_ rects: [CGRect]) { self.rects = rects }
    }
}

/// Finds a page's pictures and embedded figures by reading its drawing instructions: each "Do" draws an image (the unit
/// square, placed by the current transform) or a form, such as a graphic from \includegraphics (its /BBox, through its
/// /Matrix and the current transform). Figures drawn straight into the page (TikZ, old papers) aren't separate, so
/// they aren't found; neither are inline images.
enum PageFigures {
    /// A picture covering this much of the page or more is the page itself (a scanned book page).
    nonisolated static let wholePage: CGFloat = 0.8

    private final class Scan {
        var transforms: [CGAffineTransform] = [.identity]
        var rects: [CGRect] = []
        var xobjects: CGPDFDictionaryRef?
    }

    /// The rects in page space, in drawing order.
    nonisolated static func rects(on page: CGPDFPage) -> [CGRect] {
        let scan = Scan()
        var resources: CGPDFDictionaryRef?
        if let dictionary = page.dictionary, CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources {
            var xobjects: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects) { scan.xobjects = xobjects }
        }
        guard scan.xobjects != nil, let table = CGPDFOperatorTableCreate() else { return [] }
        defer { CGPDFOperatorTableRelease(table) }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let scan = Unmanaged<Scan>.fromOpaque(info!).takeUnretainedValue()
            scan.transforms.append(scan.transforms.last!)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let scan = Unmanaged<Scan>.fromOpaque(info!).takeUnretainedValue()
            if scan.transforms.count > 1 { scan.transforms.removeLast() }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            let scan = Unmanaged<Scan>.fromOpaque(info!).takeUnretainedValue()
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() { CGPDFScannerPopNumber(scanner, &v[i]) }
            let matrix = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            scan.transforms[scan.transforms.count - 1] = matrix.concatenating(scan.transforms.last!)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            let scan = Unmanaged<Scan>.fromOpaque(info!).takeUnretainedValue()
            var name: UnsafePointer<CChar>?
            var stream: CGPDFStreamRef?
            guard CGPDFScannerPopName(scanner, &name), let name, let xobjects = scan.xobjects,
                  CGPDFDictionaryGetStream(xobjects, name, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream) else { return }
            let transform = scan.transforms.last!
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                scan.rects.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform))
            case "Form":
                var box: CGPDFArrayRef?
                guard CGPDFDictionaryGetArray(dictionary, "BBox", &box), let box, CGPDFArrayGetCount(box) == 4 else { return }
                let b = PageFigures.numbers(box)
                var matrix = CGAffineTransform.identity
                var entries: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dictionary, "Matrix", &entries), let entries, CGPDFArrayGetCount(entries) == 6 {
                    let m = PageFigures.numbers(entries)
                    matrix = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5])
                }
                scan.rects.append(CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1])
                    .standardized.applying(matrix.concatenating(transform)))
            default:
                break
            }
        }
        let content = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(content) }
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(scan).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        CGPDFScannerScan(scanner)
        return scan.rects
    }

    private nonisolated static func numbers(_ array: CGPDFArrayRef) -> [CGFloat] {
        (0..<CGPDFArrayGetCount(array)).map { index in
            var value: CGPDFReal = 0
            CGPDFArrayGetNumber(array, index, &value)
            return value
        }
    }
}

/// Makes a document's pages `ThemedPage`s. Set as a document's delegate right after opening it (its pages are made
/// when first asked for).
final class ThemedPages: NSObject, PDFDocumentDelegate {
    @MainActor static let shared = ThemedPages()

    func classForPage() -> AnyClass { ThemedPage.self }
}
