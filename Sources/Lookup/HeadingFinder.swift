import Foundation

// A table of contents from a PDF's headings, for a PDF with no printed Contents page Lookup can read and no table of
// contents of its own worth keeping (Plans/contents-from-headings.md). A heading is a line starting with a heading
// number ("3.2", "§5", "IV.", "A.", "Chapter 3", "Appendix B") set apart from the text (larger or bold type, or short
// with space above), whose number can follow the one before it; or a line of words in much larger type ("IDEAL
// FLUIDS"); or a minor heading ("Problems", "REFERENCES", a line in capitals with space above). Running heads, page
// feet, Contents and index pages, a paper's title and the front matter before the first numbered heading are left out.
// Pure: pages come in as pieces of lines with their type size and boldness (ContentsReading reads them with PDFKit);
// Foundation only, for the Linux app. Every number is in `HeadingRules`.

/// A piece of a line as PDFKit gives it, page space, with its type: the size most of its letters have and whether most
/// of them are bold.
struct HeadingPiece: Sendable, Equatable {
    var text: String
    var rect: CGRect
    var size: CGFloat
    var bold: Bool
}

/// One page for finding headings: its pieces, its box (crop box, page space) and printed page label.
struct HeadingPage: Sendable {
    var index: Int
    var box: CGRect
    var label: String?
    var pieces: [HeadingPiece]
}

enum HeadingRules {
    /// Type this much larger than the page's usual type sets a line apart; a line of words without a number is a
    /// heading only when this much larger (a chapter's title).
    static let bigger: CGFloat = 1.08
    static let large: CGFloat = 1.3
    /// Space above a line (to the line above it in its column), in its type size, that sets it apart.
    static let spaceAbove: CGFloat = 0.9
    /// A line shorter than this share of a full line (a column's width) is short.
    static let short: CGFloat = 0.8
    /// The top share of a page holds running heads, the bottom one page feet: no heading lies wholly in them.
    static let runningHead: CGFloat = 0.07
    static let pageFoot: CGFloat = 0.05
    /// Running heads lower down (Willsher's thesis: 9%): where a page's top line (or bottom line) starts on this share
    /// of the pages, give or take `bandSlack` points, and within `bandReach` of the page's edge.
    static let bandShare = 0.25
    static let bandSlack: CGFloat = 3
    static let bandReach: CGFloat = 0.2
    /// A line in the top or bottom share of a page that starts or ends with the page's own number is a running head.
    static let pageNumberZone: CGFloat = 0.15
    /// The longest heading, in characters; a line longer than `sentence` ending in a full stop is a sentence.
    static let maxLength = 110
    static let sentence = 40
    /// A page with less text than this (characters) measures its type against the book's usual size.
    static let pageText = 300
    /// Pieces on one baseline are joined when closer than this many type sizes (two columns stay apart); a heading
    /// number and its title when closer than `numberGap`.
    static let joinGap: CGFloat = 1.5
    static let numberGap: CGFloat = 6
    /// A line of words: this share of its characters (spaces aside) Latin letters, and a word of 3+ letters.
    static let letterShare = 0.85
    /// A heading number may skip this many numbers (2.3 → 2.5).
    static let skip = 2
    /// How many numbered headings back the chain looks for the one before.
    static let chainReach = 400
    /// A number alone on its line ("2", "CHAPTER I") takes the title on the line below when it starts within this many
    /// type sizes; a title's second line joins it when it starts within `nextLine` of its size.
    static let numberToTitle: CGFloat = 4
    static let nextLine: CGFloat = 1.8
    /// Large unnumbered headings are chapter titles over the numbered ones when this much larger than them.
    static let titleOver: CGFloat = 1.1
    /// A page is two columns when this many lines lie in each half.
    static let columnLines = 6
    /// A paper's first page: nothing above its first paragraph (this many lines in a row, each this long) is a heading
    /// (its title, authors).
    static let paragraphLines = 3
    static let paragraphLength = 40
    /// Headings without a number that are headings whatever their type (folded: lowercase letters only). Front matter
    /// and back matter go at the top level; the others under the section before them.
    static let frontWords: Set<String> = ["preface", "foreword", "introduction", "acknowledgements", "acknowledgments",
                                          "acknowledgement", "acknowledgment", "notation", "conventions", "prologue",
                                          "overview", "listofsymbols"]
    static let backWords: Set<String> = ["references", "bibliography", "appendix", "appendices", "index", "notes",
                                         "conclusion", "conclusions", "discussion", "outlook", "epilogue", "afterword",
                                         "acknowledgements", "acknowledgments", "acknowledgement", "acknowledgment"]
    /// Front matter whose heading goes on ("Preface to the Second Edition").
    static let frontStarts = ["preface", "foreword", "acknowledg", "notation"]
    static let minorWords: Set<String> = ["problems", "exercises", "summary", "furtherreading", "suggestedreading",
                                          "historicalnotes", "solutions"]
}

enum HeadingFinder {
    enum Kind: Sendable, Equatable {
        /// A numbered heading; `family` says which numbering it belongs to.
        case numbered(Family)
        /// A line of words in much larger type.
        case large
        /// A known word ("Problems", "References") or a line in capitals, set apart.
        case minor
    }

