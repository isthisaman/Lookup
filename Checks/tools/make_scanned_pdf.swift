// Writes a small "scanned" test book: pages that are pictures of known text (no letters in them), plus the things a
// real scan can carry: two columns, a figure with a caption, a page turned 90°, a crop box away from 0,0, a page that
// has real text (mixed), handwriting-like text, a table of contents, page labels (i, ii, then 1…), one internal link
// and one Ink annotation. Written by hand (PDFKit's write(to:) drops outlines here; CoreGraphics can't write /Rotate).
// Usage: make_scanned_pdf out.pdf
import AppKit
import ImageIO

let out = URL(fileURLWithPath: CommandLine.arguments[1])

/// The texts the checks look for, page by page (index → lines), as drawn.
enum Book {
    static let title = ["Chapter One", "The quick brown fox jumps over the lazy dog.",
                        "Scanned pages hold pictures of text and no letters.", "See the figure on the next pages.",
                        "Magnetic fields bend the paths of moving charges."]
    static let left = ["Left column first line", "alpha bravo charlie", "delta echo foxtrot", "golf hotel india"]
    static let right = ["Right column first line", "juliet kilo lima", "mike november oscar", "papa quebec romeo"]
    static let caption = ["Figure 1. A test figure with a caption.", "The figure shows nothing in particular."]
    static let sideways = ["Sideways page reads upright", "Tables are often printed turned."]
    static let cropped = ["Cropped page with an offset box", "Its words must stay where they are."]
    static let real = ["This page has real text already.", "Its words are carried over as they are."]
    static let hand = ["handwritten notes about magnets", "curl of the field"]
    static func plain(_ n: Int) -> [String] { ["Page \(n) of the test book.", "Physics books are often scanned.", "Every word here is known."] }
}

// MARK: Pictures of text

struct Text { var string: String; var x: CGFloat; var y: CGFloat; var size: CGFloat = 14; var font = "Helvetica" }

