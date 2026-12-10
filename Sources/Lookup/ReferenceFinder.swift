import Foundation

// Lookup's own links (Plans/contents-and-equation-links.md, stage 3): the references in a book's text to its
// equations, figures, tables and the like, sections and bibliography entries, and where each one points. The rules
// follow Sioyek's (studied 2026-12-09; its ideas, none of its code) and were measured on the owner's books:
// - an equation's own number stands apart from the text before it on its line, or alone at the right of its line;
// - a caption or a statement is a line that starts with its word and number ("Figure 3.2: …", "Theorem 4.1 (…)");
// - a bibliography entry is a line that starts with its key in brackets ("[12] …");
// - a section is the table of contents entry whose title starts with its number.
// Everything else matching the same patterns is a reference. Pure: a page's text comes in with a way to measure a
// range of it, so the checks need no PDF. Foundation only, for the Linux app (Plans/linux.md).

/// What a link points to.
enum ReferenceKind: String, Codable, Sendable, CaseIterable {
    case equation, figure, section, citation
}

/// One link: where it is on its page and where it goes (page space, y up; pages counted from 0).
struct ReferenceLink: Codable, Equatable, Sendable {
    var page: Int
    var rect: CGRect
    var kind: ReferenceKind
    var targetPage: Int
    var targetPoint: CGPoint
    /// A link of the PDF's own that goes to the wrong place (its rect): this link is where it should go, and with
    /// Settings ▸ General ▸ Links' "fix" on, the PDF's link is sent there instead (in memory only). Nil: a link of
    /// Lookup's own, where the PDF has none.
    var replaces: CGRect? = nil
}

/// One of the PDF's own links: where it is and, for a link to a place in the PDF, where it goes.
struct ReferenceOwnLink: Sendable {
    var rect: CGRect
    /// The page it goes to; nil for a web link or a place that can't be read (such a link is never judged).
    var targetPage: Int? = nil
    /// The height its place puts at the top of the window, page space; nil: the page's top.
    var targetTop: CGFloat? = nil
}

/// One page as the finder sees it.
struct ReferencePage {
    var index: Int
    /// The page's text (PDFKit's `page.string`); ranges are UTF-16, as `NSString`'s.
    var text: String
    /// The page's box (its crop box), page space.
    var box: CGRect
    /// The PDF's own links on this page: Lookup adds none over them, but checks where they go.
    var links: [ReferenceOwnLink]
    /// The rect a range of `text` covers on the page (page space); nil if it has none.
    var bounds: (NSRange) -> CGRect?
}

/// A table of contents entry: its title and where it goes (nil point: the page's top).
struct ReferenceOutlineEntry: Sendable {
    var title: String
    var page: Int
    var point: CGPoint?
}

/// How many of each kind were found and linked, for the result's banner and the developer tool.
struct ReferenceCounts: Equatable, Sendable {
    /// Equation numbers, captions and statements, bibliography entries, and numbered contents entries found.
    var equations = 0, captions = 0, entries = 0, sections = 0
    /// References found, and of those linked, by kind.
    var references: [ReferenceKind: Int] = [:]
    var linked: [ReferenceKind: Int] = [:]
    /// References left out because the PDF has its own link there that goes to the right place (or can't be judged).
    var keptPDFLinks = 0
    /// The PDF's own links that go to the wrong place: Lookup's link replaces each one (`ReferenceLink.replaces`).
    var wrongPDFLinks = 0
}

/// Every pattern and number the rules use, in one place.
enum ReferenceRules {
    /// An equation number in parentheses: "(2.3)", "(1.4.53)", "(2.3a)", "(A.1)", "(12)". Group 1: the number.
    static let equationPattern = #"\(((?:[A-Z]\.)?[0-9]{1,3}(?:\.[0-9]{1,3}){0,3}[a-z]?)\)"#
    /// An equation number without parentheses: "2.3", "12", "2.3a", "A.1".
    static let bareNumber = #"(?:[A-Z]\.)?[0-9]{1,3}(?:\.[0-9]{1,3}){0,3}[a-z]?"#
    /// "Eq. 2.3", "equation 2.3", "Eqs. 5 and 6", "Eqs. 3, 4, and 7" without parentheses. Group 1: the numbers.
    static let bareEquationPattern = #"\b(?:[Ee]qs?\.|[Ee]quations?)[ \t]*(\#(bareNumber)(?:[ \t]*(?:,|and|,[ \t]*and|&|or|to|–|—|-)[ \t]*\#(bareNumber))*)(?![0-9A-Za-z])"#
    /// A line ending in an equation number without parentheses (a PDF whose text lost them: they were drawn in a font
    /// PDFKit doesn't read). Group 1: what comes before it on the line, group 2: the number. It counts only alone or
    /// right after the equation's end (", 5", "/T0, 47", "d. 12"), not after a word ("density matrix 32") or an
    /// abbreviation ("given by Eqs. 5"): `endsEquation`.
    static let bareLabelLine = #"^(.*?)[ \t]*(\#(bareNumber))[ \t]*$"#
    /// Bare numbers count as equation numbers only in a PDF with fewer than this many in parentheses…
    static let bareWhenFewerThan = 10
    /// …and only those whose right edges line up (within this, page points) with at least `bareAlignedAtLeast` others:
    /// a column's equation numbers are set flush right; stray numbers (an integral's limits) aren't.
    static let bareAlignment: CGFloat = 1.5
    static let bareAlignedAtLeast = 3
    /// A PDF's own link to an equation is right when its place is on the page of what it names, or at
    /// most this far above it on an earlier page (page points, down through the pages): close enough that what it
    /// names shows at the top of the window, and in the link preview. Anything else is wrong, and replaced.
    static let ownLinkReach: CGFloat = 200
    /// The figure-like kinds whose own links are judged.
    static let judgedFigureKinds: Set<String> = ["figure", "table", "plate"]
    /// A figure's own link may go to the page before its caption (the figure starts there).
    static let ownLinkFigurePagesBefore = 1

