import AppKit
import PDFKit

// Copying text as clean paragraphs (⌘C; Settings ▸ General can turn it off). PDFKit hands a selection over line by
// line, exactly as laid out, so pasted text breaks mid-sentence and keeps "sys- tem". Here the lines are joined into
// paragraphs (a paragraph ends where the next line is indented, where a short line ends a sentence, or at extra space
// between lines), a word split by a hyphen at a line's end is mended when the joined word is a word ("sys-" "tem" →
// "system", but "well-" "known" stays "well-known"), ligatures (ﬁ) become plain letters, and paragraphs are separated
// by a blank line. Edit ▸ Copy As Laid Out copies the text as PDFKit gives it.

enum CleanText {
    /// One line of a selection: its text, where it is on its page (page space, y up) and which page.
    struct Line: Equatable, Sendable {
        var text: String
        var frame: CGRect
        var page: Int
    }

    /// A selection's text as clean paragraphs (nil: nothing selected).
    @MainActor
    static func text(of selection: PDFSelection) -> String? {
        let lines: [Line] = selection.selectionsByLine().compactMap { line in
            guard let page = line.pages.first, let text = line.string, let document = page.document else { return nil }
            return Line(text: text, frame: line.bounds(for: page), page: document.index(for: page))
        }
        guard !lines.isEmpty else { return nil }
        return paragraphs(lines, isWord: isWord)
    }

    /// Whether `word` is spelled right in the owner's main spelling language (macOS's dictionary). Not every
    /// language they have: with all 34 of the owner's, one of them took "wellknown" as a word.
    @MainActor
    static func isWord(_ word: String) -> Bool {
        let checker = NSSpellChecker.shared
        return checker.checkSpelling(of: word, startingAt: 0, language: checker.language(), wrap: false,
                                     inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }

    /// The lines joined into paragraphs. `isWord` decides whether a hyphen at a line's end was only there for the
    /// line break.
    nonisolated static func paragraphs(_ lines: [Line], isWord: (String) -> Bool) -> String {
        let lines = lines.map { Line(text: tidy($0.text), frame: $0.frame, page: $0.page) }.filter { !$0.text.isEmpty }
        guard var text = lines.first?.text else { return "" }
        let height = median(lines.map(\.frame.height))
        for (previous, next) in zip(lines, lines.dropFirst()) {
            if startsParagraph(next, after: previous, among: lines, lineHeight: height) {
                text += "\n\n" + next.text
            } else {
                text = join(text, next.text, isWord: isWord)
            }
        }
        return text
    }

    /// Whether `next` begins a new paragraph after `previous`.
    nonisolated static func startsParagraph(_ next: Line, after previous: Line, among lines: [Line], lineHeight: CGFloat) -> Bool {
        guard next.page == previous.page, lineHeight > 0 else { return false }   // a paragraph runs on over a page break
        // Not below the previous line: the same row (pieces of an equation) or the top of the next column.
        if next.frame.midY > previous.frame.minY { return false }
        // Extra space between the lines (after a heading, between spaced paragraphs).
        if previous.frame.minY - next.frame.maxY > 0.8 * lineHeight { return true }
        // An indented first line (not a centred equation, much further in).
        let shift = next.frame.minX - previous.frame.minX
        if shift > 0.8 * lineHeight, shift < 4 * lineHeight { return true }
        // A short line ending a sentence: the paragraph's last.
        let column = lines.filter { $0.page == previous.page && abs($0.frame.minX - previous.frame.minX) < 4 * lineHeight }
        let right = column.map(\.frame.maxX).max() ?? previous.frame.maxX
        if previous.frame.maxX < right - 2 * lineHeight, let last = previous.text.last, ".?!:".contains(last) { return true }
        return false
    }

    /// `text` with `next` appended on the same line: a space between, unless `text` ends in a hyphen that was only
    /// there for the line break.
    nonisolated static func join(_ text: String, _ next: String, isWord: (String) -> Bool) -> String {
        guard let last = text.last else { return next }
        if last == "\u{00AD}" { return String(text.dropLast()) + next }   // a soft hyphen: only ever a line break
        guard last == "-" || last == "\u{2010}" else { return text + " " + next }
        let stem = text.dropLast()
        let before = String(stem.reversed().prefix { $0.isLetter || $0.isNumber }.reversed())
        let after = String(next.prefix { $0.isLetter })
        // "- " on its own (a dash) or a number range: a space as usual.
        guard !before.isEmpty else { return text + " " + next }
        // "Navier-" "Stokes", "type-" "II": the hyphen belongs; "sys-" "tem": it doesn't, if "system" is a word.
        if let first = after.first, first.isLowercase, isWord(before + after) { return String(stem) + next }
        return text + next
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

    private nonisolated static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }
}