/// A JPEG picture (grey) of `texts` (and `draw`) on a page of `size` points, at 2 pixels per point.
func picture(size: CGSize, texts: [Text], draw: ((CGContext) -> Void)? = nil) -> (jpeg: Data, width: Int, height: Int) {
    let scale: CGFloat = 2
    let w = Int(size.width * scale), h = Int(size.height * scale)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.scaleBy(x: scale, y: scale)
    ctx.setFillColor(gray: 0, alpha: 1)
    for t in texts {
        let font = CTFontCreateWithName(t.font as CFString, t.size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: t.string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        ctx.textPosition = CGPoint(x: t.x, y: t.y)
        CTLineDraw(line, ctx)
    }
    draw?(ctx)
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return (data as Data, w, h)
}

func lines(_ strings: [String], x: CGFloat = 72, top: CGFloat = 700, step: CGFloat = 22, size: CGFloat = 14, font: String = "Helvetica") -> [Text] {
    strings.enumerated().map { Text(string: $0.element, x: x, y: top - CGFloat($0.offset) * step, size: size, font: font) }
}

// MARK: Writing the PDF by hand

var objects: [Data?] = []
func reserve() -> Int { objects.append(nil); return objects.count }
func set(_ n: Int, _ s: String) { objects[n - 1] = Data(s.utf8) }
func set(_ n: Int, stream dictionary: String, _ data: Data) {
    var d = Data("<< \(dictionary) /Length \(data.count) >>\nstream\n".utf8)
    d.append(data)
    d.append(Data("\nendstream".utf8))
    objects[n - 1] = d
}

let catalog = reserve(), pagesRoot = reserve(), outlines = reserve(), font = reserve()
set(font, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")

struct Page { var media: CGRect; var crop: CGRect?; var rotate: Int; var content: Data; var image: (jpeg: Data, width: Int, height: Int)?; var annotations: [String] }
var pages: [Page] = []
let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
func imagePage(_ texts: [Text], media: CGRect = letter, crop: CGRect? = nil, rotate: Int = 0, draw: ((CGContext) -> Void)? = nil,
               annotations: [String] = []) -> Page {
    let area = crop ?? media
    let shown = rotate % 180 == 90 ? CGSize(width: area.height, height: area.width) : area.size
    let image = picture(size: shown, texts: texts, draw: draw)
    // The picture fills the page as shown; on a turned page it's drawn turned back in page space.
    let cm: String
    switch rotate {
    case 90: cm = "0 \(area.height) \(-area.width) 0 \(area.maxX) \(area.minY)"
    default: cm = "\(area.width) 0 0 \(area.height) \(area.minX) \(area.minY)"
    }
    return Page(media: media, crop: crop, rotate: rotate, content: Data("q \(cm) cm /Im0 Do Q".utf8), image: image, annotations: annotations)
}

// 0: title page, with a link over its fifth line, "Magnetic fields…" (to page 2) — the link's destination is filled in below.
pages.append(imagePage(lines([Book.title[0]], top: 700, size: 24) + lines(Array(Book.title.dropFirst()), top: 650),
                       annotations: ["LINK"]))
// 1: two columns on the same baselines.
pages.append(imagePage(lines(Book.left, x: 72) + lines(Book.right, x: 340)))
// 2: a figure (box and diagonals) with a caption under it, and an Ink annotation.
pages.append(imagePage(lines(Book.caption, top: 420), draw: { ctx in
    ctx.setStrokeColor(gray: 0, alpha: 1); ctx.setLineWidth(2)
    ctx.stroke(CGRect(x: 120, y: 460, width: 370, height: 260))
    ctx.move(to: CGPoint(x: 120, y: 460)); ctx.addLine(to: CGPoint(x: 490, y: 720))
    ctx.move(to: CGPoint(x: 120, y: 720)); ctx.addLine(to: CGPoint(x: 490, y: 460)); ctx.strokePath()
}, annotations: ["<< /Type /Annot /Subtype /Ink /Rect [100 100 320 160] /InkList [[100 120 200 150 320 110]] /C [1 0 0] /Border [0 0 2] >>"]))
// 3: turned 90° (reads upright as shown).
pages.append(imagePage(lines(Book.sideways, top: 500), rotate: 90))
// 4: a crop box away from 0,0.
pages.append(imagePage(lines(Book.cropped, x: 40, top: 600), crop: CGRect(x: 40, y: 60, width: 520, height: 680)))
// 5: real text (mixed PDF).
let realText = "BT /F1 14 Tf 72 700 Td (\(Book.real[0])) Tj 0 -22 Td (\(Book.real[1])) Tj ET"
pages.append(Page(media: letter, crop: nil, rotate: 0, content: Data(realText.utf8), image: nil, annotations: []))
// 6: handwriting-like.
pages.append(imagePage(lines(Book.hand, top: 680, step: 34, size: 22, font: "Noteworthy-Light")))
// 7–9: plain pages.
for n in 8...10 { pages.append(imagePage(lines(Book.plain(n)))) }

var pageNumbers: [Int] = []
for _ in pages { pageNumbers.append(reserve()) }
for (i, page) in pages.enumerated() {
    let contents = reserve()
    set(contents, stream: "", page.content)
    var resources = "/Font << /F1 \(font) 0 R >>"
    if let image = page.image {
        let im = reserve()
        set(im, stream: "/Type /XObject /Subtype /Image /Width \(image.width) /Height \(image.height) /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /DCTDecode", image.jpeg)
        resources += " /XObject << /Im0 \(im) 0 R >>"
    }
    var annots: [String] = []
    for a in page.annotations {
        let n = reserve()
        if a == "LINK" {
            set(n, "<< /Type /Annot /Subtype /Link /Rect [70 576 330 596] /Border [0 0 0] /Dest [\(pageNumbers[2]) 0 R /XYZ null null null] >>")
        } else { set(n, a) }
        annots.append("\(n) 0 R")
    }
    func box(_ r: CGRect) -> String { "[\(r.minX) \(r.minY) \(r.maxX) \(r.maxY)]" }
    var dict = "<< /Type /Page /Parent \(pagesRoot) 0 R /MediaBox \(box(page.media)) /Contents \(contents) 0 R /Resources << \(resources) >>"
    if let crop = page.crop { dict += " /CropBox \(box(crop))" }
    if page.rotate != 0 { dict += " /Rotate \(page.rotate)" }
    if !annots.isEmpty { dict += " /Annots [\(annots.joined(separator: " "))]" }
    set(pageNumbers[i], dict + " >>")
}
set(pagesRoot, "<< /Type /Pages /Kids [\(pageNumbers.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(pages.count) >>")

// Table of contents: three entries.
let entries = [("Chapter One", 0), ("Two Columns", 1), ("Sideways", 3)]
let items = entries.map { _ in reserve() }
for (k, (title, page)) in entries.enumerated() {
    var d = "<< /Title (\(title)) /Parent \(outlines) 0 R /Dest [\(pageNumbers[page]) 0 R /XYZ null null null]"
    if k > 0 { d += " /Prev \(items[k - 1]) 0 R" }
    if k + 1 < items.count { d += " /Next \(items[k + 1]) 0 R" }
    set(items[k], d + " >>")
}
set(outlines, "<< /Type /Outlines /First \(items.first!) 0 R /Last \(items.last!) 0 R /Count \(items.count) >>")
set(catalog, "<< /Type /Catalog /Pages \(pagesRoot) 0 R /Outlines \(outlines) 0 R /PageLabels << /Nums [0 << /S /r >> 2 << /S /D /St 1 >>] >> >>")

var pdf = Data("%PDF-1.7\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
var offsets: [Int] = []
for (i, object) in objects.enumerated() {
    offsets.append(pdf.count)
    pdf.append(Data("\(i + 1) 0 obj\n".utf8))
    pdf.append(object ?? Data("null".utf8))
    pdf.append(Data("\nendobj\n".utf8))
}
let xref = pdf.count
var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
for o in offsets { table += String(format: "%010d 00000 n \n", o) }
table += "trailer\n<< /Size \(objects.count + 1) /Root \(catalog) 0 R /ID [<5343414E4E4544544553540001> <5343414E4E4544544553540001>] >>\nstartxref\n\(xref)\n%%EOF\n"
pdf.append(Data(table.utf8))
try! pdf.write(to: out)
print("wrote \(pages.count) pages to \(out.path)")
