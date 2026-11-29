import AppKit
import PDFKit

// How a page draws its highlights and notes (`ThemedPage.draw`, on any thread): highlights multiplied over the page,
// so text stays dark on light paper; a free note as a small square with lines; a highlight's note as a pencil at its
// end. Sizes are in page points, so they follow the zoom. Rects are kept in page space and drawn where the page's
// own drawing puts them (`transform(for:)`: the box's corner at 0,0, turned).

extension ThemedPage {
    /// Page-space rects where this page's drawing puts them.
    func shownRects(_ rects: [CGRect], box: PDFDisplayBox) -> [CGRect] {
        let toShown = transform(for: box)
        return rects.map { $0.applying(toShown) }
    }

    func drawHighlights(_ marks: PageMarks, palette: HighlightPalette, box: PDFDisplayBox, in context: CGContext) {
        guard !marks.highlights.isEmpty else { return }
        context.saveGState()
        context.setBlendMode(.multiply)
        for mark in marks.highlights {
            context.setFillColor(palette.color(for: mark.color).cgColor)
            context.fill(shownRects(mark.rects, box: box))
        }
        context.restoreGState()
    }

    func drawNoteIcons(_ marks: PageMarks, palette: HighlightPalette, box: PDFDisplayBox, in context: CGContext) {
        for mark in marks.highlights {
            guard let pencil = mark.pencil, let rect = shownRects([pencil], box: box).first else { continue }
            Self.drawPencil(in: rect, color: palette.color(for: mark.color), context: context)
        }
        for note in marks.notes {
            guard let rect = shownRects([note.rect], box: box).first else { continue }
            Self.drawNote(in: rect, color: palette.color(for: note.color), context: context)
        }
    }

    /// A free note: a rounded square in its colour, a darker edge, three lines of "text".
    nonisolated static func drawNote(in rect: CGRect, color: ThemeColor, context: CGContext) {
        let edge = darker(color)
        let size = min(rect.width, rect.height)
        let shape = CGPath(roundedRect: rect.insetBy(dx: size * 0.04, dy: size * 0.04), cornerWidth: size * 0.18,
                           cornerHeight: size * 0.18, transform: nil)
        context.saveGState()
        context.addPath(shape)
        context.setFillColor(color.cgColor)
        context.fillPath()
        context.addPath(shape)
        context.setStrokeColor(edge)
        context.setLineWidth(max(0.6, size * 0.07))
        context.strokePath()
        context.setStrokeColor(edge)
        context.setLineWidth(max(0.5, size * 0.07))
        context.setLineCap(.round)
        for (index, fraction) in [0.70, 0.50, 0.30].enumerated() {   // top to bottom (y goes up); the last one short
            let y = rect.minY + rect.height * fraction
            let inset = size * (index == 2 ? 0.40 : 0.24)
            context.move(to: CGPoint(x: rect.minX + size * 0.24, y: y))
            context.addLine(to: CGPoint(x: rect.maxX - inset, y: y))
        }
        context.strokePath()
        context.restoreGState()
    }

    /// A highlight's note: a small square in a deeper shade of its colour with a pencil drawn in it.
    nonisolated static func drawPencil(in rect: CGRect, color: ThemeColor, context: CGContext) {
        let size = min(rect.width, rect.height)
        let ink = darker(color)
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: size * 0.22, cornerHeight: size * 0.22, transform: nil))
        context.setFillColor(color.cgColor)
        context.fillPath()
        // The pencil: a slanted bar from bottom left to top right, a point at the bottom left.
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: .pi / 4)
        let length = size * 0.78, thickness = size * 0.2
        let body = CGRect(x: -length / 2 + thickness, y: -thickness / 2, width: length - thickness, height: thickness)
        context.setFillColor(ink)
        context.fill(body)
        context.move(to: CGPoint(x: -length / 2, y: 0))
        context.addLine(to: CGPoint(x: body.minX, y: -thickness / 2))
        context.addLine(to: CGPoint(x: body.minX, y: thickness / 2))
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }

    nonisolated static func darker(_ color: ThemeColor) -> CGColor {
        CGColor(srgbRed: color.r * 0.45, green: color.g * 0.45, blue: color.b * 0.45, alpha: 1)
    }
}
