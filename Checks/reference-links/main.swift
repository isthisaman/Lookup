import Foundation
@testable import Lookup

// Window-free checks for Lookup's own links (ReferenceFinder.swift): made-up pages, each line made of pieces placed
// at given x positions (each character 0.5 × the font size wide), so every rule and guard can be tried on its own.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let box = CGRect(x: 0, y: 0, width: 612, height: 792)

/// A line: pieces of text, each starting at its x; the line's top is at `y`, its height `size`.
struct Line {
    var pieces: [(String, CGFloat)]
    var y: CGFloat
    var size: CGFloat = 10
    init(_ text: String, x: CGFloat = 72, y: CGFloat, size: CGFloat = 10) { pieces = [(text, x)]; self.y = y; self.size = size }
    init(_ pieces: [(String, CGFloat)], y: CGFloat, size: CGFloat = 10) { self.pieces = pieces; self.y = y; self.size = size }
}

/// A page from lines: its text (pieces joined by a space, lines by line breaks) and every character's rect.
func page(_ index: Int, _ lines: [Line], links: [ReferenceOwnLink] = []) -> ReferencePage {
    var text = ""
    var rects: [CGRect?] = []
    for (number, line) in lines.enumerated() {
        if number > 0 { text += "\n"; rects.append(nil) }
        for (piece, (string, x)) in line.pieces.enumerated() {
            if piece > 0 { text += " "; rects.append(nil) }
            var left = x
            for unit in string.utf16 {
                _ = unit
                rects.append(CGRect(x: left, y: line.y - line.size, width: line.size / 2, height: line.size))
                left += line.size / 2
            }
            text += string
        }
    }
    let all = rects
    return ReferencePage(index: index, text: text, box: box, links: links) { range in
        let found = all[range.location..<min(all.count, range.location + range.length)].compactMap { $0 }
        guard var union = found.first else { return nil }
        for rect in found.dropFirst() { union = union.union(rect) }
        return union
    }
}

func find(_ pages: [ReferencePage], outline: [ReferenceOutlineEntry] = []) -> ([ReferenceLink], ReferenceFinder) {
    let finder = ReferenceFinder(outline: outline)
    for page in pages { finder.add(page) }
    return (finder.links(), finder)
}

func linkTargets(_ links: [ReferenceLink], from page: Int) -> [Int] {
    links.filter { $0.page == page }.map(\.targetPage)
}

// MARK: Equations

do {
    let pages = [
        page(0, [Line("Some text before the equation.", y: 700),
                 Line([("E = mc2", 200), ("(2.3)", 480)], y: 680),            // well right of the equation: its number
                 Line("(2.4)", x: 480, y: 660),                                // alone at the right: its number
                 Line("(2.5)", x: 100, y: 640)]),                              // alone at the left: not one
        page(1, [Line("As (2.3) shows, and from (2.4), and (2.5) and (2.6).", y: 700)]),
    ]
    let (links, finder) = find(pages)
    check("a number well right of the text before it is an equation's own", finder.counts.equations == 2, "\(finder.counts.equations)")
    let fromPage1 = links.filter { $0.page == 1 }
    check("references in the text link to the equations", fromPage1.count == 2 && fromPage1.allSatisfy { $0.targetPage == 0 },
          "\(fromPage1.map { ($0.targetPage, $0.rect.minX) })")
    check("a number alone on the left isn't an equation's own, and nothing links to a missing one",
          !links.contains { $0.page == 1 && $0.rect.minX > 240 })
    if let link = fromPage1.first {
        check("lands a little above the number's line", link.targetPoint.y > 680 && link.targetPoint.y <= 680 + 3 * 10 + 0.01 && link.targetPoint.x == 0,
              "\(link.targetPoint)")
        check("the link covers the reference", link.rect.minX == 72 + 3 * 5 && abs(link.rect.width - 25) < 0.01, "\(link.rect)")
        check("an equation link is of kind equation", link.kind == .equation)
    }
}

