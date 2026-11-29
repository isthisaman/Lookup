import Foundation
import CoreGraphics

// Reading the text of scanned books (OCR), the pure parts: what a page's recognised text is, the order it's read in,
// and where the invisible text that holds it goes. Plans/ocr.md has the whole design.

/// One recognised word and its box in page space (the page's own coordinates, before its rotation).
struct OCRWord: Codable, Equatable, Sendable {
    var text: String
    var box: CGRect

    nonisolated init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }

    // Saved as [text, x, y, width, height], rounded to 1/100 pt: about a third of the default form.
    nonisolated init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        text = try container.decode(String.self)
        let x = try container.decode(Double.self), y = try container.decode(Double.self)
        let w = try container.decode(Double.self), h = try container.decode(Double.self)
        box = CGRect(x: x, y: y, width: w, height: h)
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(text)
        for value in [box.minX, box.minY, box.width, box.height] { try container.encode((Double(value) * 100).rounded() / 100) }
    }
}

/// A line of words, left to right as read.
struct OCRLine: Codable, Equatable, Sendable {
    var words: [OCRWord]
    var box: CGRect { words.reduce(CGRect.null) { $0.union($1.box) } }
}

/// One page's text, lines in reading order. `source` says where it came from.
struct OCRPageText: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case recognised   // read from the page's picture
        case own          // the page already had text: its own words, carried over
        case none         // nothing found
    }
    var page: Int
    var source: Source
    var lines: [OCRLine]
}

enum OCRLayout {
    /// Pages with fewer letters than this are read from their picture; others keep their own text.
    nonisolated static let minimumLetters = 20

    // MARK: Turned pages

