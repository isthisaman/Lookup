// Writes a plain test PDF with numbered pages of text. Usage: make_pdf out.pdf [pages, default 500]
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let pages = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 500 : 500
var box = CGRect(x: 0, y: 0, width: 612, height: 792)
let ctx = CGContext(out as CFURL, mediaBox: &box, nil)!
let body = String(repeating: "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. ", count: 40)
for i in 1...pages {
    ctx.beginPDFPage(nil)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    ("Page \(i)" as NSString).draw(at: NSPoint(x: 72, y: 700), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 32)])
    (body as NSString).draw(in: NSRect(x: 72, y: 72, width: 468, height: 600), withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
    ctx.endPDFPage()
}
ctx.closePDF()
print("wrote \(pages) pages to \(out.path)")