do {   // Plain numbers: only after an equation word; runs of numbers that start again.
    let pages = [
        page(0, [Line([("a = b", 200), ("(1)", 480)], y: 700), Line([("c = d", 200), ("(2)", 480)], y: 680),
                 Line([("e = f", 200), ("(3)", 480)], y: 660)]),
        page(1, [Line("By Eq. (2), and also (2), in 1995 (1995). Eqs. (1), (3) and (2) agree.", y: 700),
                 Line("Equation 3 too.", y: 680)]),
        page(2, [Line([("g = h", 200), ("(1)", 480)], y: 700), Line([("i = j", 200), ("(2)", 480)], y: 680)]),
        page(3, [Line("From Eq. (2) and Eq. (3) here.", y: 700)]),
    ]
    let (links, _) = find(pages)
    let page1 = links.filter { $0.page == 1 }
    check("a plain number links only after an equation word (not a year or a bare (2))", page1.count == 5,
          "\(page1.map { ($0.rect.minX, $0.targetPage) })")
    check("a list after one word links each number", page1.filter { $0.rect.minY >= 689 && $0.rect.minX > 300 }.count == 3)
    check("\"Equation 3\" without parentheses links", page1.contains { $0.rect.minY < 690 })
    check("numbers starting again: a reference goes to its own run's", linkTargets(links, from: 3) == [2],
          "\(linkTargets(links, from: 3)) (Eq. (3) isn't in the second run: no link)")
    check("references in the first run go there", page1.allSatisfy { $0.targetPage == 0 })
}

do {   // A dotted number found twice: the one in sequence wins.
    var pages: [ReferencePage] = []
    var labelled: [Line] = []
    for k in 1...20 { labelled.append(Line([("x = y", 200), ("(1.\(k))", 480)], y: 760 - CGFloat(k) * 18)) }
    pages.append(page(0, labelled))
    var later: [Line] = []
    for k in 1...20 { later.append(Line([("x = y", 200), ("(5.\(k))", 480)], y: 760 - CGFloat(k) * 18)) }
    later.insert(Line([("stray = 1", 200), ("(1.7)", 480)], y: 395), at: 10)   // out of sequence among chapter 5's
    pages.append(page(1, later))
    pages.append(page(2, [Line("Recall (1.7).", y: 700)]))
    let (links, finder) = find(pages)
    check("41 numbers found", finder.counts.equations == 41, "\(finder.counts.equations)")
    check("the copy out of sequence loses to the one in sequence, though nearer", linkTargets(links, from: 2) == [0],
          "\(linkTargets(links, from: 2))")
}

do {   // A PDF whose text lost the parentheses around its equation numbers (they were in a font PDFKit can't read):
       // two columns, numbers set flush right at each column's edge (296 and 560), after the equation's punctuation.
    func label(_ number: String, right edge: CGFloat, y: CGFloat, before: String = ",") -> Line {
        let x = edge - CGFloat(number.count) * 5
        return Line([("I MN n", edge - 150), ("\(before) \(number)", x - 10)], y: y)
    }
    let pages = [
        page(0, [Line("2346 55", y: 770),                                   // the running head: not an equation's
                 label("5", right: 296, y: 600), label("6", right: 296, y: 560), Line("0", x: 160, y: 520),   // an integral's limit
                 label("7", right: 296, y: 300, before: "."),
                 Line([("currents given by Eqs.", 72), ("5", 291)], y: 250),   // a reference ending a line, flush right
                 Line([("the density matrix", 72), ("32", 286)], y: 230),      // a footnote mark ending a line
                 label("8", right: 560, y: 700), label("9", right: 560, y: 650), label("10", right: 560, y: 600)]),
        page(1, [Line("From Eqs. 5 and 6, and Eq. 9, and Eqs. 7, 8 and 32 we see.", y: 700)]),
    ]
    let (links, finder) = find(pages)
    check("no parentheses: numbers lined up at a column's edge after the equation's end are its numbers",
          finder.counts.equations == 6, "\(finder.counts.equations)")
    let targets = links.filter { $0.page == 1 }.map(\.targetPage)
    check("…and every number in \"Eqs. 5 and 6\" links (not the running head, a limit, a reference or a footnote mark)",
          targets.count == 5 && targets.allSatisfy { $0 == 0 }, "\(targets)")
    let order = links.filter { $0.page == 1 }.map { $0.targetPoint.y }
    check("two columns are read left column first (one numbering, no restarts)", order.count == 5, "\(order)")
}

do {   // A PDF with its numbers in parentheses never takes bare ones.
    var lines: [Line] = []
    for k in 1...10 { lines.append(Line([("x = y", 200), ("(\(k))", 480)], y: 760 - CGFloat(k) * 18)) }
    for k in 11...14 { lines.append(Line([("x = y", 200), (", \(k)", 490)], y: 560 - CGFloat(k - 10) * 18)) }
    let (_, finder) = find([page(0, lines), page(1, [Line("By Eq. 12.", y: 700)])])
    check("numbers in parentheses: bare ones aren't taken", finder.counts.equations == 10, "\(finder.counts.equations)")
}