    /// The top of a page (this share of its height) holds the running head and its page number: no equation numbers.
    static let runningHeadShare: CGFloat = 0.05
    /// The text just before a plain "(12)" that makes it an equation reference: an equation word, maybe after other
    /// numbers in a list ("Eqs. (3), (4) and (7)").
    static let equationWordBefore = #"(?:\b[Ee]qs?\.?|\b[Ee]quations?)\s*(?:\([^()\n]{1,12}\)\s*(?:,|and|or|&|–|—|-|to)\s*)*\z"#
    /// An equation's own number: more than this many widths of "(" right of the character before it (Sioyek's rule).
    static let gapWidths: CGFloat = 5
    /// …or alone on its line and starting right of this share of the page's width.
    static let aloneFromShare: CGFloat = 0.6
    /// How far above an equation's number a link lands, in heights of the number (the equation may start higher).
    static let equationLift: CGFloat = 3
    /// The most a number's height counts as for that (PDFKit's rect for a number can take in the equation's lines).
    static let lineHeightCap: CGFloat = 14

    /// The words of figures, tables, statements and the like, as they're written (abbreviations and plurals too).
    static let figureWords = #"Fig(?:ure)?s?|FIG(?:URE)?S?|Tables?|TABLES?|Tab|Theorems?|THEOREMS?|Thm|Lemmas?|LEMMAS?|Propositions?|PROPOSITIONS?|Prop|Corollar(?:y|ies)|COROLLAR(?:Y|IES)|Cor|Definitions?|DEFINITIONS?|Def|Examples?|EXAMPLES?|Ex|Exercises?|EXERCISES?|Problems?|PROBLEMS?|Prob|Remarks?|REMARKS?|Box(?:es)?|BOX(?:ES)?|Algorithms?|ALGORITHMS?|Alg|Plates?|PLATES?"#
    /// A number of a figure, table…: "3", "3.2", "3.2.1", "3a", "A.1".
    static let figureNumber = #"(?:[A-Z]\.)?[0-9]{1,3}(?:\.[0-9]{1,3}){0,2}[a-z]?"#
    /// The kinds, each by its full name; a word belongs to the one its letters start (Fig → figure, Thm → theorem).
    static let figureKinds = ["figure", "table", "theorem", "lemma", "proposition", "corollary", "definition", "example",
                              "exercise", "problem", "remark", "box", "algorithm", "plate"]
    /// Words whose letters aren't the start of their kind's name.
    static let figureAbbreviations = ["thm": "theorem", "tab": "table", "alg": "algorithm"]

    /// "Section 3.6", "Sec. 3.6", "§3.6", "Chapter 4", "Ch. 4", "Appendix B". Group 1: the word, 2: the number.
    static let sectionPattern = #"(?:\b(Sections?|SECTIONS?|Secs?\.|Chapters?|CHAPTERS?|Chaps?\.|Ch\.|Appendi(?:x|ces)|APPENDIX)|(§§?))[ \t]*([0-9]{1,3}(?:\.[0-9]{1,3}){0,3}(?![0-9]|\.[0-9A-Za-z])|[A-Z]\b(?!\.[0-9A-Za-z]))"#
    /// A contents entry's title that starts with its number: "3.6 The Dirac equation", "Chapter 4: …", "Appendix B …".
    static let numberedTitle = #"^\s*(?:(?:Chapter|CHAPTER|Section|SECTION|Appendix|APPENDIX|§)\s*)?([0-9]{1,3}(?:\.[0-9]{1,3}){0,3}|[A-Z](?=[\s.:]))(?:[.:)]|\s|$)"#

    /// A citation in brackets: "[12]", "[12, 15]", "[3–5]", "[Ein05]". Group 1: what's inside.
    static let citationPattern = #"\[([^\[\]\n]{1,60})\]"#
    /// One key inside: a number, or letters and a year ("Ein05", "BCS57").
    static let citationKey = #"^(?:[0-9]{1,4}|[A-Za-z][A-Za-z+'-]{0,10}[0-9]{2,4}[a-z]?)$"#
    /// A bibliography entry's bracket starts within this many characters of its line's start (Sioyek: 3).
    static let entryIndent = 3
    /// What may stand right before a bracket that's maths, not a citation ("x ∈ [0, 1]", "f[1]", "= [a, b]").
    static let mathBefore: Set<Character> = ["=", "+", "-", "−", "*", "/", "^", "_", "∈", "∉", "⊂", "⊆", "(", "<", ">", "≤",
                                            "≥", "×", "·", "∪", "∩", "|"]

    /// A Contents, List of Figures or index page: at least this many lines, and this share of them ending in a page
    /// number (or dot leaders). Nothing on such a page is a caption to go to.
    static let listMinimumLines = 6
    static let listShare = 0.5

    /// A figure's caption has more than this many of its own line heights of space above it (the figure).
    static let figureGapLines: CGFloat = 2
    /// A bibliography entry counts only on a page with at least this many, or next to one: a citation that happens
    /// to start a line ("[12] showed…") isn't one.
    static let entriesPerPage = 3
}

/// Finds a book's links, a page at a time (so a reader can let each page go), then `links()` works out where each
/// reference points.
final class ReferenceFinder {
    private struct Spot {
        let page: Int
        let rect: CGRect
    }

