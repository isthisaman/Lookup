import AppKit
import PDFKit

// Copying text as clean paragraphs (⌘C; Settings ▸ General can turn it off). PDFKit hands a selection over line by
// line, exactly as laid out, so pasted text breaks mid-sentence and keeps "sys- tem". Here the lines are joined into
// paragraphs (a paragraph ends where the next line is indented, where a short line ends a sentence, or at more space
// between lines than the page usually has), a word split by a hyphen at a line's end is mended when the joined word
// is a word ("sys-" "tem" → "system", but "well-" "known" stays "well-known"), ligatures (ﬁ) become plain letters, and
// paragraphs are separated by a blank line. Lines are measured on the page as shown (a turned page's lines run across,
// as you see them), from the side they start on (the right for Hebrew or Arabic), and lines that hang under a list
// item or a reference's first line stay with it. Chinese, Japanese and Thai lines are joined without a space. Edit ▸
// Copy As Laid Out copies the text as PDFKit gives it.

enum CleanText {
    /// One line of a selection: its text, where it is on its page (the page as shown, y up) and which page.
    /// `markAtEnd` counts the characters at its end that are a footnote mark printed as small plain digits ("1905.¹"
    /// drawn as "1905.1"), so a sentence ending there still counts as ending.
    struct Line: Equatable, Sendable {
        var text: String
        var frame: CGRect
        var page: Int
        var markAtEnd = 0
    }

    /// A selection's text as clean paragraphs (nil: nothing selected).
    @MainActor
    static func text(of selection: PDFSelection) -> String? {
        var pages: [Int: PDFPage] = [:]
        let lines: [Line] = selection.selectionsByLine().compactMap { line in
            // A line with no place on its page (a few pages of some books have one) is skipped before PDFKit is asked
            // for its text: building that text crashes inside PDFKit.
            guard let page = line.pages.first, let frame = shownFrame(of: line, on: page), let text = line.string,
                  let document = page.document else { return nil }
            let index = document.index(for: page)
            pages[index] = page
            return Line(text: text, frame: frame, page: index, markAtEnd: footnoteMark(at: line, text))
        }
        guard !lines.isEmpty else { return nil }
        // How far apart a page's lines usually are, from the whole page when only a few of its lines are selected
        // (two lines of a double-spaced thesis say nothing about its spacing on their own).
        var spacing: [Int: [Line]] = [:]
        var selectedOnPage: [Int: Int] = [:]
        for line in lines { selectedOnPage[line.page, default: 0] += 1 }
        for (index, page) in pages where selectedOnPage[index, default: 0] < 8 {
            spacing[index] = page.selection(for: page.bounds(for: .cropBox))?.selectionsByLine().compactMap { line in
                guard let frame = shownFrame(of: line, on: page) else { return nil }   // (before the text, as above)
                return Line(text: tidy(line.string ?? ""), frame: frame, page: index)
            }
        }
        return paragraphs(lines, isWord: isWord, spacingFrom: spacing)
    }

    /// Whether a line of a selection has no place on its page. Asking PDFKit for such a line's text, or for the text
    /// of a whole selection holding one (PDFKit's own Copy does), crashes inside PDFKit (Schwartz p535).
    @MainActor
    static func isUnplaced(_ line: PDFSelection) -> Bool {
        guard let page = line.pages.first else { return true }
        return line.bounds(for: page).isNull
    }