check("what may come before a bare equation number", ReferenceFinder.endsEquation("") && ReferenceFinder.endsEquation("I MN n ,")
      && ReferenceFinder.endsEquation("P n ,T,B d.") && ReferenceFinder.endsEquation("/T0,")
      && !ReferenceFinder.endsEquation("given by Eqs.") && !ReferenceFinder.endsEquation("density matrix")
      && !ReferenceFinder.endsEquation("2346") && !ReferenceFinder.endsEquation("see Ref."))

// MARK: Figures, tables and the like

check("figure words", ReferenceFinder.figureKind("Fig.") == "figure" && ReferenceFinder.figureKind("Figs") == "figure"
      && ReferenceFinder.figureKind("FIGURE") == "figure" && ReferenceFinder.figureKind("Thm") == "theorem"
      && ReferenceFinder.figureKind("Tab") == "table" && ReferenceFinder.figureKind("Corollaries") == "corollary"
      && ReferenceFinder.figureKind("Boxes") == "box" && ReferenceFinder.figureKind("Ex") == "example"
      && ReferenceFinder.figureKind("Section") == nil && ReferenceFinder.figureKind("F") == nil)

do {
    let pages = [
        page(0, [Line("\u{FFFC}", x: 100, y: 700, size: 200),                    // a picture
                 Line("Figure 3.2: The potential.", y: 480),
                 Line("Text below it.", y: 460)]),
        page(1, [Line("See Fig. 3.2 and Figure 3.2, and Table 1.", y: 700),
                 Line("Figure 3.2 shows it again in a sentence.", y: 680),      // a sentence, not a caption
                 Line("which is plotted in", y: 660),
                 Line("Figure 3.2.", y: 650),                                    // a sentence going on
                 Line("Table 1. Values.", y: 600)]),                             // a table's caption
    ]
    let (links, finder) = find(pages)
    check("only real captions count (not a sentence starting with the words)", finder.counts.captions == 2, "\(finder.counts.captions)")
    let figures = links.filter { $0.kind == .figure && $0.targetPage == 0 }
    // "Fig. 3.2", "Figure 3.2,", the sentence "Figure 3.2 shows…" and the one going on, "Figure 3.2.": all references.
    check("figure references link to the caption's page", figures.count == 4, "\(links.map { ($0.page, $0.rect.minY, $0.targetPage) })")
    check("a figure's link lands at the picture's top", figures.first.map { abs($0.targetPoint.y - 700) < 0.01 } == true,
          "\(figures.first.map { "\($0.targetPoint)" } ?? "none")")
    check("a table's link lands just above its caption",
          links.contains { $0.kind == .figure && $0.targetPage == 1 && abs($0.targetPoint.y - 606) < 0.01 })
    check("a caption's own words aren't a link", !links.contains { $0.page == 0 })
}

do {   // A List of Figures page is never a target.
    var list: [Line] = []
    for k in 1...8 { list.append(Line("Figure 1.\(k) A picture of something . . . . \(10 + k)", y: 700 - CGFloat(k) * 14)) }
    let pages = [page(0, list), page(1, [Line("As in Figure 1.3.", y: 700)])]
    let (links, finder) = find(pages)
    check("a List of Figures page gives no captions", finder.counts.captions == 0 && links.isEmpty, "\(finder.counts.captions)")
}

// MARK: Sections

do {
    let outline = [ReferenceOutlineEntry(title: "3 Spinors", page: 4, point: CGPoint(x: 72, y: 760)),
                   ReferenceOutlineEntry(title: "3.6 The Dirac equation", page: 5, point: CGPoint(x: 72, y: 500)),
                   ReferenceOutlineEntry(title: "Appendix B Integrals", page: 9, point: nil),
                   ReferenceOutlineEntry(title: "Preface", page: 0, point: nil)]
    let pages = [
        page(1, [Line("See Section 3.6, Sec. 3.6, §3.6, Chapter 3, Appendix B and Section 20.A and Section 7.", y: 700)]),
        page(4, [Line("Chapter 3", y: 740, size: 20), Line("In Chapter 3 we", y: 700)]),
    ]
    let (links, finder) = find(pages, outline: outline)
    check("numbered contents entries", finder.counts.sections == 3, "\(finder.counts.sections)")
    let sections = linkTargets(links, from: 1)
    check("section, chapter and appendix references go to their entries", sections == [5, 5, 5, 4, 9], "\(sections)")
    check("\"Section 20.A\" isn't read as section 20, and a missing section isn't linked", sections.count == 5)
    check("a heading's own number on its page isn't a link", linkTargets(links, from: 4).isEmpty, "\(linkTargets(links, from: 4))")
    if let link = links.first(where: { $0.targetPage == 5 }) {
        check("goes to the entry's own spot", link.targetPoint == CGPoint(x: 72, y: 500), "\(link.targetPoint)")
    }
}

