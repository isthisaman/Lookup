import Foundation
import CoreGraphics
import CoreText

/// Writes the text copy of a scanned book: one page per original page, the same boxes, holding only invisible text
/// (PDFKit reads it as the page's text; the scan itself stays in the original and is drawn underneath). Thread-safe:
/// it runs in the reading helper.
enum OCRWriter {
    /// What the copy's page must match in the original.
    struct PageGeometry: Codable, Equatable, Sendable {
        var mediaBox: CGRect
        var cropBox: CGRect
        var rotation: Int
    }

    enum WriteError: Error { case cannotCreate(URL) }

    /// Writes `pages` (in page order; nil = a page with no text) to `url`.
    nonisolated static func write(geometry: [PageGeometry], text: [OCRPageText?], to url: URL) throws {
        var first = geometry.first?.mediaBox ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &first, nil) else { throw WriteError.cannotCreate(url) }
        let font = CTFontCreateWithName("Helvetica" as CFString, 1, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        for (index, page) in geometry.enumerated() {
            let info = [kCGPDFContextMediaBox: data(page.mediaBox), kCGPDFContextCropBox: data(page.cropBox)] as CFDictionary
            context.beginPDFPage(info)
            if let lines = text.indices.contains(index) ? text[index]?.lines : nil, !lines.isEmpty {
                context.saveGState()
                // Lay the words out in the page as shown (upright), drawn through the shown-to-page transform, so the
                // text of a turned page reads the right way once the copy's page gets the original's rotation.
                let toShown = OCRLayout.pageToShown(box: page.cropBox, rotation: page.rotation)
                context.concatenate(toShown.inverted())
                context.setTextDrawingMode(.invisible)
                for line in lines { draw(line, toShown: toShown, font: font, ascent: ascent, descent: descent, in: context) }
                context.restoreGState()
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    private nonisolated static func draw(_ line: OCRLine, toShown: CGAffineTransform, font: CTFont, ascent: CGFloat,
                                         descent: CGFloat, in context: CGContext) {
        let boxes = line.words.map { $0.box.applying(toShown) }
        let lineBox = boxes.reduce(CGRect.null) { $0.union($1) }
        guard !lineBox.isNull else { return }
        for (i, word) in line.words.enumerated() {
            let text = OCRLayout.plainLetters(word.text)
            guard !text.isEmpty else { continue }
            let box = boxes[i]
            let widthAtOne = width(of: text, font: font)
            let place = OCRLayout.placement(widthAtOnePoint: widthAtOne, box: box, lineBottom: lineBox.minY,
                                            lineHeight: lineBox.height, ascent: ascent, descent: descent)
            show(text, size: place.size, verticalScale: place.verticalScale, at: place.origin, font: font, in: context)
            // An explicit space over the gap to the next word, so PDFKit puts exactly one space there.
            if i + 1 < line.words.count {
                let gap = max(0.5, boxes[i + 1].minX - box.maxX)
                let spaceSize = gap / max(width(of: " ", font: font), 0.001)
                show(" ", size: spaceSize, verticalScale: place.size * place.verticalScale / max(spaceSize, 0.001),
                     at: CGPoint(x: box.maxX, y: place.origin.y), font: font, in: context)
            }
        }
    }

    private nonisolated static func show(_ text: String, size: CGFloat, verticalScale: CGFloat, at origin: CGPoint,
                                         font: CTFont, in context: CGContext) {
        let sized = CTFontCreateCopyWithAttributes(font, size, nil, nil)
        let line = CTLineCreateWithAttributedString(attributed(text, font: sized))
        context.textMatrix = CGAffineTransform(scaleX: 1, y: verticalScale)
        context.textPosition = origin
        CTLineDraw(line, context)
    }

    private nonisolated static func width(of text: String, font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(text, font: font)), nil, nil, nil))
    }

    private nonisolated static func attributed(_ text: String, font: CTFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTLigatureAttributeName as String): 0,
            NSAttributedString.Key(kCTKernAttributeName as String): 0])
    }

    private nonisolated static func data(_ rect: CGRect) -> CFData {
        var rect = rect
        return Data(bytes: &rect, count: MemoryLayout<CGRect>.size) as CFData
    }
}