    /// Numberings, each chained on its own: "3.2" and "§5"; "Chapter 3" (or a number alone over a title); a paper's
    /// "IV." with its "A." subsections; "Appendix B" and "B.2"; "Part II".
    enum Family: Sendable, Equatable { case arabic, chapter, roman, appendix, part }

    struct Heading: Sendable, Equatable {
        var word: String?
        var number: String?
        var title: String
        var page: Int
        var rect: CGRect
        var size: CGFloat
        var kind: Kind
        var level = 0
        /// The number as a path ("2.3.1" → [2, 3, 1]; "B.2" → [2, 2]; a paper's "A." under "IV." → [4, 1]).
        var path: [Int] = []

        /// As the panel shows it: "3.2 Spin", "IV. Results", "Chapter 3 Fields", "§5 Euler's equation" (a full stop or
        /// colon after the title dropped).
        var label: String {
            var title = self.title
            while let last = title.last, last == "." || last == ":", !title.hasSuffix("..") { title.removeLast() }
            guard let number else { return title }
            if title.isEmpty { return word.map { $0 == "§" ? "§" + number : $0 + " " + number } ?? number }
            let shown: String
            if word == "§" { shown = "§" + number }
            else if let word { shown = word + " " + number }
            else if case .numbered(.roman) = kind { shown = number + "." }
            else { shown = number }
            return shown + " " + title
        }
    }

    // MARK: Lines