// MARK: Citations

check("citation parts", ReferenceFinder.citationParts(NSRange(location: 1, length: 6), in: "[12, 15]").map(\.key) == ["12", "15"]
      && ReferenceFinder.citationParts(NSRange(location: 1, length: 3), in: "[3–5]").map(\.key) == ["3", "5"]
      && ReferenceFinder.citationParts(NSRange(location: 1, length: 5), in: "[Ein05]").map(\.key) == ["Ein05"]
      && ReferenceFinder.citationParts(NSRange(location: 1, length: 4), in: "[a, b]").isEmpty
      && ReferenceFinder.citationParts(NSRange(location: 1, length: 5), in: "[−1, 1]").isEmpty)

do {
    let bibliography = page(9, [Line("[1] A. Author, A paper (1990).", y: 700), Line("[2] B. Author, Another (1991).", y: 680),
                                Line("[3] C. Author, A third (1992).", y: 660), Line("[Ein05] A. Einstein (1905).", y: 640)])
    let pages = [
        page(1, [Line("Known [1, 3] and [2–3] and [Ein05], also theory[1].", y: 700),
                 Line("The interval x ∈ [1, 2], the value f[1], and = [1, 3].", y: 680),
                 Line("Not all known [1, 7].", y: 660),
                 Line("[2]. A citation that starts a line.", y: 640)]),
        page(5, [Line("[1] A lone line that looks like an entry.", y: 700)]),
        bibliography,
    ]
    let (links, finder) = find(pages)
    let cited = links.filter { $0.kind == .citation && $0.page == 1 }
    let firstLine = cited.filter { $0.rect.minY >= 689 }
    check("citations link each key to its entry", firstLine.count == 6 && cited.allSatisfy { $0.targetPage == 9 },
          "\(cited.map { ($0.rect.minX, $0.rect.minY, $0.targetPage) })")
    check("maths in brackets and partly unknown brackets don't link", !cited.contains { $0.rect.minY > 640 && $0.rect.minY < 689 })
    check("a citation that starts a line still links", cited.contains { $0.rect.minY < 640 })
    check("…but isn't an entry, nor is a lone entry-like line elsewhere",
          finder.counts.entries == 5 && !links.contains { $0.targetPage == 5 }, "\(finder.counts.entries)")
    if let first = cited.first {
        check("lands just above the entry", abs(first.targetPoint.y - 706) < 0.01, "\(first.targetPoint)")
    }
}

// MARK: The PDF's own links

do {
    let pages = [page(0, [Line([("E = mc2", 200), ("(2.3)", 480)], y: 680)]),
                 page(1, [Line("As (2.3) shows.", y: 700)], links: [ReferenceOwnLink(rect: CGRect(x: 80, y: 688, width: 30, height: 14))])]
    let (links, finder) = find(pages)
    check("no link where the PDF has its own", links.isEmpty && finder.counts.keptPDFLinks == 1,
          "\(links.count) links, \(finder.counts.keptPDFLinks) kept")
}