    /// Page space (the box's own coordinates) to the page as shown (rotation applied, origin at the shown page's
    /// bottom left, y up), in points. `rotation` is the page's, clockwise, a multiple of 90.
    nonisolated static func pageToShown(box: CGRect, rotation: Int) -> CGAffineTransform {
        switch ((rotation % 360) + 360) % 360 {
        case 90:  // the page's left edge becomes the top
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: -box.minY, ty: box.maxX)
        case 180:
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: box.maxX, ty: box.maxY)
        case 270:
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.maxY, ty: -box.minX)
        default:
            return CGAffineTransform(translationX: -box.minX, y: -box.minY)
        }
    }

    /// The size of the page as shown.
    nonisolated static func shownSize(box: CGRect, rotation: Int) -> CGSize {
        ((rotation % 180) + 180) % 180 == 90 ? CGSize(width: box.height, height: box.width) : box.size
    }

    // MARK: Lines

    /// Vision can run one line across a narrow gap between columns. Splits a line wherever the space between two
    /// words is wider than `gapInLineHeights` times the line's height.
    nonisolated static func splitAtGaps(_ line: OCRLine, gapInLineHeights: CGFloat = 1.5) -> [OCRLine] {
        let words = line.words.sorted { $0.box.minX < $1.box.minX }
        guard words.count > 1 else { return [OCRLine(words: words)] }
        let height = words.map(\.box.height).max() ?? 0
        var lines: [OCRLine] = []
        var current: [OCRWord] = [words[0]]
        for word in words.dropFirst() {
            if word.box.minX - (current.last?.box.maxX ?? word.box.minX) > gapInLineHeights * height {
                lines.append(OCRLine(words: current))
                current = []
            }
            current.append(word)
        }
        lines.append(OCRLine(words: current))
        return lines
    }

    // MARK: Reading order

    /// Lines in reading order: the page is cut into blocks at its widest empty bands — between columns (left before
    /// right) or across the page (top before bottom) —, again inside each block, until a block has no band left;
    /// then its lines go top to bottom. A gap between columns must be at least a line's height wide, so the space
    /// between words never counts as one.
    nonisolated static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        let heights = lines.map(\.box.height).sorted()
        let typical = heights.isEmpty ? 10 : max(heights[heights.count / 2], 1)
        return cut(lines, typical: typical, depth: 0)
    }

    private nonisolated static func cut(_ lines: [OCRLine], typical: CGFloat, depth: Int) -> [OCRLine] {
        guard lines.count > 1, depth < 64 else { return topToBottom(lines) }
        let across = widestGap(lines.map { ($0.box.minY, $0.box.maxY) })   // an empty band across the page
        let down = widestGap(lines.map { ($0.box.minX, $0.box.maxX) })     // an empty band down the page
        if let down, down.width >= typical, down.width >= (across?.width ?? 0) {
            let left = lines.filter { $0.box.midX < down.at }, right = lines.filter { $0.box.midX >= down.at }
            if !left.isEmpty, !right.isEmpty {
                return cut(left, typical: typical, depth: depth + 1) + cut(right, typical: typical, depth: depth + 1)
            }
        }
        if let across, across.width > 0 {
            let top = lines.filter { $0.box.midY >= across.at }, bottom = lines.filter { $0.box.midY < across.at }
            if !top.isEmpty, !bottom.isEmpty {
                return cut(top, typical: typical, depth: depth + 1) + cut(bottom, typical: typical, depth: depth + 1)
            }
        }
        return topToBottom(lines)
    }

    /// The widest gap between the spans (projected on one axis), as its width and its middle.
    private nonisolated static func widestGap(_ spans: [(CGFloat, CGFloat)]) -> (width: CGFloat, at: CGFloat)? {
        let sorted = spans.sorted { $0.0 < $1.0 }
        guard var reach = sorted.first?.1 else { return nil }
        var best: (width: CGFloat, at: CGFloat)?
        for span in sorted.dropFirst() {
            if span.0 > reach, span.0 - reach > (best?.width ?? 0) { best = (span.0 - reach, (span.0 + reach) / 2) }
            reach = max(reach, span.1)
        }
        return best
    }

    private nonisolated static func topToBottom(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { a, b in
            let ya = a.box.midY, yb = b.box.midY
            if abs(ya - yb) > min(a.box.height, b.box.height) / 2 { return ya > yb }
            return a.box.minX < b.box.minX
        }
    }

    // MARK: Placing the invisible text

    /// Where a word's invisible run goes, in the page as shown: the font size that makes it exactly as wide as its
    /// box (`widthAtOnePoint` is its width at size 1), a vertical stretch to the line's height, and the baseline.
    /// A horizontal stretch instead made PDFKit split words after wide letters ("tem perature").
    nonisolated static func placement(widthAtOnePoint: CGFloat, box: CGRect, lineBottom: CGFloat, lineHeight: CGFloat,
                                      ascent: CGFloat, descent: CGFloat) -> (size: CGFloat, verticalScale: CGFloat, origin: CGPoint) {
        let size = max(0.5, box.width / max(widthAtOnePoint, 0.001))
        let wanted = max(0.5, lineHeight / max(ascent + descent, 0.01))   // the size whose height fills the line
        let scale = min(4, max(0.25, wanted / size))
        return (size, scale, CGPoint(x: box.minX, y: lineBottom + descent * size * scale))
    }

    /// Ligature characters (ﬁ, ﬂ, ﬀ, ﬃ, ﬄ, ﬅ, ﬆ) as plain letters, so search and copying see the letters.
    nonisolated static func plainLetters(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0xFB00...0xFB06).contains($0.value) }) else { return text }
        let map: [Unicode.Scalar: String] = ["\u{FB00}": "ff", "\u{FB01}": "fi", "\u{FB02}": "fl", "\u{FB03}": "ffi",
                                             "\u{FB04}": "ffl", "\u{FB05}": "st", "\u{FB06}": "st"]
        return text.unicodeScalars.map { map[$0] ?? String($0) }.joined()
    }

    /// How many letters a page's text has (to tell scanned pages from typeset ones).
    nonisolated static func letterCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + (CharacterSet.letters.contains($1) ? 1 : 0) }
    }
}