    /// Pieces on one baseline (middles closer than half the smaller height) joined left to right while close: two
    /// columns stay two lines; a heading number joins its title from farther. Top to bottom, left to right.
    static func lines(of pieces: [HeadingPiece]) -> [HeadingPiece] {
        let usable = pieces.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.rect.isEmpty }
            .sorted { $0.rect.midY > $1.rect.midY }
        var groups: [[HeadingPiece]] = []
        for piece in usable {
            if let index = groups.firstIndex(where: { group in
                group.contains { abs($0.rect.midY - piece.rect.midY) < min($0.rect.height, piece.rect.height) / 2 } }) {
                groups[index].append(piece)
            } else {
                groups.append([piece])
            }
        }
        var lines: [HeadingPiece] = []
        for group in groups {
            var current: HeadingPiece?
            for piece in group.sorted(by: { $0.rect.minX < $1.rect.minX }) {
                guard var line = current else { current = piece; continue }
                let gap = piece.rect.minX - line.rect.maxX
                let size = max(line.size, piece.size, 1)
                if gap < HeadingRules.joinGap * size || (isNumberOnly(clean(line.text)) && gap < HeadingRules.numberGap * size) {
                    let a = line.text.count, b = piece.text.count
                    line.size = a >= b ? line.size : piece.size
                    line.bold = (line.bold ? a : 0) + (piece.bold ? b : 0) >= (a + b + 1) / 2
                    line.text = line.text.trimmingCharacters(in: .whitespaces) + " " + piece.text.trimmingCharacters(in: .whitespaces)
                    line.rect = line.rect.union(piece.rect)
                    current = line
                } else {
                    lines.append(line)
                    current = piece
                }
            }
            if let current { lines.append(current) }
        }
        return lines.sorted { $0.rect.midY != $1.rect.midY ? $0.rect.midY > $1.rect.midY : $0.rect.minX < $1.rect.minX }
    }

    /// The lines in reading order: on a page of two columns, each stretch of column lines (between lines running across
    /// both) left column first, then right.
    static func readingOrder(_ lines: [HeadingPiece], box: CGRect) -> [HeadingPiece] {
        let middle = box.midX, slack = box.width * 0.02
        func column(_ line: HeadingPiece) -> Int {
            if line.rect.maxX <= middle + slack { return 0 }
            if line.rect.minX >= middle - slack { return 1 }
            return -1
        }
        let columns = lines.map(column)
        guard columns.filter({ $0 == 0 }).count >= HeadingRules.columnLines,
              columns.filter({ $0 == 1 }).count >= HeadingRules.columnLines else { return lines }
        var ordered: [HeadingPiece] = []
        var stretch: [(HeadingPiece, Int)] = []
        func flush() {
            ordered += stretch.filter { $0.1 == 0 }.map(\.0) + stretch.filter { $0.1 == 1 }.map(\.0)
            stretch = []
        }
        for (line, side) in zip(lines, columns) {
            if side < 0 { flush(); ordered.append(line) } else { stretch.append((line, side)) }
        }
        flush()
        return ordered
    }

    /// Ligatures as letters, runs of spaces as one.
    static func clean(_ text: String) -> String {
        ContentsBuilder.plainLetters(text).replacingOccurrences(of: "\u{FFFC}", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Numbers

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are fixed: a bad one is a programming error.
        try! NSRegularExpression(pattern: pattern)
    }
    private static let words = #"(Chapter|CHAPTER|Part|PART|Lecture|LECTURE|Appendix|APPENDIX|Section|SECTION|§)"#
    /// "3.2 Title", "3.2. Title", "§5. Title", "Chapter 3: Title", "3.2Title" (no space before a capital).
    private static let arabic = regex(#"^(?:"# + words + #"\s*)?([0-9]{1,3}(?:\.[0-9]{1,2}){0,3})\.?(?::\s*|\s+|(?<=[0-9]\.[0-9]|[0-9]\.[0-9]{2})(?=\p{Lu}))(\S.*)$"#)
    /// "Appendix B Title", "Chapter IV: Title", "Part II Title".
    private static let wordLetter = regex(#"^"# + words + #"\s*([IVXL]{1,5}|[A-Z])(?:[.:]\s*|\s+)(\S.*)$"#)
    /// A paper's "IV. Title", "B. Title" (with the dot: "A Title" is a title).
    private static let letter = regex(#"^([IVXL]{1,5}|[A-Z])[.:]\s*(\S.*)$"#)
    /// "B.2 Title", "B.2.1. Title" (an appendix's sections).
    private static let lettered = regex(#"^([A-Z]\.[0-9]{1,2}(?:\.[0-9]{1,2}){0,2})\.?\s+(\S.*)$"#)
    /// A number alone on its line: "2", "3.", "CHAPTER I", "Chapter 3", "§5", "Appendix A".
    private static let alone = regex(#"^(?:"# + words + #"\s*)?([0-9]{1,2}|[IVXL]{1,5}|[A-Z])\.?$"#)

    /// A line's heading number: the word ("Chapter", "§"…), the number and the title after it; nil if it starts with none.
    static func number(of text: String) -> (word: String?, number: String, title: String, family: Family)? {
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        func part(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        if let match = arabic.firstMatch(in: text, range: all), let number = part(match, 2), let title = part(match, 3) {
            let word = part(match, 1).map(normalWord)
            let family: Family = word == "Chapter" || word == "Lecture" ? .chapter : word == "Appendix" ? .appendix
                : word == "Part" ? .part : .arabic
            return (word, number, title, family)
        }
        if let match = wordLetter.firstMatch(in: text, range: all), let word = part(match, 1).map(normalWord),
           let number = part(match, 2), let title = part(match, 3) {
            let family: Family = word == "Appendix" ? .appendix : word == "Part" ? .part : .chapter
            return (word, number, title, family)
        }
        if let match = lettered.firstMatch(in: text, range: all), let number = part(match, 1), let title = part(match, 2) {
            return (nil, number, title, .appendix)
        }
        if let match = letter.firstMatch(in: text, range: all), let number = part(match, 1), let title = part(match, 2) {
            return (nil, number, title, .roman)
        }
        return nil
    }

    /// Whether a line is a heading number alone ("2", "CHAPTER I", "§5"): its word and number.
    static func numberAlone(_ text: String) -> (word: String?, number: String)? {
        let ns = text as NSString
        guard let match = alone.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let word = match.range(at: 1).location == NSNotFound ? nil : normalWord(ns.substring(with: match.range(at: 1)))
        return (word, ns.substring(with: match.range(at: 2)))
    }

    static func isNumberOnly(_ text: String) -> Bool {
        numberAlone(text) != nil || text.range(of: #"^[0-9]{1,2}(\.[0-9]{1,2}){1,3}\.?$"#, options: .regularExpression) != nil
    }

    private static func normalWord(_ word: String) -> String {
        word == "§" ? "§" : word.prefix(1).uppercased() + word.dropFirst().lowercased()
    }

    private static let romans: [String: Int] = ["I": 1, "II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6, "VII": 7, "VIII": 8,
                                                "IX": 9, "X": 10, "XI": 11, "XII": 12, "XIII": 13, "XIV": 14, "XV": 15,
                                                "XVI": 16, "XVII": 17, "XVIII": 18, "XIX": 19, "XX": 20]

    /// A number's value as a path part: "12" → 12, "IV" → 4, "B" → 2.
    private static func value(_ part: Substring) -> Int? {
        if let number = Int(part) { return number }
        if let roman = romans[String(part)] { return roman }
        if part.count == 1, let scalar = part.unicodeScalars.first, ("A"..."Z").contains(Character(scalar)) {
            return Int(scalar.value) - 64
        }
        return nil
    }

    /// Whether heading number `b` can come right after `a`: a first subsection (2.3 → 2.3.1, or .2: one may be
    /// skipped), or one part up by at most `skip` with the parts after it starting again (2.3 → 2.4, 2.3.2 → 3, → 3.1).
    static func follows(_ a: [Int], _ b: [Int]) -> Bool {
        let skip = HeadingRules.skip
        if b.count > a.count, Array(b.prefix(a.count)) == a {
            return b[a.count] <= skip && b.dropFirst(a.count + 1).allSatisfy { $0 <= skip }
        }
        for j in 0..<min(a.count, b.count) {
            if b[j] > a[j] { return b[j] - a[j] <= skip && b.dropFirst(j + 1).allSatisfy { $0 <= skip } }
            if b[j] < a[j] { return false }
        }
        return false
    }

    /// The longest run of headings (indices into `paths`, in order) each of which can follow the one before; of equal
    /// runs, the one through the earliest headings (a running head repeating a number comes after its heading).
    static func chain(_ paths: [[Int]]) -> [Int] {
        guard !paths.isEmpty else { return [] }
        var best = [Int](repeating: 1, count: paths.count), back = [Int](repeating: -1, count: paths.count)
        for b in paths.indices {
            for a in max(0, b - HeadingRules.chainReach)..<b where best[a] + 1 > best[b] && follows(paths[a], paths[b]) {
                best[b] = best[a] + 1
                back[b] = a
            }
        }
        guard var at = best.indices.max(by: { best[$0] < best[$1] }) else { return [] }
        var run: [Int] = []
        while at >= 0 { run.append(at); at = back[at] }
        return run.reversed()
    }

    // MARK: Headings on a page

    /// Whether a line is words, not a formula: mostly Latin letters, with a word of 3+ letters.
    static func isWords(_ text: String) -> Bool {
        let characters = text.filter { !$0.isWhitespace }
        guard !characters.isEmpty else { return false }
        let letters = characters.filter { $0.isLetter && ($0.unicodeScalars.first?.value ?? 0) < 0x250 }.count
        let long = text.split(separator: " ").contains { $0.count >= 3 && $0.allSatisfy(\.isLetter) }
        return Double(letters) >= Double(characters.count) * HeadingRules.letterShare && long
    }

    /// How many words of 3+ letters a line has.
    private static func longWords(_ text: String) -> Int {
        text.split(separator: " ").filter { $0.filter(\.isLetter).count >= 3 }.count
    }

    /// Whether a page is a Contents or index page (a Contents heading at its top, or half its rows end in page
    /// numbers or start with entry numbers): where its list ends (the bottom of its last row ending in a page number),
    /// or nil.
    static func listEnd(_ pieces: [HeadingPiece]) -> CGFloat? {
        let rows = ContentsBuilder.rows(from: pieces.map { ContentsPiece(text: $0.text, rect: $0.rect) })
        guard rows.prefix(4).contains(where: { ContentsBuilder.isContentsHeading($0.text) })
                || rows.count >= 6 && ContentsBuilder.entryLikeRows(rows) * 2 >= rows.count else { return nil }
        let paged = rows.filter { row in
            ContentsBuilder.parse(row.text, x: row.rect.minX, contentsPage: 0).map { !$0.pageOptions.isEmpty || $0.romanPage != nil } ?? false
        }
        return paged.map(\.rect.minY).min() ?? -.infinity
    }

    static func isListPage(_ pieces: [HeadingPiece]) -> Bool { listEnd(pieces) != nil }

    /// The type size most characters have (ties: the smaller size).
    static func usualSize(_ lines: [HeadingPiece]) -> (size: CGFloat, characters: Int)? {
        var sizes: [CGFloat: Int] = [:]
        var characters = 0
        for line in lines {
            let count = line.text.filter { !$0.isWhitespace }.count
            sizes[(line.size * 2).rounded() / 2, default: 0] += count
            characters += count
        }
        return sizes.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }.map { ($0.key, characters) }
    }

    /// Where running heads and page feet are: the distances from the page's top (a line's top) and from its bottom (a
    /// line's bottom) that a page's first or last line has on many pages, set off from the text by a line's height or
    /// more (a page's first line of text isn't a running head).
    struct Bands: Sendable {
        var head: ClosedRange<CGFloat>?
        var foot: ClosedRange<CGFloat>?
        /// Printed page number − file page (from 0), when running heads or feet show the printed number (Landau's "§3
        /// Hydrostatics 5", tight against the text, on a PDF whose page labels are its file pages).
        var offset: Int?
    }

    /// The numbers a line near the page's top or bottom starts or ends with.
    private static func edgeNumbers(_ text: String) -> [Int] {
        let words = clean(text).split(separator: " ")
        return [words.first, words.count > 1 ? words.last : nil].compactMap { word in
            word.flatMap { $0.count <= 4 ? Int($0) : nil }
        }
    }

    private static func inPageNumberZone(_ rect: CGRect, box: CGRect) -> Bool {
        rect.minY > box.maxY - box.height * HeadingRules.pageNumberZone || rect.maxY < box.minY + box.height * HeadingRules.pageNumberZone
    }

    static func bands(_ pages: [(index: Int, box: CGRect, lines: [HeadingPiece])]) -> Bands {
        func band(_ distances: [CGFloat], pages: Int) -> ClosedRange<CGFloat>? {
            let slack = HeadingRules.bandSlack
            let sorted = distances.sorted()
            var best: (count: Int, center: CGFloat)?
            for value in sorted {
                let count = sorted.filter { abs($0 - value) <= slack }.count
                if count > (best?.count ?? 0) { best = (count, value) }
            }
            guard let best, best.count >= 3, Double(best.count) >= Double(pages) * HeadingRules.bandShare else { return nil }
            return (best.center - slack)...(best.center + slack)
        }
        let full = pages.filter { $0.lines.count >= 5 }
        var heads: [CGFloat] = [], feet: [CGFloat] = []
        for page in full {
            if let top = page.lines.max(by: { $0.rect.maxY < $1.rect.maxY }) {
                let row = page.lines.filter { abs($0.rect.midY - top.rect.midY) < top.rect.height / 2 }
                let bottom = row.map(\.rect.minY).min() ?? top.rect.minY
                let next = page.lines.filter { $0.rect.maxY < bottom }.map(\.rect.maxY).max()
                if let next, bottom - next >= top.rect.height { heads.append(page.box.maxY - top.rect.maxY) }
            }
            if let last = page.lines.min(by: { $0.rect.minY < $1.rect.minY }) {
                let row = page.lines.filter { abs($0.rect.midY - last.rect.midY) < last.rect.height / 2 }
                let top = row.map(\.rect.maxY).max() ?? last.rect.maxY
                let previous = page.lines.filter { $0.rect.minY > top }.map(\.rect.minY).min()
                if let previous, previous - top >= last.rect.height { feet.append(last.rect.minY - page.box.minY) }
            }
        }
        let reach = (full.map(\.box.height).max() ?? 0) * HeadingRules.bandReach
        // The printed page numbers: the offset most pages' edge lines agree on.
        var offsets: [Int: Int] = [:]
        for page in full {
            let found = Set(page.lines.filter { inPageNumberZone($0.rect, box: page.box) }.flatMap { edgeNumbers($0.text) }.map { $0 - page.index })
            for offset in found { offsets[offset, default: 0] += 1 }
        }
        let offset = offsets.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
            .flatMap { Double($0.value) >= max(3, Double(full.count) * HeadingRules.bandShare) ? $0.key : nil }
        return Bands(head: band(heads.filter { $0 <= reach }, pages: full.count),
                     foot: band(feet.filter { $0 <= reach }, pages: full.count), offset: offset)
    }

    /// The headings on one page, in reading order (before the numbers are chained). `bookSize`: the book's usual type.
    static func candidates(on page: HeadingPage, bookSize: CGFloat, bands: Bands = Bands()) -> [Heading] {
        guard !page.pieces.isEmpty else { return [] }
        // A Contents or index page: only what's below its list.
        let below = listEnd(page.pieces)
        let lines = readingOrder(lines(of: page.pieces), box: page.box).filter { below == nil || $0.rect.maxY < below! }
        guard !lines.isEmpty else { return [] }
        let usual = usualSize(lines)
        let body = max((usual?.characters ?? 0) >= HeadingRules.pageText ? usual?.size ?? bookSize : bookSize, bookSize)
        let letters = lines.reduce(0) { $0 + $1.text.count }
        let boldPage = lines.reduce(0) { $0 + ($1.bold ? $1.text.count : 0) } * 2 > letters
        let widths = lines.filter { $0.text.count > 20 }.map(\.rect.width).sorted()
        let fullWidth = widths.isEmpty ? page.box.width : widths[widths.count * 3 / 4]
        let box = page.box
        let printed = bands.offset.map { page.index + $0 }
        let numberRows = printed.map { number in
            lines.filter { inPageNumberZone($0.rect, box: page.box) && edgeNumbers($0.text).contains(number) }.map(\.rect)
        } ?? []
        var found: [Heading] = []
        var pendingNumber: (word: String?, number: String, line: HeadingPiece)?
        for (position, line) in lines.enumerated() {
            let text = clean(line.text)
            let rect = line.rect
            // Running heads and page feet.
            if rect.minY > box.maxY - box.height * HeadingRules.runningHead { continue }
            if rect.maxY < box.minY + box.height * HeadingRules.pageFoot { continue }
            // In the band, the page's top (or bottom) line in text type or smaller: a running head (a chapter's title
            // can be the top line of the pages that start chapters, at one height).
            let textType = line.size < body * HeadingRules.bigger
            if textType, let head = bands.head, head.contains(box.maxY - rect.maxY), !lines.contains(where: { $0.rect.minY > rect.maxY }) { continue }
            if textType, let foot = bands.foot, foot.contains(rect.minY - box.minY), !lines.contains(where: { $0.rect.maxY < rect.minY }) { continue }
            if let label = page.label, !label.isEmpty, inPageNumberZone(rect, box: box),
               text == label || text.hasPrefix(label + " ") || text.hasSuffix(" " + label) { continue }
            // On the row of the printed page number, near the top or bottom: a running head or foot.
            if inPageNumberZone(rect, box: box), numberRows.contains(where: { abs($0.midY - rect.midY) < max($0.height, rect.height) / 2 }) { continue }
            let big = line.size >= body * HeadingRules.bigger
            let bold = line.bold && !boldPage
            // Space above: to the nearest line above it in its column.
            let above = lines[..<position].filter { $0.rect.minY > rect.midY && $0.rect.minX < rect.maxX && $0.rect.maxX > rect.minX }
            // A line's bottom, for one made tall by a symbol's odd box ("ℏ¼"): a line's height below its top.
            func bottom(_ line: HeadingPiece) -> CGFloat {
                line.rect.height > line.size * 1.5 ? line.rect.maxY - line.size * 1.25 : line.rect.minY
            }
            let nearest = above.min { bottom($0) < bottom($1) }
            let gap = nearest.map { bottom($0) - rect.maxY } ?? .infinity
            // Right under a heading counts as set apart (2.1 / 2.1.1).
            let underHeading = nearest.map { line in found.last.map { $0.page == page.index && $0.rect.intersects(line.rect) } ?? false } ?? false
            let apart = gap > HeadingRules.spaceAbove * line.size || underHeading
            let short = rect.width < fullWidth * HeadingRules.short

            // A number alone over its title ("2" / "Quantum statistical mechanics", "CHAPTER I" / "IDEAL FLUIDS").
            if let pending = pendingNumber {
                pendingNumber = nil
                let below = pending.line.rect.minY - rect.maxY
                if below >= -line.size / 2, below < HeadingRules.numberToTitle * max(pending.line.size, line.size), isWords(text),
                   text.first?.isUppercase == true, big || bold || line.size >= pending.line.size * 0.9 {
                    let family: Family = pending.word == "Appendix" ? .appendix : pending.word == "Part" ? .part : .chapter
                    found.append(Heading(word: pending.word, number: pending.number, title: text, page: page.index,
                                         rect: pending.line.rect.union(rect), size: line.size, kind: .numbered(family)))
                    continue
                }
            }
            if let alone = numberAlone(text), big || alone.word != nil && alone.word != "§" && (bold || apart) {
                pendingNumber = (alone.word, alone.number, line)
                continue
            }
            // A title's second line: right below it, in its type, which isn't the text's (or both in capitals).
            if let last = found.last, last.page == page.index,
               abs(line.size - body) > body * 0.05 || isCapitals(last.title) && isCapitals(text),
               number(of: text) == nil, text.range(of: #"^(?:\p{Ll}[.)]|[0-9]{1,3}\)|\[[0-9]{1,3}\]|\([0-9]{1,3}\))\s"#, options: .regularExpression) == nil,
               !isKnownWord(ContentsBuilder.fold(last.title)),
               abs(line.size - last.size) <= last.size * 0.1,
               last.rect.minY - rect.maxY >= -line.size / 2, last.rect.minY - rect.maxY < HeadingRules.nextLine * line.size,
               rect.minX < last.rect.maxX, rect.maxX > last.rect.minX, text.count + last.title.count <= HeadingRules.maxLength {
                // A word broken at the line's end ("ef- fect") is joined again.
                let title = last.title
                if title.hasSuffix("-"), title.dropLast().last?.isLetter == true, text.first?.isLowercase == true {
                    found[found.count - 1].title = String(title.dropLast()) + text
                } else {
                    found[found.count - 1].title = title + " " + text
                }
                found[found.count - 1].rect = last.rect.union(rect)
                continue
            }
            guard text.count >= 2, text.count <= HeadingRules.maxLength, text.contains(where: \.isLetter) else { continue }
            if text.count > HeadingRules.sentence, text.hasSuffix("."), !text.hasSuffix("..") { continue }
            if let numbered = number(of: text) {
                let title = numbered.title
                // A name ("E. M. LIFSHITZ": "E." then an initial) isn't a heading.
                if case .roman = numbered.family, title.range(of: #"^\p{Lu}\.\s"#, options: .regularExpression) != nil { continue }
                guard let first = title.first, !first.isLowercase, first != "(", first != "=", first != ",",
                      !title.hasSuffix(","), !title.hasSuffix(";") else { continue }
                let titleWords = title.split(separator: " ").map { $0.filter(\.isLetter).count }
                guard titleWords.contains(where: { $0 >= 4 }) || titleWords.filter({ $0 >= 3 }).count >= 2 else { continue }
                // Set apart: larger or bold type, or space above and short or in capitals (a paper's "III. RESULTS",
                // small capitals across most of the column).
                guard big || bold || (apart && (short || isCapitals(title))) || (numbered.word != nil && numbered.word != "Section") else { continue }
                if numbered.family == .part, !(big || bold || apart) { continue }
                // "Appendix B" running into its text ("Appendix B. Here we prove the relation…"): the heading alone.
                let runIn = numbered.word != nil && titleWords.count >= 8
                    && title.split(separator: " ").filter({ $0.first?.isLowercase == true }).count * 5 >= titleWords.count * 3
                found.append(Heading(word: numbered.word, number: numbered.number, title: runIn ? "" : title, page: page.index, rect: rect,
                                     size: line.size, kind: .numbered(numbered.family)))
                continue
            }
            guard isWords(text), short || text.count < 50, text.first?.isUppercase == true else { continue }
            let folded = ContentsBuilder.fold(text)
            let known = isKnownWord(folded)
            let capitals = text == text.uppercased()
            if line.size >= body * HeadingRules.large {
                // The chapter's number after its title, on its baseline ("The Quantum Hall Effect 1", "Fundamentals
                // Appendix A").
                if let (word, number, title) = trailingNumber(text) {
                    found.append(Heading(word: word, number: number, title: title, page: page.index, rect: rect, size: line.size,
                                         kind: .numbered(word == "Appendix" ? .appendix : .chapter)))
                    continue
                }
                found.append(Heading(word: nil, number: nil, title: text, page: page.index, rect: rect, size: line.size, kind: .large))
            } else if known ? (apart || big || bold) : capitals && apart && longWords(text) >= 2 {
                found.append(Heading(word: nil, number: nil, title: text, page: page.index, rect: rect, size: line.size, kind: .minor))
            }
        }
        // A number twice on the page, once near its top or bottom: that one is a running head whose page number didn't
        // read right (OCR).
        return found.filter { heading in
            guard let number = heading.number, inPageNumberZone(heading.rect, box: box) else { return true }
            return !found.contains { $0.number == number && $0.word == heading.word && !inPageNumberZone($0.rect, box: box) }
        }
    }

    private static let numberAfter = regex(#"^(\S.*?\S)\s+(?:(Appendix|APPENDIX|Chapter|CHAPTER)\s+)?([0-9]{1,2}|[A-Z])$"#)

    /// A title followed by its number: the word, number and title.
    static func trailingNumber(_ text: String) -> (word: String?, number: String, title: String)? {
        let ns = text as NSString
        guard let match = numberAfter.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let word = match.range(at: 2).location == NSNotFound ? nil : normalWord(ns.substring(with: match.range(at: 2)))
        let number = ns.substring(with: match.range(at: 3))
        // A lone capital is a number only after "Appendix" ("Part A" or "Vitamin C" aren't).
        if number.first?.isLetter == true, word != "Appendix" { return nil }
        return (word == "Chapter" ? nil : word, number, ns.substring(with: match.range(at: 1)))
    }

    /// Whether a folded heading is front matter ("Preface", "Preface to the Second Edition", "Notation").
    static func isFront(_ folded: String) -> Bool {
        HeadingRules.frontWords.contains(folded) || HeadingRules.frontStarts.contains { folded.hasPrefix($0) }
    }

    /// Whether a folded heading is one of the words that are headings whatever their type.
    static func isKnownWord(_ folded: String) -> Bool {
        isFront(folded) || HeadingRules.backWords.contains(folded) || HeadingRules.minorWords.contains(folded)
    }

    /// Whether a line is in capitals (with 4+ letters).
    static func isCapitals(_ text: String) -> Bool {
        let latin = text.filter { $0.isLetter && $0.isASCII }
        return latin.count >= 4 && latin.allSatisfy(\.isUppercase)
    }

    // MARK: The book

    /// The book's headings, in order, with their levels.
    static func headings(in pages: [HeadingPage]) -> [Heading] {
        // The book's usual type.
        let bookSize = usualSize(pages.flatMap(\.pieces))?.size ?? 10
        let bands = bands(pages.map { ($0.index, $0.box, lines(of: $0.pieces)) })
        var all = pages.flatMap { candidates(on: $0, bookSize: bookSize, bands: bands) }
        // The first page with text: nothing above its first paragraph (a paper's title, its authors).
        if let first = pages.first(where: { !$0.pieces.isEmpty }) {
            let ordered = readingOrder(lines(of: first.pieces), box: first.box)
            var run = 0
            var paragraphTop: CGFloat?
            for line in ordered {
                run = clean(line.text).count >= HeadingRules.paragraphLength ? run + 1 : 0
                if run == HeadingRules.paragraphLines { paragraphTop = line.rect.maxY; break }
            }
            let top = paragraphTop ?? first.box.minY
            all.removeAll { $0.page == first.index && $0.rect.minY > top && !isFront(ContentsBuilder.fold($0.title)) }
        }

        // Each numbering's paths, then its longest chain (parts aren't chained).
        var lastRoman = 0
        for index in all.indices {
            guard case .numbered(let family) = all[index].kind, let number = all[index].number else { continue }
            switch family {
            case .roman:
                if let roman = romans[number] { lastRoman = roman; all[index].path = [roman] }
                else if let letter = value(Substring(number)) { all[index].path = [lastRoman, letter] }
            default:
                all[index].path = number.split(separator: ".").compactMap(value)
            }
        }
        var keep = Set<Int>()
        for family in [Family.arabic, .chapter, .roman, .appendix] {
            let members = all.indices.filter { all[$0].kind == .numbered(family) && !all[$0].path.isEmpty }
            let run = chain(members.map { all[$0].path })
            // A numbering of one heading is no numbering, but for a book's one chapter or appendix.
            if run.count >= 2 || (run.count == 1 && (family == .chapter || family == .appendix)) {
                keep.formUnion(run.map { members[$0] })
            }
        }
        for index in all.indices where all[index].kind == .numbered(.part) { keep.insert(index) }
        all = all.indices.filter { index in
            if case .numbered = all[index].kind { return keep.contains(index) }
            return true
        }.map { all[$0] }

        // The same unnumbered heading again within a few pages ("INDEX", then "Index" over its pages): the first.
        all = all.indices.filter { index in
            guard index > 0, all[index].number == nil, !HeadingRules.minorWords.contains(ContentsBuilder.fold(all[index].title)) else { return true }
            let previous = all[index - 1]
            return !(previous.number == nil && all[index].page - previous.page <= 3
                     && ContentsBuilder.fold(previous.title) == ContentsBuilder.fold(all[index].title))
        }.map { all[$0] }
        // Front matter: before the first numbered heading (above it on its page), only headings such as "Preface".
        let folded = all.map { ContentsBuilder.fold($0.title) }
        func isKnown(_ index: Int) -> Bool {
            isFront(folded[index]) || HeadingRules.backWords.contains(folded[index])
        }
        if let first = all.firstIndex(where: { if case .numbered = $0.kind { return true } else { return false } }) {
            all = all.indices.filter { $0 >= first || isKnown($0) }.map { all[$0] }
        }
        assignLevels(&all)
        return all
    }

    /// Levels: parts on top, then chapters (or large titles over the numbered headings), then the numbers' depths; a
    /// paper's "A." under its "IV."; front and back matter at the top numbered level, other minor headings under the
    /// section before them.
    static func assignLevels(_ headings: inout [Heading]) {
        func family(_ heading: Heading) -> Family? {
            if case .numbered(let family) = heading.kind { return family }
            return nil
        }
        let hasParts = headings.contains { family($0) == .part }
        let hasChapters = headings.contains { family($0) == .chapter }
        let arabic = headings.filter { family($0) == .arabic }
        let minDepth = arabic.map(\.path.count).min() ?? 1
        // Large titles act as chapters when they're larger than the top numbered headings.
        let top = headings.filter { family($0) == .arabic && $0.path.count == minDepth || family($0) == .roman && $0.path.count == 1 }
        let large = headings.filter { $0.kind == .large }
        let titlesOver = !hasChapters && large.count >= 2 && !top.isEmpty
            && median(large.map(\.size)) > median(top.map(\.size)) * HeadingRules.titleOver
        let partShift = hasParts ? 1 : 0
        let chapterLevel = partShift
        let sectionTop = partShift + (hasChapters || titlesOver ? 1 : 0)
        let topLevel = hasChapters ? chapterLevel : sectionTop
        var sectionLevel: Int?   // the last top-level section's level, for the minor headings after it
        var chapter: Int?        // the last chapter's level
        // Sections numbered within chapters (2.1, 2.2): a chapter's "Exercises" go under the chapter, not its last
        // section; sections numbered through the book (Landau's §): under the section.
        let underChapter = hasChapters && minDepth >= 2
        // A paper numbered "IV." / "A." puts "1", "2" a level under the heading before them (its appendix, its "A.").
        let romanTop = headings.contains { family($0) == .roman }
        var lastOther: Int?
        for index in headings.indices {
            let heading = headings[index]
            let folded = ContentsBuilder.fold(heading.title)
            switch heading.kind {
            case .numbered(.part):
                headings[index].level = 0
                sectionLevel = nil
            case .numbered(.chapter):
                headings[index].level = chapterLevel
                sectionLevel = nil
                chapter = chapterLevel
            case .numbered(.arabic) where romanTop:
                headings[index].level = (lastOther.map { $0 + 1 } ?? sectionTop) + heading.path.count - minDepth
            case .numbered(.arabic):
                headings[index].level = sectionTop + heading.path.count - minDepth
                if heading.path.count == minDepth { sectionLevel = headings[index].level }
            case .numbered(.roman):
                headings[index].level = sectionTop + heading.path.count - 1
                if heading.path.count == 1 { sectionLevel = headings[index].level }
            case .numbered(.appendix):
                headings[index].level = topLevel + heading.path.count - 1
                if heading.path.count == 1 { sectionLevel = headings[index].level }
            case .large:
                headings[index].level = titlesOver ? partShift : topLevel
                if titlesOver { sectionLevel = nil } else { sectionLevel = headings[index].level }
                if titlesOver || hasChapters { chapter = headings[index].level }
            case .minor:
                if isFront(folded) || HeadingRules.backWords.contains(folded) {
                    headings[index].level = topLevel
                } else if underChapter {
                    headings[index].level = chapter.map { $0 + 1 } ?? topLevel
                } else {
                    headings[index].level = sectionLevel.map { $0 + 1 } ?? topLevel
                }
            }
            if let family = family(heading), family != .arabic { lastOther = headings[index].level }
        }
        if let lowest = headings.map(\.level).min(), lowest > 0 {
            for index in headings.indices { headings[index].level -= lowest }
        }
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// The headings as entries of a table of contents, each at its line's top-left (a little above and left of it).
    static func entries(in pages: [HeadingPage]) -> [MadeEntry] {
        let boxes = Dictionary(pages.map { ($0.index, $0.box) }, uniquingKeysWith: { a, _ in a })
        return headings(in: pages).map { heading in
            let box = boxes[heading.page] ?? heading.rect
            return MadeEntry(title: heading.label, level: heading.level, page: heading.page,
                             point: CGPoint(x: max(box.minX, heading.rect.minX - 4), y: min(box.maxY, heading.rect.maxY + 4)),
                             found: true)
        }
    }
}