// The PDF's own links are checked: one that goes where the equation, figure or entry it names isn't is replaced.
let ownRect = CGRect(x: 80, y: 688, width: 30, height: 14)       // over "(2.3)" in "As (2.3) shows." at y 700
func own(_ page: Int?, top: CGFloat? = nil, rect: CGRect = ownRect) -> ReferenceOwnLink {
    ReferenceOwnLink(rect: rect, targetPage: page, targetTop: top)
}
do {
    // (2.3) near the top of page 2; references on page 3, each with the PDF's own link going somewhere else.
    func equationBook(_ link: ReferenceOwnLink) -> ([ReferenceLink], ReferenceFinder) {
        find([page(0, [Line("Words.", y: 700)]), page(1, [Line("Words.", y: 700)]),
              page(2, [Line([("E = mc2", 200), ("(2.3)", 480)], y: 760)]),
              page(3, [Line("As (2.3) shows.", y: 700)], links: [link])])
    }
    var (links, finder) = equationBook(own(2, top: 780))
    check("an own link to the equation's page is kept", links.isEmpty && finder.counts.keptPDFLinks == 1
          && finder.counts.wrongPDFLinks == 0, "\(links)")
    (links, finder) = equationBook(own(1, top: 100))
    check("…as is one a little above it, on the page before (200pt reach)", links.isEmpty && finder.counts.keptPDFLinks == 1,
          "\(links)")
    (links, finder) = equationBook(own(1, top: 500))
    check("one too far above it is replaced", links.count == 1 && links[0].replaces == ownRect && links[0].targetPage == 2
          && finder.counts.wrongPDFLinks == 1 && finder.counts.keptPDFLinks == 0, "\(links)")
    (links, finder) = equationBook(own(0))
    check("…as is one two pages early (the page's top)", links.first?.replaces == ownRect && links.first?.targetPage == 2,
          "\(links)")
    (links, finder) = equationBook(own(3, top: 700))
    check("…and one to a later page", links.first?.replaces == ownRect, "\(links)")
    (links, finder) = find([page(0, [Line("As (7) shows, by Eq. (7).", y: 700)], links: [own(0, top: 700)]),
                            page(1, [Line("Words.", y: 700)]), page(2, [Line("Words.", y: 700)]),
                            page(3, [Line([("x = y", 200), ("(7)", 480)], y: 600)])])
    check("one going back while Lookup's number is pages ahead is kept (the PDF's may just not be in the text)",
          links.allSatisfy { $0.replaces == nil } && finder.counts.wrongPDFLinks == 0, "\(links)")
    (links, finder) = equationBook(own(nil))
    check("a web link (nowhere in the PDF) isn't judged", links.isEmpty && finder.counts.keptPDFLinks == 1)
    check("a replacement counts as wrong, not as Lookup's own link", (finder.counts.linked[.equation] ?? 0) == 0)
    (links, finder) = find([page(0, [Line([("E = mc2", 200), ("(2.3)", 480)], y: 680)]),
                            page(1, [Line([("F = ma", 200), ("(2.3)", 480)], y: 680)]),
                            page(2, [Line("As (2.3) shows.", y: 700)], links: [own(0, top: 700)])])
    check("an own link to any equation with that number is kept", links.isEmpty && finder.counts.keptPDFLinks == 1, "\(links)")
}
do {
    // Figure 3.2's caption on page 3; "Fig. 3.2" on page 5.
    let figure = CGRect(x: 90, y: 688, width: 44, height: 14)
    func figureBook(_ target: Int) -> ([ReferenceLink], ReferenceFinder) {
        find([page(0, [Line("Words.", y: 700)]), page(1, [Line("Words.", y: 700)]), page(2, [Line("Words.", y: 700)]),
              page(3, [Line("Figure 3.2: The potential.", y: 480)]), page(4, [Line("Words.", y: 700)]),
              page(5, [Line("See Fig. 3.2 here.", y: 700)], links: [own(target, top: 700, rect: figure)])])
    }
    check("an own figure link to the caption's page, or the page before, is kept",
          figureBook(3).0.isEmpty && figureBook(2).0.isEmpty)
    let (links, finder) = figureBook(1)
    check("…one further away is replaced", links.count == 1 && links[0].replaces == figure && links[0].targetPage == 3
          && finder.counts.wrongPDFLinks == 1, "\(links)")
}
do {
    // Entries [1]–[3] on page 9; "[2]" cited on page 8, the PDF's link going to page 4.
    let cite = CGRect(x: 100, y: 688, width: 17, height: 14)
    let entries = page(9, [Line("[1] A. Author, Book.", y: 700), Line("[2] B. Author, Book.", y: 680),
                           Line("[3] C. Author, Book.", y: 660)])
    let blank = (0..<8).map { page($0, [Line("Words.", y: 700)]) }
    var (links, _) = find(blank + [page(8, [Line("As in [2] we see.", y: 700)], links: [own(4, top: 700, rect: cite)]), entries])
    check("an own citation link is kept wherever it goes (a thesis' list of its papers links to chapters)", links.isEmpty,
          "\(links)")
}
do {
    // Sections aren't judged: Lookup's come from a table of contents, perhaps the PDF's own.
    let section = CGRect(x: 72, y: 688, width: 60, height: 14)
    let (links, finder) = find([page(0, [Line("Words.", y: 700)]), page(6, [Line("3.1 Waves", y: 700)]),
                                page(7, [Line("Section 3.1 says so.", y: 700)], links: [own(0, top: 700, rect: section)])],
                               outline: [ReferenceOutlineEntry(title: "3.1 Waves", page: 6, point: nil)])
    check("an own section link is kept wherever it goes", links.isEmpty && finder.counts.keptPDFLinks == 1, "\(links)")
}
do {
    // An exercise may stand in the text and in a solutions section: its own links aren't judged.
    let exercise = CGRect(x: 90, y: 688, width: 64, height: 14)
    let (links, finder) = find([page(0, [Line("Words.", y: 700)]), page(3, [Line("Exercise 3.2: Show it.", y: 480)]),
                                page(5, [Line("See Exercise 3.2 here.", y: 700)], links: [own(0, top: 700, rect: exercise)])])
    check("an own exercise link is kept wherever it goes", links.isEmpty && finder.counts.keptPDFLinks == 1, "\(links)")
}
do {
    // "From Eq. (3.12)" ending a line, far right of the text before it, is a reference, not (3.12) itself.
    let (links, finder) = find([page(0, [Line([("From Eq.", 72), ("(3.12)", 480)], y: 700)])])
    check("a number right after an equation word is never an equation's own", finder.counts.equations == 0, "\(links)")
}
do {
    // "as shown in figure (9.4)": the figure's number in parentheses, not a reference to equation (9.4).
    let (links, _) = find([page(0, [Line([("x = y", 200), ("(9.4)", 480)], y: 700)]),
                           page(1, [Line("as shown in figure (9.4), and in Eq. (9.4); figures (9.3) and (9.4) too.", y: 700)])])
    check("a number in parentheses after a figure word isn't an equation reference",
          links.filter { $0.kind == .equation }.count == 1, "\(links)")
}