    private struct Caption {
        let kind: String
        let number: String
        let page: Int
        let rect: CGRect
        /// 2 for a figure's caption with a picture or a gap above it (the figure; a sentence that happens to start
        /// "Figure 4.3." has a line of text right above it), else 1.
        let strength: Int
        /// Where the space above it starts (the picture's top, or the bottom of the text line above), if known.
        let lineAbove: CGFloat?
    }

    private struct Reference {
        let kind: ReferenceKind
        /// The equation number, the figure kind + number ("figure 3.2"), the section number, or the citation key.
        let key: String
        let page: Int
        let rect: CGRect
    }

    private let outline: [(number: String, entry: ReferenceOutlineEntry)]
    private var boxes: [Int: CGRect] = [:]
    private var labels: [String: [Spot]] = [:]
    /// Numbers without parentheses alone on a line: equation numbers if the PDF has few in parentheses and they line up.
    private var bareLabels: [(key: String, spot: Spot)] = []
    private var captions: [Caption] = []
    private var entries: [String: [Spot]] = [:]
    private var references: [Reference] = []
    /// Citations waiting for the bibliography (read later in the book): each bracket's keys, all or none.
    private var citations: [[Reference]] = []
    private var ownLinks: [Int: [ReferenceOwnLink]] = [:]
    private(set) var counts = ReferenceCounts()