    /// A selection's text as PDFKit lays it out (Copy As Laid Out), without the lines that would crash PDFKit: those
    /// are left out and the rest joined line by line (nil: no text).
    @MainActor
    static func laidOutText(of selection: PDFSelection) -> String? {
        let lines = selection.selectionsByLine()
        guard lines.contains(where: isUnplaced) else { return selection.string }
        let text = lines.filter { !isUnplaced($0) }.compactMap(\.string).joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    /// Whether a selection has any text that isn't just spaces (asking only lines that have a place on their page).
    @MainActor
    static func hasText(_ selection: PDFSelection) -> Bool {
        selection.selectionsByLine().contains { line in
            !isUnplaced(line) && !(line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Where a line is on its page as shown (nil: nowhere, or no size). PDFKit gives its place before the page is
    /// turned; on a page stored sideways and turned upright, lines that run across the screen would run up the page.
    @MainActor
    private static func shownFrame(of line: PDFSelection, on page: PDFPage) -> CGRect? {
        let bounds = line.bounds(for: page)
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        return bounds.applying(page.transform(for: .cropBox))
    }

    /// How many digits at the end of a line are a footnote mark: digits right after a sentence's end, printed smaller
    /// than the text before them. Only lines ending that way are looked at (rare, and reading the fonts costs a little).
    @MainActor
    private static func footnoteMark(at line: PDFSelection, _ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.reversed().prefix { $0.isNumber }.count
        guard digits > 0, digits <= 3, digits < trimmed.count,
              ".?!:…;,”’\")]".contains(trimmed[trimmed.index(trimmed.endIndex, offsetBy: -digits - 1)]),
              let attributed = line.attributedString else { return 0 }
        let string = attributed.string as NSString
        var end = string.length
        while end > 0, let scalar = Unicode.Scalar(string.character(at: end - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) { end -= 1 }
        guard end > digits else { return 0 }
        func size(_ at: Int) -> CGFloat { (attributed.attribute(.font, at: at, effectiveRange: nil) as? NSFont)?.pointSize ?? 0 }
        let text = size(end - digits - 1)
        return (end - digits..<end).allSatisfy({ size($0) > 0 && size($0) < 0.85 * text }) ? digits : 0
    }

    /// Whether `word` is spelled right in the owner's spelling languages (macOS's dictionaries, `spellingLanguages`).
    @MainActor
    static func isWord(_ word: String) -> Bool {
        let checker = NSSpellChecker.shared
        return spellingLanguages(main: checker.language()).contains { language in
            checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                  inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    /// The dictionaries a joined word is looked up in: the main spelling language, plus US English when the main one
    /// is another English. Physics is mostly written in American spelling, and the Indian and British dictionaries
    /// lack "magnetization", "polarization"… (the owner's is en_IN). Not every language they have: with all 34 of the
    /// owner's, one of them took "wellknown" as a word (US English doesn't).
    nonisolated static func spellingLanguages(main: String) -> [String] {
        main.hasPrefix("en") && main != "en_US" ? [main, "en_US"] : [main]
    }

    /// The lines joined into paragraphs. `isWord` decides whether a hyphen at a line's end was only there for the
    /// line break. `spacingFrom` gives, for some pages, all their lines, to tell how far apart they usually are.
    nonisolated static func paragraphs(_ lines: [Line], isWord: (String) -> Bool, spacingFrom: [Int: [Line]] = [:]) -> String {
        let lines = lines.map { Line(text: tidy($0.text), frame: $0.frame, page: $0.page, markAtEnd: $0.markAtEnd) }.filter { !$0.text.isEmpty }
        guard var text = lines.first?.text else { return "" }
        let layout = Layout(lines, spacingFrom: spacingFrom)
        for index in lines.indices.dropFirst() {
            if layout.startsParagraph(at: index) {
                text += "\n\n"
                text += lines[index].text
            } else {
                join(&text, lines[index].text, isWord: isWord)
            }
        }
        return text
    }

    /// Appends `next` to `text` on the same line: a space between, unless `text` ends in a hyphen that was only there
    /// for the line break, or the line break falls in Chinese, Japanese or Thai text, which has no spaces between
    /// words. Appends in place: a whole book is tens of thousands of lines.
    nonisolated static func join(_ text: inout String, _ next: String, isWord: (String) -> Bool) {
        guard let last = text.last else { text = next; return }
        if last == "\u{00AD}" {   // a soft hyphen: only ever a line break
            text.removeLast()
            text += next
            return
        }
        if last == "-" || last == "\u{2010}" {
            let stem = text[..<text.index(before: text.endIndex)]
            let before = String(stem.reversed().prefix { $0.isLetter || $0.isNumber }.reversed())
            let after = String(next.prefix { $0.isLetter })
            // "- " on its own (a dash) or a number range: a space as usual.
            if !before.isEmpty {
                // "Navier-" "Stokes", "type-" "II": the hyphen belongs; "sys-" "tem": it doesn't, if "system" is a word.
                if let first = after.first, first.isLowercase, isWord(before + after) { text.removeLast() }
                text += next
                return
            }
        }
        if !(writtenWithoutSpaces(last) || next.first.map(writtenWithoutSpaces) == true) { text += " " }
        text += next
    }

    /// A line as it should read: no space at its ends, runs of spaces as one, ligatures as plain letters.
    nonisolated static func tidy(_ line: String) -> String {
        var text = ""
        for character in line {
            switch character {
            case "\u{FB00}": text += "ff"
            case "\u{FB01}": text += "fi"
            case "\u{FB02}": text += "fl"
            case "\u{FB03}": text += "ffi"
            case "\u{FB04}": text += "ffl"
            case "\u{FB05}", "\u{FB06}": text += "st"
            case _ where character.isWhitespace: if !text.isEmpty, text.last != " " { text += " " }
            default: text.append(character)
            }
        }
        while text.last == " " { text.removeLast() }
        return text
    }

    /// Whether a line's text ends a sentence: . ? ! : or …, before any closing quotes, brackets or footnote marks
    /// (`sense.”`, `(see Fig. 2.)`, `in 1905.¹`, and the last `mark` characters, a footnote mark in plain digits).
    nonisolated static func endsSentence(_ line: String, mark: Int = 0) -> Bool {
        let closing: Set<Character> = ["”", "’", "\"", "'", "»", "›", ")", "]", "}", "*", "†", "‡", "§", "¶",
                                       "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹"]
        guard let last = line.dropLast(mark).reversed().first(where: { !closing.contains($0) }) else { return false }
        return ".?!:…。！？".contains(last)
    }

    /// Whether `line` begins with a bullet: •, ◦, ▪ or ‣ on its own or before a space, letter or digit (PDFKit often
    /// gives "•Poles:" with no space), but not "•†", where the dot is a symbol in a formula.
    nonisolated static func startsWithBullet(_ line: String) -> Bool {
        guard let first = line.first, "•◦▪‣".contains(first) else { return false }
        guard let second = line.dropFirst().first else { return true }
        return second == " " || second.isLetter || second.isNumber
    }

    /// Whether `line` begins with a mark only lists use: a bullet or a bracketed label such as "[12]" or "[Ein05]". Other
    /// marks ("3.", "(a)", "p.", a dash) also start ordinary lines of prose.
    nonisolated static func startsWithStrongListMark(_ line: String) -> Bool {
        if startsWithBullet(line) { return true }
        let mark = line.prefix { $0 != " " }
        return mark.count < line.count && mark.first == "[" && mark.last == "]" && mark.count > 2 && mark.count <= 12
    }

    /// Whether `line` begins with a list item's or a reference's mark: a bullet or dash, "[12]", "3.", "(b)", "iv)".
    nonisolated static func startsWithListMark(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        if startsWithBullet(line) { return true }
        if "⁃–—*".contains(first) { return line.dropFirst().first == " " || line.count == 1 }
        let mark = line.prefix { $0 != " " }
        guard mark.count < line.count else { return false }   // a mark, then the item's text
        if mark.first == "[", mark.last == "]" { return mark.count > 2 && mark.count <= 12 }   // [12], [Ein05], [DKR+18]
        guard mark.count <= 6 else { return false }
        var inside = Substring(mark)
        let opened = inside.first == "("
        if opened { inside = inside.dropFirst() }
        guard let end = inside.last, end == ")" || (end == "." && !opened) else { return false }
        inside = inside.dropLast()
        if !inside.isEmpty, inside.allSatisfy(\.isNumber) { return inside.count <= 3 }   // 3. 12) (4)
        if inside.count == 1, let letter = inside.first, letter.isLetter { return letter.isLowercase || end == ")" }   // a. b) (C)
        return !inside.isEmpty && inside.allSatisfy { "ivx".contains($0) }   // ii. iv) (iii)
    }

    /// Whether `character` belongs to writing that puts no spaces between words (Chinese, Japanese, Thai, Lao, Khmer,
    /// Burmese, with their punctuation and full-width forms). Korean uses spaces.
    nonisolated static func writtenWithoutSpaces(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        switch value {
        case 0x0E00...0x0EFF,   // Thai, Lao
             0x1000...0x109F,   // Burmese
             0x1780...0x17FF,   // Khmer
             0x2E80...0x2FDF,   // CJK radicals
             0x3000...0x30FF,   // CJK punctuation, hiragana, katakana
             0x3100...0x312F, 0x31F0...0x31FF,   // bopomofo, katakana extensions
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,   // ideographs
             0xFF01...0xFF60, 0xFF61...0xFF9F, 0xFFE0...0xFFE6,   // full-width and half-width forms
             0x20000...0x3134F:   // more ideographs
            return true
        default:
            return false
        }
    }

    /// Whether most of a line's letters are Hebrew, Arabic or another script written right to left.
    nonisolated static func readsRightToLeft(_ line: String) -> Bool {
        var rightToLeft = 0, leftToRight = 0
        for scalar in line.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: rightToLeft += 1
            default: leftToRight += 1
            }
        }
        return rightToLeft > leftToRight
    }

    /// What the paragraph rules need to know about a selection's lines, worked out once (so a whole book takes a
    /// moment, not seconds).
    private struct Layout {
        let lines: [Line]
        let lineHeight: CGFloat
        /// For each page, the space its lines usually have between them when that's more than ordinary text has
        /// (generous or double spacing), so lines at that spacing don't look like new paragraphs. Zero otherwise.
        let usualGap: [Int: CGFloat]
        let rightToLeft: [Bool]
        let linesOnPage: [Int: [Int]]

        init(_ lines: [Line], spacingFrom: [Int: [Line]]) {
            self.lines = lines
            let height = Self.median(lines.map(\.frame.height))
            lineHeight = height
            linesOnPage = Dictionary(grouping: lines.indices, by: { lines[$0].page })
            usualGap = linesOnPage.mapValues { indices in
                Self.repeatedGap(spacingFrom[lines[indices[0]].page] ?? indices.map { lines[$0] }, height: height)
            }
            rightToLeft = lines.map { readsRightToLeft($0.text) }
        }

        /// The space that most of these lines (one page's) have below them, when it's spaced out like double-spaced
        /// text. Measured only inside sentences, below full lines that don't end one: that space is never a paragraph
        /// break, so a spaced list of one-line items or a title page's short centred lines don't count. At least three
        /// such gaps and half of them within 0.6 line heights of each other, between 0.6 and 1.5 line heights.
        /// Anything else (single-spaced text, a few headings) is zero, so extra space is measured as it always was.
        static func repeatedGap(_ lines: [Line], height: CGFloat) -> CGFloat {
            let widest = lines.map(\.frame.width).max() ?? 0
            var gaps: [CGFloat] = []
            for (previous, next) in zip(lines, lines.dropFirst())
            where next.page == previous.page && isBelow(next, previous) && previous.frame.width >= 0.75 * widest
                && !endsSentence(previous.text, mark: previous.markAtEnd) {
                gaps.append(previous.frame.minY - next.frame.maxY)
            }
            guard gaps.count >= 3, height > 0 else { return 0 }
            gaps.sort()
            var best = (count: 0, gap: CGFloat(0))
            var high = 0
            for low in gaps.indices {
                while high < gaps.count, gaps[high] <= gaps[low] + 0.6 * height { high += 1 }
                if high - low > best.count { best = (high - low, gaps[(low + high - 1) / 2]) }
            }
            guard best.count * 2 >= gaps.count, best.gap >= 0.6 * height, best.gap <= 1.5 * height else { return 0 }
            return best.gap
        }

        /// Whether the line at `index` begins a new paragraph.
        func startsParagraph(at index: Int) -> Bool {
            let previous = lines[index - 1], next = lines[index], height = lineHeight
            guard next.page == previous.page, height > 0 else { return false }   // a paragraph runs on over a page break
            // Not below the previous line: the same row (pieces of an equation) or the top of the next column.
            guard Self.isBelow(next, previous) else { return false }
            // More space between the lines than usual (after a heading, between spaced paragraphs). On a spaced-out
            // page (double spacing) that's space beyond the usual; otherwise space as it always was, unless it's no
            // more than the page's usual spacing anyway.
            let gap = previous.frame.minY - next.frame.maxY, usual = usualGap[next.page] ?? 0
            if usual > 0.8 * height ? gap - usual > 0.8 * height : gap > 0.8 * height && gap - usual > 0.3 * height { return true }
            let rtl = rightToLeft[index - 1]
            // An indented first line (not a centred equation, much further in, and not a line hanging under a list
            // item or a reference).
            let shift = start(next, rtl) - start(previous, rtl)
            if shift > 0.8 * height, shift < 4 * height, !hangs(at: index, rtl) { return true }
            // A new list item: a bullet, or a mark back out from the lines hanging under the last item.
            if startsWithBullet(next.text) { return true }
            if shift < -0.8 * height, startsWithListMark(next.text), followsItem(index, rtl) { return true }
            // A short line ending a sentence: the paragraph's last.
            return isShortLastLine(index - 1, rtl)
        }

        /// Whether the line at `index`, further in than the one before it, hangs under it (a list item's or a
        /// reference's next lines) rather than starting a paragraph. The line before must run to the column's far
        /// side (it wrapped; a heading such as "1. Introduction" doesn't) and begin a block of its own rather than
        /// carry on a paragraph: the line above it isn't a full line of text, or it begins an item itself, or the line
        /// sticking out begins with a bullet or a [label]. Then: it begins with a list mark; or the line after keeps
        /// to this indent and this line runs to the far side too (a block quote's lines stop short of it); or the line
        /// before the one sticking out was a short line at this indent (the last item's end; a paragraph's indented
        /// first line would run to the far side).
        private func hangs(at index: Int, _ rtl: Bool) -> Bool {
            let previous = lines[index - 1], next = lines[index], height = lineHeight
            guard reachesEnd(index - 1, rtl) else { return false }
            // A paragraph's last line, nearly full, even when it begins "p. 45)", "– ", "(a)" or "3." (unless the line
            // above ended a sentence or a colon: then a line beginning "1." or "(a)" starts an item).
            if !startsWithStrongListMark(previous.text), lines.indices.contains(index - 2), lines[index - 2].page == next.page,
               Self.isBelow(previous, lines[index - 2]), reachesEnd(index - 2, rtl), !startsWithListMark(lines[index - 2].text),
               !(startsWithListMark(previous.text) && endsSentence(lines[index - 2].text, mark: lines[index - 2].markAtEnd)) {
                return false
            }
            if startsWithListMark(previous.text) { return true }
            func atIndent(_ other: Int, below: Bool) -> Bool {
                guard lines.indices.contains(other), lines[other].page == next.page else { return false }
                let line = lines[other]
                guard below ? Self.isBelow(line, next) : Self.isBelow(previous, line) else { return false }
                return abs(start(line, rtl) - start(next, rtl)) < 0.5 * height
            }
            if atIndent(index + 1, below: true), reachesEnd(index, rtl) { return true }
            return atIndent(index - 2, below: false) && !reachesEnd(index - 2, rtl)
        }

        /// Whether the line at `index`, back out at a list mark, comes after the hanging lines of an item that began
        /// at its own indent with a mark too (and isn't just a paragraph's second line that happens to begin "(a)",
        /// "3." or "v.").
        private func followsItem(_ index: Int, _ rtl: Bool) -> Bool {
            let next = lines[index], indent = start(lines[index - 1], rtl)
            var head = index - 1
            while head >= 0, lines[head].page == next.page, abs(start(lines[head], rtl) - indent) < 0.5 * lineHeight { head -= 1 }
            guard head >= 0, lines[head].page == next.page else { return false }
            return abs(start(lines[head], rtl) - start(next, rtl)) < 0.5 * lineHeight && startsWithListMark(lines[head].text)
        }

        /// Whether the line at `index` stops well short of its column's far side and ends a sentence.
        private func isShortLastLine(_ index: Int, _ rtl: Bool) -> Bool {
            !reachesEnd(index, rtl) && endsSentence(lines[index].text, mark: lines[index].markAtEnd)
        }

        /// Whether the line at `index` runs to (within two line heights of) its column's far side.
        private func reachesEnd(_ index: Int, _ rtl: Bool) -> Bool {
            end(lines[index], rtl) >= columnEnd(index, rtl) - 2 * lineHeight
        }

        /// How far the lines of `index`'s column (on its page, starting within a few line heights of it) reach.
        private func columnEnd(_ index: Int, _ rtl: Bool) -> CGFloat {
            let line = lines[index], here = start(line, rtl)
            var far = end(line, rtl)
            for other in linesOnPage[line.page] ?? [] where abs(start(lines[other], rtl) - here) < 4 * lineHeight {
                far = max(far, end(lines[other], rtl))
            }
            return far
        }

        // Where a line starts and ends, counted from the side it starts on: from the left, or for right-to-left
        // text from the right (mirrored, so "further in" is larger either way).
        private func start(_ line: Line, _ rtl: Bool) -> CGFloat { rtl ? -line.frame.maxX : line.frame.minX }
        private func end(_ line: Line, _ rtl: Bool) -> CGFloat { rtl ? -line.frame.minX : line.frame.maxX }

        /// Whether `line` is below `above` (its middle under the other's bottom).
        static func isBelow(_ line: Line, _ above: Line) -> Bool { line.frame.midY <= above.frame.minY }

        static func median(_ values: [CGFloat]) -> CGFloat {
            let sorted = values.sorted()
            return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        }
    }
}