// MARK: Pieces

check("nearest page: before first, else after", ReferenceFinder.nearestPage([2, 9, 30], to: 10, preferBefore: true) == 9
      && ReferenceFinder.nearestPage([12, 30], to: 10, preferBefore: true) == 12
      && ReferenceFinder.nearestPage([2, 30], to: 10, preferBefore: false) == 30
      && ReferenceFinder.nearestPage([], to: 10, preferBefore: false) == nil)
check("number parts", ReferenceFinder.numberParts("2.3") == [2, 3] && ReferenceFinder.numberParts("2.3a")[1] > 3
      && ReferenceFinder.numberParts("A.1")[0] > 100)
check("longest rising", ReferenceFinder.longestRising([[1], [2], [9], [3], [4], [5]]) == [0, 1, 3, 4, 5],
      "\(ReferenceFinder.longestRising([[1], [2], [9], [3], [4], [5]]))")
check("a line running on", ReferenceFinder.runsOn("as shown in") && ReferenceFinder.runsOn("for x,") && !ReferenceFinder.runsOn("End.")
      && !ReferenceFinder.runsOn(""))
check("overlap needs a third of the smaller rect", ReferenceFinder.overlaps(CGRect(x: 0, y: 0, width: 10, height: 10),
                                                                          CGRect(x: 5, y: 0, width: 10, height: 10))
      && !ReferenceFinder.overlaps(CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 9, y: 0, width: 10, height: 10)))
check("a replacement survives saving, and older links without one still load",
      (try? JSONDecoder().decode([ReferenceLink].self, from: JSONEncoder().encode(
          [ReferenceLink(page: 1, rect: .zero, kind: .equation, targetPage: 5, targetPoint: .zero,
                         replaces: CGRect(x: 1, y: 2, width: 3, height: 4))])))?.first?.replaces == CGRect(x: 1, y: 2, width: 3, height: 4)
      && (try? JSONDecoder().decode(ReferenceLink.self, from: Data(#"{"page":1,"rect":[[0,0],[1,1]],"kind":"equation","targetPage":2,"targetPoint":[0,0]}"#.utf8)))?.replaces == nil)
check("links survive saving", (try? JSONDecoder().decode([ReferenceLink].self, from: JSONEncoder().encode(
    [ReferenceLink(page: 1, rect: CGRect(x: 1, y: 2, width: 3, height: 4), kind: .citation, targetPage: 5,
                   targetPoint: CGPoint(x: 6, y: 7))])))?.first?.targetPoint == CGPoint(x: 6, y: 7))

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