    private static let equation = regex(ReferenceRules.equationPattern)
    private static let bareEquation = regex(ReferenceRules.bareEquationPattern)
    private static let bareNumber = regex(ReferenceRules.bareNumber)
    private static let bareLabelLine = regex(ReferenceRules.bareLabelLine)
    private static let equationWord = regex(ReferenceRules.equationWordBefore)
    private static let figureReference = regex(#"\b(\#(ReferenceRules.figureWords))\.?[ \t]*(\#(ReferenceRules.figureNumber))(?![0-9A-Za-z]|\.[0-9A-Za-z])"#)
    private static let captionStart = regex(#"^[ \t]*(\#(ReferenceRules.figureWords))\.?[ \t]*(\#(ReferenceRules.figureNumber))(?![0-9A-Za-z]|\.[0-9A-Za-z])([ \t]*[:.—–|-]|[ \t]*$|[ \t]+\(|[ \t]+[A-Z])?"#)
    private static let section = regex(ReferenceRules.sectionPattern)
    private static let numberedTitle = regex(ReferenceRules.numberedTitle)
    private static let citation = regex(ReferenceRules.citationPattern)
    private static let citationKey = regex(ReferenceRules.citationKey)
    // Any case: a book may write "figure (9.4)" in running text.
    private static let figureWordBefore = try! NSRegularExpression(pattern: #"\b(?:\#(ReferenceRules.figureWords))\.?\s*(?:\([^()\n]{1,12}\)\s*(?:,|and|or|&|–|—|-|to)\s*)*\z"#,
                                                                   options: [.caseInsensitive])
    private static let listLine = regex(#"(?:(?:\.[ \t]*){3,}|[ \t])[0-9ivxlcIVXLC]{1,5}[ \t]*$"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are fixed: one that doesn't compile is a mistake here, caught by the checks at once.
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    init(outline: [ReferenceOutlineEntry]) {
        self.outline = outline.compactMap { entry in
            let title = entry.title as NSString
            guard let match = Self.numberedTitle.firstMatch(in: entry.title, range: NSRange(location: 0, length: title.length))
            else { return nil }
            return (title.substring(with: match.range(at: 1)), entry)
        }
        counts.sections = self.outline.count
    }

    /// Reads one page: its equation numbers, captions, bibliography entries and references.
    func add(_ page: ReferencePage) {
        let text = page.text as NSString
        boxes[page.index] = page.box
        ownLinks[page.index] = page.links
        let lines = Self.lines(of: text)
        let isList = Self.isListPage(text, lines: lines)
        var taken: [NSRange] = []   // ranges that are targets themselves (captions' words, entries' keys)

        // Captions and statements: a line starting with its word and number (not on a Contents or List page).
        if !isList {
            for (index, line) in lines.enumerated() {
                // Followed by text ("Figure 3.2 shows…"), it's a sentence, not a caption.
                guard let match = Self.captionStart.firstMatch(in: page.text, range: line),
                      match.range(at: 3).location != NSNotFound,
                      let kind = Self.figureKind(text.substring(with: match.range(at: 1))),
                      let rect = page.bounds(Self.trimmed(line, in: text)) else { continue }
                let above = Self.above(index, lines: lines, text: text, page: page, rect: rect)
                // Right under a line that runs on ("…as shown in" / "Figure 4.3."), it's a sentence going on.
                if !above.gap, Self.runsOn(Self.previousLine(index, lines: lines, text: text)) { continue }
                let isFigure = kind == "figure" || kind == "plate"
                let score = isFigure && above.gap ? 2 : 1
                let lineAbove = above.top
                captions.append(Caption(kind: kind, number: text.substring(with: match.range(at: 2)), page: page.index,
                                        rect: rect, strength: score, lineAbove: lineAbove))
                taken.append(NSUnionRange(match.range(at: 1), match.range(at: 2)))
                counts.captions += 1
            }
        }

        // Equation numbers and references to them.
        for match in Self.equation.matches(in: page.text, range: NSRange(location: 0, length: text.length)) {
            let number = text.substring(with: match.range(at: 1))
            guard let rect = page.bounds(match.range) else { continue }
            if isEquationNumber(match.range, rect: rect, in: text, page: page) {
                labels[number, default: []].append(Spot(page: page.index, rect: rect))
                counts.equations += 1
                continue
            }
            // A plain number links only after an equation word, so list items "(3)" and years "(1995)" don't.
            if !number.contains(".") && !Self.followsEquationWord(match.range.location, in: page.text) { continue }
            // "figure (9.4)": a figure's number in parentheses (Lectures on Phase Transitions…), not an equation.
            if Self.followsFigureWord(match.range.location, in: page.text) { continue }
            note(Reference(kind: .equation, key: number, page: page.index, rect: rect))
        }
        for match in Self.bareEquation.matches(in: page.text, range: NSRange(location: 0, length: text.length)) {
            for number in Self.bareNumber.matches(in: page.text, range: match.range(at: 1)) {
                guard let rect = page.bounds(number.range) else { continue }
                note(Reference(kind: .equation, key: text.substring(with: number.range), page: page.index, rect: rect))
            }
        }
        for line in lines {
            guard let match = Self.bareLabelLine.firstMatch(in: page.text, range: line),
                  Self.endsEquation(text.substring(with: match.range(at: 1))),
                  let rect = page.bounds(match.range(at: 2)),
                  rect.maxY < page.box.maxY - ReferenceRules.runningHeadShare * page.box.height else { continue }
            bareLabels.append((text.substring(with: match.range(at: 2)), Spot(page: page.index, rect: rect)))
        }

        // Figures, tables, theorems… ("Figure 3.2"), but not a caption's own words.
        for match in Self.figureReference.matches(in: page.text, range: NSRange(location: 0, length: text.length)) {
            let words = NSUnionRange(match.range(at: 1), match.range(at: 2))
            guard !taken.contains(where: { NSIntersectionRange($0, words).length > 0 }),
                  let kind = Self.figureKind(text.substring(with: match.range(at: 1))) else { continue }
            let range = text.substring(with: match.range).contains("\n") ? match.range(at: 2) : match.range
            guard let rect = page.bounds(range) else { continue }
            note(Reference(kind: .figure, key: kind + " " + text.substring(with: match.range(at: 2)), page: page.index,
                           rect: rect))
        }

        // Sections and chapters.
        for match in Self.section.matches(in: page.text, range: NSRange(location: 0, length: text.length)) {
            let range = text.substring(with: match.range).contains("\n") ? match.range(at: 3) : match.range
            guard let rect = page.bounds(range) else { continue }
            note(Reference(kind: .section, key: text.substring(with: match.range(at: 3)), page: page.index, rect: rect))
        }

        // Bibliography entries ("[12]" starting a line) and citations.
        for match in Self.citation.matches(in: page.text, range: NSRange(location: 0, length: text.length)) {
            let inside = match.range(at: 1)
            let parts = Self.citationParts(inside, in: text)
            guard !parts.isEmpty else { continue }
            // An entry starts its line and goes on with a name ("[15] X.-G. Wen"); a citation that happens to start
            // a line usually goes on with punctuation ("[15]. All…").
            if parts.count == 1, Self.startsLine(match.range.location, in: text),
               Self.letterFollows(match.range.location + match.range.length, in: text) {
                if let rect = page.bounds(match.range) {
                    entries[parts[0].key, default: []].append(Spot(page: page.index, rect: rect))
                    counts.entries += 1
                }
                continue
            }
            guard !Self.isMathBefore(match.range.location, in: text) else { continue }
            var bracket: [Reference] = []
            for part in parts {
                guard let rect = page.bounds(part.range) else { bracket = []; break }
                bracket.append(Reference(kind: .citation, key: part.key, page: page.index, rect: rect))
            }
            if !bracket.isEmpty {
                citations.append(bracket)
                counts.references[.citation, default: 0] += bracket.count
            }
        }
    }

    private func note(_ reference: Reference) {
        references.append(reference)
        counts.references[reference.kind, default: 0] += 1
    }

    /// Whether the number at `range` is an equation's own: well right of the character before it (Sioyek's rule), or
    /// alone on its line in the right part of the page.
    /// Never right after an equation word: "From Eq. (3.12)" ending its line is a reference (Morin's Special Relativity).
    private func isEquationNumber(_ range: NSRange, rect: CGRect, in text: NSString, page: ReferencePage) -> Bool {
        if Self.followsEquationWord(range.location, in: page.text) { return false }
        var before = range.location - 1
        while before >= 0, Self.isSpace(text.character(at: before)) { before -= 1 }
        if before >= 0, let first = page.bounds(NSRange(location: range.location, length: 1)),
           let previous = page.bounds(NSRange(location: before, length: 1)), first.width > 0,
           first.minX - previous.minX > ReferenceRules.gapWidths * first.width {
            return true
        }
        return Self.isAloneOnLine(range, in: text)
            && rect.minX > page.box.minX + ReferenceRules.aloneFromShare * page.box.width
    }

    /// Every link: each reference that leads somewhere, to where it leads.
    func links() -> [ReferenceLink] {
        addBareEquationNumbers()
        orderEquationNumbers()
        var found: [ReferenceLink] = []
        counts.linked = [:]
        counts.keptPDFLinks = 0
        func add(_ reference: Reference, to page: Int, _ point: CGPoint) {
            // A section starting above on the same page (a heading's own "Chapter 3") needs no link.
            if reference.kind == .section, page == reference.page, point.y >= reference.rect.minY - 5 { return }
            var replaces: CGRect?
            if let own = (ownLinks[reference.page] ?? []).first(where: { Self.overlaps($0.rect, reference.rect) }) {
                // The PDF links it itself: kept, unless it can be judged and goes to the wrong place.
                // Lookup's place far ahead while the PDF's goes back: the number the PDF means may just not be in the
                // text, and Lookup found a later one (a paper's supplement numbered again: PhysRevLett 131, 220403).
                let doubtful = page > reference.page + 1 && ownPage(own) <= reference.page
                guard let ownPage = own.targetPage, !doubtful,
                      !ownLinkIsRight(ownPage, top: own.targetTop, for: reference) else {
                    counts.keptPDFLinks += 1
                    return
                }
                replaces = Self.rounded(own.rect)
                counts.wrongPDFLinks += 1
            } else {
                counts.linked[reference.kind, default: 0] += 1
            }
            found.append(ReferenceLink(page: reference.page, rect: Self.rounded(reference.rect), kind: reference.kind,
                                       targetPage: page, targetPoint: Self.rounded(point), replaces: replaces))
        }
        for reference in references {
            switch reference.kind {
            case .equation:
                guard let spot = equationNumber(for: reference) else { continue }
                let box = boxes[spot.page] ?? spot.rect
                let height = min(spot.rect.height, ReferenceRules.lineHeightCap)
                let top = min(box.maxY, spot.rect.maxY + ReferenceRules.equationLift * height)
                add(reference, to: spot.page, CGPoint(x: box.minX, y: top))
            case .figure:
                guard let caption = caption(for: reference) else { continue }
                let box = boxes[caption.page] ?? caption.rect
                let top = caption.kind == "figure" || caption.kind == "plate"
                    ? min(box.maxY, caption.lineAbove ?? box.maxY) : min(box.maxY, caption.rect.maxY + 6)
                add(reference, to: caption.page, CGPoint(x: box.minX, y: top))
            case .section:
                guard let entry = outline.first(where: { $0.number == reference.key })?.entry else { continue }
                let box = boxes[entry.page] ?? .zero
                add(reference, to: entry.page, entry.point ?? CGPoint(x: box.minX, y: box.maxY))
            case .citation:
                break
            }
        }
        // Bibliography entries: only on pages that have several (or next to one).
        var perPage: [Int: Int] = [:]
        for spots in entries.values { for spot in spots { perPage[spot.page, default: 0] += 1 } }
        let listed = Set(perPage.filter { $0.value >= ReferenceRules.entriesPerPage }.keys)
        let bibliography = entries.mapValues { spots in
            spots.filter { listed.contains($0.page) || listed.contains($0.page - 1) || listed.contains($0.page + 1) }
        }.filter { !$0.value.isEmpty }
        // A bracket links only if every key in it is an entry ("[1, 2]" is an interval in a book without them).
        for bracket in citations where bracket.allSatisfy({ bibliography[$0.key] != nil }) {
            for reference in bracket {
                guard let spot = Self.nearest(bibliography[reference.key] ?? [], to: reference.page, preferBefore: false) else { continue }
                let box = boxes[spot.page] ?? spot.rect
                add(reference, to: spot.page, CGPoint(x: box.minX, y: min(box.maxY, spot.rect.maxY + 6)))
            }
        }
        return found
    }

    private func ownPage(_ own: ReferenceOwnLink) -> Int { own.targetPage ?? .max }

    /// Whether a PDF's own link at a reference goes to the right place: to where any of what the reference names
    /// stands (each equation with that number, each caption, each bibliography entry with that key; not only the one
    /// Lookup chose), on its page or a little above it (`ownLinkReach`). Section links aren't judged: Lookup's
    /// sections come from a table of contents, which may be the PDF's own; nor are citations or statements
    /// (`judgedFigureKinds`).
    private func ownLinkIsRight(_ ownPage: Int, top: CGFloat?, for reference: Reference) -> Bool {
        switch reference.kind {
        case .equation:
            return (labels[reference.key] ?? []).contains { reaches(ownPage, top: top, $0) }
        case .figure:
            // Only figures, tables and plates: an exercise, problem or theorem may stand both in the text and in a
            // solutions section, and which one a reference means can't be told (Mukhanov–Winitzki, Griffiths).
            let parts = reference.key.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, ReferenceRules.judgedFigureKinds.contains(parts[0]) else { return true }
            return captions.contains { caption in
                caption.kind == parts[0] && caption.number == parts[1]
                    && ownPage <= caption.page && ownPage >= caption.page - ReferenceRules.ownLinkFigurePagesBefore
            }
        case .section, .citation:
            // A bracket may link elsewhere than the bibliography on purpose (a thesis' list of its papers, each to
            // its chapter).
            return true
        }
    }

    /// Whether a place (a page, and the height at the top of the window: nil for the page's top) shows `spot`: on its
    /// page, or above it by at most `ownLinkReach` counted down through the pages between.
    private func reaches(_ page: Int, top: CGFloat?, _ spot: Spot) -> Bool {
        if page == spot.page { return true }
        guard page < spot.page, let box = boxes[page] else { return false }
        var distance = (top.map { min($0, box.maxY) } ?? box.maxY) - box.minY
        var between = page + 1
        while between < spot.page, distance <= ReferenceRules.ownLinkReach {
            distance += boxes[between]?.height ?? 0
            between += 1
        }
        distance += (boxes[spot.page]?.maxY ?? spot.rect.maxY) - spot.rect.maxY
        return distance <= ReferenceRules.ownLinkReach
    }

    /// The equation a reference goes to. A number like "2.3" is unique in a well-numbered book; where it was found
    /// twice, the one in sequence with its neighbours wins, then the nearest at or before the reference. A plain
    /// number ("(12)") is often numbered again in each chapter or section: the one in the same run of numbers
    /// (1, 2, 3… until they start again) as the reference, or none.
    private func equationNumber(for reference: Reference) -> Spot? {
        if reference.key.contains(".") {
            let spots = (labels[reference.key] ?? []).filter { inSequence.isEmpty || inSequence.contains(place($0)) }
            return Self.nearest(spots, to: reference.page, preferBefore: true)
        }
        let position = place(reference.page, reference.rect)
        guard let run = runs.lastIndex(where: { $0.start <= position }) ?? (runs.isEmpty ? nil : 0) else { return nil }
        return runs[run].spots[reference.key]
    }

    /// Where a spot is in reading order: its page, its column (in a two-column book: the left one first), then down.
    private struct Place: Hashable, Comparable {
        let page: Int
        let column: Int
        let down: CGFloat
        static func < (a: Place, b: Place) -> Bool {
            a.page != b.page ? a.page < b.page : a.column != b.column ? a.column < b.column : a.down < b.down
        }
    }

    /// Whether the book is set in two columns: a fifth of its equation numbers or more end in the page's left half
    /// (a one-column book's numbers sit at the right).
    private var twoColumns = false

    private func place(_ page: Int, _ rect: CGRect) -> Place {
        let middle = boxes[page]?.midX ?? 0
        return Place(page: page, column: twoColumns && rect.midX > middle ? 1 : 0, down: -rect.maxY)
    }

    private func place(_ spot: Spot) -> Place { place(spot.page, spot.rect) }

    /// The dotted equation numbers that are in sequence (the longest sequence going up through the book), worked out once
    /// all pages are read; empty when under 90% are, as in a book numbered some other way.
    private var inSequence: Set<Place> = []
    /// Plain equation numbers in runs: 1, 2, 3… until the numbers start again.
    private var runs: [(start: Place, spots: [String: Spot])] = []

    /// A PDF that lost its numbers' parentheses (fewer than `bareWhenFewerThan` found): its bare numbers alone on a
    /// line count, where their right edges line up with others' (a column's flush-right equation numbers).
    private func addBareEquationNumbers() {
        guard counts.equations < ReferenceRules.bareWhenFewerThan, !bareLabels.isEmpty else { return }
        let edges = bareLabels.map { $0.spot.rect.maxX }
        for (key, spot) in bareLabels {
            let aligned = edges.filter { abs($0 - spot.rect.maxX) <= ReferenceRules.bareAlignment }.count
            guard aligned >= ReferenceRules.bareAlignedAtLeast else { continue }
            labels[key, default: []].append(spot)
            counts.equations += 1
        }
        bareLabels = []
    }

    private func orderEquationNumbers() {
        let all = labels.values.flatMap { $0 }
        let left = all.filter { $0.rect.maxX < (boxes[$0.page]?.midX ?? 0) }.count
        twoColumns = !all.isEmpty && left * 5 >= all.count
        let dotted = labels.filter { $0.key.contains(".") }.flatMap { key, spots in spots.map { (key, $0) } }
            .sorted { place($0.1) < place($1.1) }
        let keep = Self.longestRising(dotted.map { Self.numberParts($0.0) })
        inSequence = keep.count * 10 >= dotted.count * 9 ? Set(keep.map { place(dotted[$0].1) }) : []
        runs = []
        var plain = labels.filter { !$0.key.contains(".") }.flatMap { key, spots in spots.map { (key, $0) } }
            .sorted { place($0.1) < place($1.1) }
        // Numbered once through the book (90% in one rising sequence): the few out of sequence are strays, which
        // would otherwise start a run of their own and cut the book in two.
        let rising = Self.longestRising(plain.map { Self.numberParts($0.0) })
        if rising.count * 10 >= plain.count * 9 { plain = rising.map { plain[$0] } }
        var last: [Double]?
        for (key, spot) in plain {
            let parts = Self.numberParts(key)
            if last == nil || parts.lexicographicallyPrecedes(last!) || parts == last! {
                runs.append((place(spot), [:]))
            }
            if runs[runs.count - 1].spots[key] == nil { runs[runs.count - 1].spots[key] = spot }
            last = parts
        }
    }

    /// An equation number as numbers to compare: "2.3a" → [2, 3.01], "A.1" → [1001, 1].
    static func numberParts(_ number: String) -> [Double] {
        number.split(separator: ".").map { part in
            if let letter = part.first, letter.isLetter, part.count == 1 {
                return 1000 + Double(letter.unicodeScalars.first!.value)
            }
            let digits = part.prefix { $0.isNumber }
            let suffix = part.dropFirst(digits.count).first.map { Double($0.unicodeScalars.first!.value % 100) / 100 } ?? 0
            return (Double(digits) ?? 0) + suffix
        }
    }

    /// The indices of the longest sequence that never goes down (patience sorting).
    static func longestRising(_ values: [[Double]]) -> [Int] {
        var tails: [Int] = []          // index of the last value of the best sequence of each length
        var previous = [Int](repeating: -1, count: values.count)
        for (index, value) in values.enumerated() {
            var low = 0, high = tails.count
            while low < high {   // the first tail greater than value
                let middle = (low + high) / 2
                if value.lexicographicallyPrecedes(values[tails[middle]]) { high = middle } else { low = middle + 1 }
            }
            if low > 0 { previous[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var chain: [Int] = []
        var index = tails.last ?? -1
        while index >= 0 { chain.append(index); index = previous[index] }
        return chain.reversed()
    }

    /// The caption a figure reference goes to: of its kind and number, the most caption-like, then the nearest.
    /// "Ex." may be an example or an exercise: examples first.
    private func caption(for reference: Reference) -> Caption? {
        let parts = reference.key.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        var kinds = [parts[0]]
        if parts[0] == "example" { kinds.append("exercise") }
        for kind in kinds {
            let candidates = captions.filter { $0.kind == kind && $0.number == parts[1] }
            guard let best = candidates.map(\.strength).max() else { continue }
            let strongest = candidates.filter { $0.strength == best }
            return strongest.min { abs($0.page - reference.page) < abs($1.page - reference.page) }
        }
        return nil
    }

    // MARK: Pieces (static, for the checks too)

    /// The kind a figure word belongs to ("Fig." → figure, "Thm" → theorem, "Ex" → example), nil if none.
    static func figureKind(_ word: String) -> String? {
        var letters = word.lowercased().filter(\.isLetter)
        if let full = ReferenceRules.figureAbbreviations[letters] { return full }
        if letters.hasSuffix("ies") { letters = String(letters.dropLast(3)) + "y" }
        else if letters.hasSuffix("es"), letters.count > 3, ReferenceRules.figureKinds.contains(String(letters.dropLast(2))) {
            letters = String(letters.dropLast(2))
        } else if letters.hasSuffix("s"), letters.count > 3 { letters = String(letters.dropLast()) }
        guard letters.count >= 2 else { return nil }
        return ReferenceRules.figureKinds.first { $0.hasPrefix(letters) }
    }

    /// The nearest spot to `page`: with `preferBefore`, the nearest at or before it first (an equation numbered again
    /// in a later chapter); otherwise the nearest at or after it first (a bibliography after the citation).
    static func nearestPage(_ pages: [Int], to page: Int, preferBefore: Bool) -> Int? {
        let side = pages.filter { preferBefore ? $0 <= page : $0 >= page }
        let pool = side.isEmpty ? pages : side
        return pool.min { abs($0 - page) < abs($1 - page) }
    }

    private static func nearest(_ spots: [Spot], to page: Int, preferBefore: Bool) -> Spot? {
        guard let chosen = nearestPage(spots.map(\.page), to: page, preferBefore: preferBefore) else { return nil }
        return spots.first { $0.page == chosen }
    }

    /// Each line of `text` (without its line break), as ranges.
    static func lines(of text: NSString) -> [NSRange] {
        var lines: [NSRange] = []
        var start = 0
        for index in 0..<text.length {
            let unit = text.character(at: index)
            if unit == 10 || unit == 13 {
                lines.append(NSRange(location: start, length: index - start))
                start = index + 1
            }
        }
        if start < text.length { lines.append(NSRange(location: start, length: text.length - start)) }
        return lines
    }

    /// Whether a page is a Contents, List of Figures or index page: most of its lines end in a page number.
    static func isListPage(_ text: NSString, lines: [NSRange]) -> Bool {
        let filled = lines.filter { !text.substring(with: $0).trimmingCharacters(in: .whitespaces).isEmpty }
        guard filled.count >= ReferenceRules.listMinimumLines else { return false }
        let ending = filled.filter { listLine.firstMatch(in: text as String, range: $0) != nil }.count
        return Double(ending) >= Double(filled.count) * ReferenceRules.listShare
    }

    /// `line` without the spaces at its ends.
    private static func trimmed(_ line: NSRange, in text: NSString) -> NSRange {
        var start = line.location, end = line.location + line.length
        while start < end, isSpace(text.character(at: start)) { start += 1 }
        while end > start, isSpace(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    /// The text of the nearest line before line `index` that has any.
    private static func previousLine(_ index: Int, lines: [NSRange], text: NSString) -> String {
        var other = index - 1
        while other >= 0 {
            let line = text.substring(with: lines[other]).trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return line }
            other -= 1
        }
        return ""
    }

    /// Whether a line ends mid-sentence: with a lowercase letter, a comma or a hyphen.
    static func runsOn(_ line: String) -> Bool {
        guard let last = line.last else { return false }
        return last.isLowercase || [",", "-", "–"].contains(last)
    }

    /// What's above line `index` (a caption at `rect`): a picture (PDFKit gives "\u{FFFC}" for one) or nothing at
    /// all on the page counts as a gap, as does a text line well above; `top` is where that space starts. A previous
    /// line that isn't above it (another column) says nothing: no gap.
    private static func above(_ index: Int, lines: [NSRange], text: NSString, page: ReferencePage,
                              rect: CGRect) -> (gap: Bool, top: CGFloat?) {
        var other = index - 1
        var picture: CGRect?
        while other >= 0 {
            let range = trimmed(lines[other], in: text)
            other -= 1
            guard range.length > 0 else { continue }
            let line = text.substring(with: range)
            if line.unicodeScalars.allSatisfy({ $0 == "\u{FFFC}" || $0 == " " }) {
                picture = picture ?? page.bounds(range)
                continue
            }
            if picture != nil { break }
            guard let previous = page.bounds(range), previous.minY > rect.maxY else { return (false, nil) }
            return (previous.minY - rect.maxY > ReferenceRules.figureGapLines * rect.height, previous.minY)
        }
        if let picture { return (true, picture.maxY > rect.maxY ? picture.maxY : nil) }
        return (true, nil)   // the first line on the page
    }

    static func isSpace(_ unit: unichar) -> Bool { unit == 32 || unit == 9 || unit == 10 || unit == 13 || unit == 0xA0 }

    /// Only spaces between the line's start and `location`.
    static func startsLine(_ location: Int, in text: NSString, within: Int = ReferenceRules.entryIndent) -> Bool {
        var index = location - 1, seen = 0
        while index >= 0 {
            let unit = text.character(at: index)
            if unit == 10 || unit == 13 { return true }
            guard unit == 32 || unit == 9 || unit == 0xA0 else { return false }
            seen += 1
            if seen > within { return false }
            index -= 1
        }
        return true
    }

    /// Whether what comes before a bare number on its line lets it be an equation's number: nothing, or the end of an
    /// equation (punctuation or a symbol: not a letter or a digit), but not an abbreviation's full stop ("Eqs.", "Ref.";
    /// a one-letter "d." or "n." is maths).
    static func endsEquation(_ before: String) -> Bool {
        let text = before.trimmingCharacters(in: .whitespaces)
        guard let last = text.last else { return true }
        guard !last.isLetter, !last.isNumber else { return false }
        if last == "." {
            let word = text.dropLast().reversed().prefix { $0.isLetter }
            if word.count >= 2 { return false }
        }
        return true
    }

    /// Whether the first thing after `location` (past spaces and line breaks) is a letter.
    static func letterFollows(_ location: Int, in text: NSString) -> Bool {
        var index = location
        while index < text.length, isSpace(text.character(at: index)) { index += 1 }
        guard index < text.length else { return false }
        return text.substring(with: text.rangeOfComposedCharacterSequence(at: index)).first?.isLetter ?? false
    }

    /// Only spaces between `range` and its line's start and end.
    static func isAloneOnLine(_ range: NSRange, in text: NSString) -> Bool {
        guard startsLine(range.location, in: text, within: .max) else { return false }
        var index = range.location + range.length
        while index < text.length {
            let unit = text.character(at: index)
            if unit == 10 || unit == 13 { return true }
            guard unit == 32 || unit == 9 || unit == 0xA0 else { return false }
            index += 1
        }
        return true
    }

    /// Whether the text before `location` ends with an equation word ("Eq.", "eqs. (3), (4) and", "equation").
    static func followsEquationWord(_ location: Int, in text: String) -> Bool {
        let from = max(0, location - 60)
        let before = (text as NSString).substring(with: NSRange(location: from, length: location - from))
        return equationWord.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) != nil
    }

    /// Whether the text before `location` ends with a figure word ("figure ", "Fig.", "figures (2.9) and").
    static func followsFigureWord(_ location: Int, in text: String) -> Bool {
        let from = max(0, location - 60)
        let before = (text as NSString).substring(with: NSRange(location: from, length: location - from))
        return figureWordBefore.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) != nil
    }

    /// What's right before a bracket at `location` makes it maths: an operator, a digit or a one-letter name touching
    /// it ("f[1]", "2[3]"; a word touching it, "theory[12]", is a citation).
    static func isMathBefore(_ location: Int, in text: NSString) -> Bool {
        guard location > 0 else { return false }
        let touchingRange = text.rangeOfComposedCharacterSequence(at: location - 1)
        if let character = text.substring(with: touchingRange).first {
            if character.isNumber || ReferenceRules.mathBefore.contains(character) { return true }
            if character.isLetter {
                guard touchingRange.location > 0 else { return true }
                let before = text.substring(with: text.rangeOfComposedCharacterSequence(at: touchingRange.location - 1)).first
                return !(before?.isLetter ?? false)
            }
        }
        var index = location - 1
        while index >= 0, isSpace(text.character(at: index)) { index -= 1 }
        guard index >= 0 else { return false }
        let previous = text.substring(with: text.rangeOfComposedCharacterSequence(at: index))
        return previous.first.map { ReferenceRules.mathBefore.contains($0) } ?? false
    }

    /// The keys inside a citation's brackets with their ranges: "12, 15" → 12 and 15; "3–5" → 3 and 5. Empty if
    /// any part isn't a key (then it isn't a citation).
    static func citationParts(_ inside: NSRange, in text: NSString) -> [(key: String, range: NSRange)] {
        var parts: [(String, NSRange)] = []
        var start = inside.location
        let end = inside.location + inside.length
        func take(_ range: NSRange) -> Bool {
            let piece = trimmed(range, in: text)
            guard piece.length > 0 else { return false }
            let string = text.substring(with: piece)
            for dash in ["–", "—", "-"] where string.contains(dash) && string.first?.isNumber == true {
                let ends = string.components(separatedBy: dash)
                guard ends.count == 2 else { return false }
                let first = (ends[0] as NSString).length
                return take(NSRange(location: piece.location, length: first))
                    && take(NSRange(location: piece.location + first + 1, length: piece.length - first - 1))
            }
            guard citationKey.firstMatch(in: string, range: NSRange(location: 0, length: piece.length)) != nil else { return false }
            parts.append((string, piece))
            return true
        }
        for index in inside.location...end {
            let unit = index < end ? text.character(at: index) : 44
            guard unit == 44 || unit == 59 else { continue }   // , ;
            guard take(NSRange(location: start, length: index - start)) else { return [] }
            start = index + 1
        }
        return parts.map { (key: $0.0, range: $0.1) }
    }

    /// Whether two rects share at least a third of the smaller one.
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        guard !common.isNull, !common.isEmpty else { return false }
        return common.width * common.height >= min(a.width * a.height, b.width * b.height) / 3
    }

    private static func rounded(_ rect: CGRect) -> CGRect {
        CGRect(x: round2(rect.minX), y: round2(rect.minY), width: round2(rect.width), height: round2(rect.height))
    }

    private static func rounded(_ point: CGPoint) -> CGPoint { CGPoint(x: round2(point.x), y: round2(point.y)) }
    private static func round2(_ value: CGFloat) -> CGFloat { (value * 100).rounded() / 100 }
}
