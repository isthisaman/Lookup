import Foundation
@testable import Lookup

// Window-free checks for the table of contents Lookup makes from a printed Contents page (ContentsBuilder.swift):
// made-up rows for each rule, the page mapping, finding headings and the merge with a PDF's own table of contents.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}
typealias B = ContentsBuilder
func row(_ text: String, x: CGFloat = 72, y: CGFloat, height: CGFloat = 11, width: CGFloat = 300) -> ContentsRow {
    ContentsRow(text: text, rect: CGRect(x: x, y: y, width: width, height: height))
}

// MARK: Rows from pieces

let pieces = [ContentsPiece(text: "1.2.1 A Particle in Minkowski Spacetime", rect: CGRect(x: 133, y: 536, width: 216, height: 10.6)),
              ContentsPiece(text: "12", rect: CGRect(x: 514, y: 536, width: 11.7, height: 10.6)),
              ContentsPiece(text: "1.1 The Action Functional", rect: CGRect(x: 73, y: 338.3, width: 230, height: 13)),   // OCR'd:
              ContentsPiece(text: "1", rect: CGRect(x: 372, y: 337.7, width: 4, height: 8))]                               // a bit off
let rows = B.rows(from: pieces)
check("a title and its page number given as two pieces make one row", rows.map(\.text) == ["1.2.1 A Particle in Minkowski Spacetime 12",
      "1.1 The Action Functional 1"], "\(rows.map(\.text))")

// MARK: Reading a row

func parsed(_ text: String) -> PrintedEntry? { B.parse(text, x: 72, contentsPage: 0) }
let plain = parsed("1.2.4 The Equivalence Principle 19")
check("number, title, page", plain?.number == "1.2.4" && plain?.title == "The Equivalence Principle" && plain?.pageOptions == [19])
let preface = parsed("Preface . . . . . . . . xx")
check("a page footer of marks and a number is no entry (\"– i –\", \"– 9 –\")", parsed("– i –") == nil && parsed("– 9 –") == nil)
check("dot leaders and a roman page", preface?.number == nil && preface?.title == "Preface" && preface?.romanPage == "xx")
let split = parsed("1 .3 The Probl em of Infinities 3 1")
check("OCR: a spaced number, a page split in two", split?.number == "1.3" && split?.pageOptions == [31, 1], "\(String(describing: split))")
check("OCR: L.2 is 1.2", parsed("L.2 The Lorentz Group 4")?.number == "1.2")
let part = parsed("Part II Fields")
check("a Part row", part?.word == "Part" && part?.number == "II" && part?.title == "Fields" && part?.pageOptions == [])
let appendix = parsed("Appendix A The Symmetry Theorem 500")
check("an appendix", appendix?.word == "Appendix" && appendix?.number == "A" && appendix?.pageOptions == [500])
check("a title starting with a capital letter word isn't numbered", parsed("A Short History 3")?.number == nil
      && parsed("I Introduction 1")?.title == "I Introduction")
check("not rows: the heading, a running head, a bare page number", parsed("Contents") == nil && parsed("x Contents") == nil
      && parsed("Contents (continued)") == nil && parsed("12") == nil)
check("a maths mark after the page number", parsed("8.6 Semiclassical E × B Drift 179 \u{20D7}")?.pageOptions == [179])

check("\"Preface page xv\": the word goes with the page", parsed("Preface page xv")?.title == "Preface"
      && parsed("Preface page xv")?.romanPage == "xv" && parsed("Index p. 401")?.title == "Index", "\(String(describing: parsed("Preface page xv")))")
check("ligatures as plain letters", parsed("3 Cliﬀord algebras and spinors 39")?.title == "Clifford algebras and spinors")

// MARK: Words run together

check("rows whose words ran together", B.looksRunTogether("1 Scalarfieldtheoryanditssymmetries 7")
      && B.looksRunTogether("2 TheDiracfield 25") && B.looksRunTogether("PartI Basics"))
check("…and rows that didn't (a long word, AdS, McDonald, NaCl)", !B.looksRunTogether("1.1 The scalar field system 7")
      && !B.looksRunTogether("AdS/CFT and hydrodynamics 512") && !B.looksRunTogether("McDonald and NaCl 3"))
var words = BookWords()
let page = """
    The scalar field theory and its symmetries are the subject of this book. A field theory has symmetries.
    The Dirac field and the Maxwell field are gauge fields; Yang–Mills fields too. Clifford algebras and spinors.
    Differential geometry and gravity: the geometry of the AdS/CFT correspondence and supergravity.
    Supergravity is a theory of gravity. Superconductivity is not in this book's Contents, superconductivity is.
    Thefirstandsecondorderformulationsofgeneralrelativity
    A Fourier transformation is orthogonal; Gram–Schmidt orthogo-
    nalization. Perturbation theory and Feynman diagrams, Wick’s theorem for fermions, Lorentz invariance and second
    quantization; the O(3) nonlinear sigma model. Interacting electrons, and a path integral. A symmetric vector model and the
    current algebra; ghost systems. Definitions of correlation functions; the theorem.
    """
for _ in 0..<4 { words.add(page) }
words.add("7 Differentialgeometry 154\n7 Differentialgeometry 156")   // running heads, as PDFKit reads them
words.prune()
check("the book's words: a running head whose words ran together isn't counted", !words.isWord("thefirstandsecondorderformulationsofgeneralrelativity")
      && words.isWord("geometry"))
check("…and a word that is two more common words ran together is dropped", !words.isWord("differentialgeometry")
      && words.isWord("supergravity") && words.isWord("superconductivity"))
let spacedRows = ["1 Scalarfieldtheoryanditssymmetries 7", "2 TheDiracfield 25", "3 Cliﬀordalgebrasandspinors 39",
                  "4 TheMaxwellandYang–Millsgaugefields 68", "PartII Diﬀerentialgeometryandgravity 152",
                  "theAdS/CFTcorrespondence 500", "Supergravity 3", "Superconductivity 4", "McDonaldfield 9"].map { B.spaced($0, words: words) }
check("split by the book's words: titles, Part II, the AdS/CFT, Yang–Mills; words of the book stay",
      spacedRows == ["1 Scalar field theory and its symmetries 7", "2 The Dirac field 25", "3 Clifford algebras and spinors 39",
                     "4 The Maxwell and Yang–Mills gauge fields 68", "Part II Differential geometry and gravity 152",
                     "the AdS/CFT correspondence 500", "Supergravity 3", "Superconductivity 4", "McDonaldfield 9"], "\(spacedRows)")
let keptWords = ["5.2 Gram–Schmidt Orthogonalization 279", "A Fourier transformations 307", "Interactingelectrons 116"].map { B.spaced($0, words: words) }
check("…not a word with an ending (transformations, orthogonalization) nor pieces like \"tion\" from a word broken at a line's end",
      keptWords == ["5.2 Gram–Schmidt Orthogonalization 279", "A Fourier transformations 307", "Interacting electrons 116"]
      && words.isWord("orthogonalization") && !words.isWord("nalization"), "\(keptWords)")
let punctuated = ["5 Perturbationtheory:Feynmandiagrams 61", "11 PathintegralandWick’stheoremforfermions 109",
                  "2Lorentzinvarianceandsecondquantization 23", "10 O(3)nonlinearsigmamodel 102"].map { B.spaced($0, words: words) }
check("…a colon, a bracket, Wick’s, a chapter number run into its title", punctuated == ["5 Perturbation theory: Feynman diagrams 61",
      "11 Path integral and Wick’s theorem for fermions 109", "2 Lorentz invariance and second quantization 23",
      "10 O(3) nonlinear sigma model 102"], "\(punctuated)")
let more = ["3 The so(N)1Currentalgebra 97", "2.9.3 The(b,c)GhostSystems 76", "8O(N)-symmetricvectormodel 86",
            "3 Definitionsofcorrelationfunctions:Wick’stheorem 45"].map { B.spaced($0, words: words) }
check("…so(N) stays, The (b,c), a number before O(N), Wick’s and one word", more == ["3 The so(N)1 Current algebra 97",
      "2.9.3 The (b,c) Ghost Systems 76", "8 O(N)-symmetric vector model 86", "3 Definitions of correlation functions: Wick’s theorem 45"],
      "\(more)")
var heads = BookWords()
for _ in 0..<3 { heads.add("Preface to curvature, and the preface to the book.\n5 Prefacetocurvature 135\nThe curvature of a sphere.") }
check("a short line with a long run (a running head) isn't counted", !heads.isWord("prefacetocurvature") && heads.isWord("curvature"))
check("roman values", B.romanValue("xvii") == 17 && B.romanValue("xiv") == 14 && B.romanValue("XL") == 40 && B.romanValue("x1") == nil)
check("a section's heading isn't its chapter's (14.1 Bessel Functions of the First Kind, for 14 Bessel Functions)",
      !B.isHeading("14.1 Bessel Functions of the First Kind", of: PrintedEntry(number: "14", title: "BESSEL FUNCTIONS",
                   pageOptions: [644], romanPage: nil, level: 0, x: 0, contentsPage: 0, word: nil)))
// Arfken: page heads reaching below the band, a heading on two lines with a typo in the Contents.
let arfkenBox = CGRect(x: 0, y: 0, width: 540, height: 666)
let chapter23 = PrintedEntry(number: "23", title: "PROBABILITY AND STATISTICS", pageOptions: [1125], romanPage: nil, level: 0, x: 0,
                             contentsPage: 0, word: nil)
check("a page's own heading with its page number isn't a heading (to 6.7% of the page)",
      B.isPageHead(row("1130 Chapter 23 Probability and Statistics", y: 622, height: 11.5), of: chapter23, box: arfkenBox)
      && B.isPageHead(row("23.1 Probability: Definitions, Simple Properties 1129", y: 622, height: 11.5), of: chapter23, box: arfkenBox)
      && !B.isPageHead(row("CHAPTER 23", y: 609, height: 21), of: chapter23, box: arfkenBox)
      && B.heading(of: chapter23, in: [row("1130 Chapter 23 Probability and Statistics", y: 622, height: 11.5),
                                       row("Among the 5% of students who do not graduate, 80% are in set A", y: 590)], box: arfkenBox) == nil)
let chapter4 = PrintedEntry(number: "4", title: "TENSOR AND DIFFERENTIAL FORMS", pageOptions: [205], romanPage: nil, level: 0, x: 0,
                            contentsPage: 0, word: nil)
let twoLines = B.heading(of: chapter4, in: [row("CHAPTER 4", y: 609, height: 21), row("TENSORS AND", y: 560, height: 30),
                                            row("DIFFERENTIAL FORMS", y: 526, height: 30),
                                            row("Tensors are introduced with the physicist’s notion of observables.", y: 480),
                                            row("A second line of ordinary text on this page.", y: 466)], box: arfkenBox)
check("a big heading on two lines, a letter off the Contents' (TENSOR AND)", twoLines?.text == "TENSORS AND DIFFERENTIAL FORMS",
      "\(String(describing: twoLines))")
check("…and GREEN’S FUNCTIONS for GREEN’ FUNCTIONS", B.isHeading("GREEN’S FUNCTIONS", of: PrintedEntry(number: "10",
      title: "GREEN’ FUNCTIONS", pageOptions: [447], romanPage: nil, level: 0, x: 0, contentsPage: 0, word: nil)))
check("…a title starting with a digit is still its heading (2.3.1 3D electron gases)", B.isHeading("2.3.1 3D electron gases: metals",
      of: PrintedEntry(number: "2.3.1", title: "3D electron gases: metals and semiconductors", pageOptions: [37], romanPage: nil,
                       level: 2, x: 0, contentsPage: 0, word: nil)))
let parafermions = PrintedEntry(number: "4.6", title: "The Parafermions", pageOptions: [152], romanPage: nil, level: 1, x: 0,
                                contentsPage: 0, word: nil)
check("a strong heading (its number, the title alone; not at a page's top) over a tall line starting with the title",
      B.isStrong(row("4.6 The Parafermions", y: 497, height: 10.8), of: parafermions)
      && !B.isStrong(row("• The parafermions feature a so-called level rank duality given by the relation", y: 141, height: 75.6), of: parafermions)
      && !B.isStrong(row("4.6 The Parafermions 1 53", y: 620, height: 8), of: parafermions, box: CGRect(x: 0, y: 0, width: 440, height: 660))
      && B.heading(of: parafermions, in: [row("• The parafermions feature a so-called level rank duality given by", y: 600, height: 40),
                                          row("4.6 The Parafermions", y: 497, height: 10.8), row("Body text of the page.", y: 480, height: 9)],
                   box: CGRect(x: 0, y: 0, width: 440, height: 660))?.text == "4.6 The Parafermions")
check("…but no section for its chapter: 1.11 isn't 1.1", !B.isHeading("1.11 Dirac Delta Functions", of: PrintedEntry(number: "1.1",
      title: "Dirac Delta Functions", pageOptions: [75], romanPage: nil, level: 1, x: 0, contentsPage: 0, word: nil)))
check("…a Part row read again", B.parse(B.spaced("PartII Diﬀerentialgeometryandgravity 152", words: words), x: 72, contentsPage: 0)
      .map { $0.word == "Part" && $0.number == "II" && $0.title == "Differential geometry and gravity" } == true)

// MARK: Entries

let contentsRows = [row("Contents", y: 700, height: 18), row("Preface xv", y: 680), row("Part I Basics", x: 60, y: 660),
                    row("1 Introduction 1", y: 640), row("1.1 Motivation 2", x: 90, y: 620),
                    row("1.2 A rather long section title that wraps onto", x: 90, y: 600), row("the next line 3", x: 104, y: 584),
                    row("De Broglie waves ❑ Schrodinger equation ❑ Fine structure ❑ Spin ❑ Dirac equation", x: 90, y: 570),
                    row("2 Methods 5 0", y: 560), row("Problems 7 1", x: 90, y: 540), row("3 Results 1995", y: 520),
                    row("3.1 Numbers 81", x: 90, y: 500)]
let entries = B.entries(from: [(0, contentsRows)])
check("entries: a wrapped title joined, a summary line dropped", entries.map(\.label) == ["Preface", "Part I Basics", "1 Introduction",
      "1.1 Motivation", "1.2 A rather long section title that wraps onto the next line", "2 Methods", "Problems",
      "3 Results", "3.1 Numbers"], "\(entries.map(\.label))")
let wrapped = entries.first { $0.number == "1.2" }?.rect ?? .zero
check("an entry keeps its row's place on the Contents page, both lines of a wrapped title",
      wrapped.minY <= 584 && wrapped.maxY >= 611 && entries.first { $0.number == "2" }?.rect.minY == 560, "\(wrapped)")
check("pages only go up: a split number read whole (50), a misread one dropped (1995)",
      entries.map { $0.pageOptions.first ?? -1 } == [-1, -1, 1, 2, 3, 50, 71, -1, 81], "\(entries.map(\.pageOptions))")
check("levels: Parts 0, chapters 1, sections 2; unnumbered rows by indent", entries.map(\.level) == [1, 0, 1, 2, 2, 1, 2, 1, 2],
      "\(entries.map(\.level))")
let unpaged = B.entries(from: [(0, [row("Contents", y: 700), row("1 Kinematics, Part 1", y: 680), row("1.1 Motivation", x: 90, y: 660),
                                    row("1.2 The postulates", x: 90, y: 640), row("2 Dynamics", y: 620)])])
check("a Contents without page numbers: a number read as a page goes back into its title", !B.hasPageNumbers(unpaged)
      && unpaged.first?.title == "Kinematics, Part 1" && unpaged.allSatisfy { $0.pageOptions.isEmpty })

// MARK: Finding the Contents pages

let filler = (0..<8).map { row("Ordinary text of the page, a sentence that goes on and on \($0).", y: 600 - CGFloat($0) * 14, width: 400) }
let pages: [(index: Int, rows: [ContentsRow])] = [
    (0, [row("A Test Book", y: 600)] + filler),
    (1, contentsRows),
    (2, [row("Contents (continued)", y: 760, height: 9), row("3 Results 8", y: 700), row("3.1 Numbers 9", x: 90, y: 680),
         row("Bibliography 10", y: 660)]),
    (3, [row("List of Figures", y: 720, height: 18), row("1.1 A figure 2", y: 680), row("2.1 Another 6", y: 660),
         row("3.1 A third 9", y: 640)]),
    (4, [row("Preface", y: 650, height: 20)] + filler),
]
check("the Contents pages: a heading, then while it goes on (a running head), not the List of Figures",
      B.contentsPages(pages) == [1, 2], "\(B.contentsPages(pages))")
check("the page in view is tried first", B.contentsPages(pages, first: 2) == [1, 2])

// MARK: Printed pages → file pages

let mapEntries = [PrintedEntry(number: "1", title: "Introduction", pageOptions: [1], romanPage: nil, level: 0, x: 72, contentsPage: 1),
                  PrintedEntry(number: "2", title: "Methods", pageOptions: [5], romanPage: nil, level: 0, x: 72, contentsPage: 1),
                  PrintedEntry(number: nil, title: "Preface", pageOptions: [], romanPage: "v", level: 0, x: 72, contentsPage: 1)]
var texts = [Int: String]()
texts[4] = B.fold("Preface"); texts[5] = B.fold("1 Introduction some text"); texts[9] = B.fold("2 Methods more text")
let byOffset = B.filePages(mapEntries, labels: Array(repeating: nil, count: 20), pageCount: 20, foldedText: { texts[$0] ?? "" })
check("an offset found by the titles in the pages' text (printed 1 = file page 6)", byOffset[0] == 5 && byOffset[1] == 9 && byOffset[2] == nil,
      "\(byOffset)")
let labels: [String?] = ["i", "ii", "iii", "iv", "v"] + (1...15).map { "\($0)" }
let byLabels = B.filePages(mapEntries, labels: labels, pageCount: 20, foldedText: { texts[$0] ?? "" })
check("page labels, roman pages included", byLabels == [5, 9, 4], "\(byLabels)")

// MARK: Headings

let box = CGRect(x: 0, y: 0, width: 612, height: 792)
let motivation = PrintedEntry(number: "1.1", title: "Motivation", pageOptions: [2], romanPage: nil, level: 1, x: 90, contentsPage: 1)
let pageRows = [row("1.1 Motivation", y: 770, height: 8), row("1.1 Motivation", y: 500, height: 14),
                row("Motivation is a word that this sentence starts with and goes on for a long while.", y: 300, width: 400)]
check("the heading: not the running head above it, not a sentence starting with its title",
      B.heading(of: motivation, in: pageRows, box: box)?.rect.minY == 500)
let chapter = PrintedEntry(number: "1", title: "Overview of Condensed Matter Physics", pageOptions: [1], romanPage: nil, level: 0, x: 72, contentsPage: 1)
check("a big chapter title near the top (it reaches below the running heads' band), number apart",
      B.heading(of: chapter, in: [row("1 OverviewofCondensed Matter", y: 740, height: 50), row("Physics", y: 720, height: 26)], box: box) != nil)
check("a short line that is the title alone", B.heading(of: PrintedEntry(number: "3", title: "Forces", pageOptions: [33], romanPage: nil,
      level: 0, x: 72, contentsPage: 1), in: [row("FORCES", y: 600, height: 11)], box: box) != nil)
check("fold: ligatures, subscripts, a vector's arrow, accents", B.fold("Ef\u{FB01}cient Z₂ S(q\u{20D7}) Schrödinger") == "efficientz2sqschrodinger",
      B.fold("Ef\u{FB01}cient Z₂ S(q\u{20D7}) Schrödinger"))
check("OCR slips: similar", B.similar("howtobuitdanaction", "howtobuildanaction") && !B.similar("motivation", "methodsand"))
check("junk titles", B.isJunkTitle("CBO9780511721700.003") && B.isJunkTitle("chapter3.tex") && B.isJunkTitle("lec_04")
      && B.isJunkTitle("") && !B.isJunkTitle("3.4 Spin") && !B.isJunkTitle("Introduction"))

// MARK: Merging with the PDF's own

func made(_ title: String, _ level: Int, _ page: Int, _ y: CGFloat = 700) -> MadeEntry {
    MadeEntry(title: title, level: level, page: page, point: CGPoint(x: 72, y: y), found: true)
}
let printed = [made("Preface", 0, 4), made("1 Introduction", 0, 5), made("1.1 Motivation", 1, 6, 500), made("2 Methods", 0, 9),
               made("2.1 Tools", 1, 10, 400), made("3 Results", 0, 12), made("Bibliography", 0, 14)]
let own = [OwnEntry(title: "1 Introduction", depth: 0, page: 5, point: CGPoint(x: 0, y: 690)),
           OwnEntry(title: "2 Methods", depth: 0, page: 8, point: CGPoint(x: 0, y: 792)),          // a page early
           OwnEntry(title: "CBO9780511721700.003", depth: 0, page: 12, point: CGPoint(x: 0, y: 690)),   // junk
           OwnEntry(title: "Index", depth: 0, page: 15, point: nil)]                                 // not in the Contents
let merged = B.merge(made: printed, own: own) { entry in entry.page == 5 }   // only chapter 1's page holds its title
let shape = merged.entries.map { "\(String(repeating: "·", count: $0.depth))\($0.title)@\(($0.page ?? -1) + 1)\($0.origin == .own ? "" : $0.origin == .fixed ? "~" : "+")" }
check("merge: kept, fixed, added after its previous sibling or under its parent, the PDF's extras kept",
      shape == ["Preface@5+", "1 Introduction@6", "·1.1 Motivation@7+", "2 Methods@10~", "·2.1 Tools@11+", "3 Results@13~",
                "Bibliography@15+", "Index@16"], "\(shape)")
check("merge: counts", merged.added == 4 && merged.fixed == 2, "\(merged.added) added, \(merged.fixed) fixed")
let kept = B.merge(made: printed, own: own) { _ in true }
check("an entry whose page holds its title is right, whatever Lookup found", kept.entries.first { $0.title == "2 Methods" }?.page == 8)
let complete = B.merge(made: [made("1 Introduction", 0, 5)], own: [OwnEntry(title: "1. Introduction", depth: 0, page: 5, point: CGPoint(x: 0, y: 690))]) { _ in true }
check("a PDF's own that's correct and complete stays unchanged", complete.unchanged)

check("a PDF's own table of contents worth keeping: not empty, most titles real", B.isUsableOwn(own)
      && !B.isUsableOwn([]) && !B.isUsableOwn((1...14).map { OwnEntry(title: "CBO9780511721700.\($0)", depth: 0, page: $0, point: nil) }
                                               + [OwnEntry(title: "frontmatter", depth: 0, page: 0, point: nil), OwnEntry(title: "index", depth: 0, page: 20, point: nil)]))

// MARK: Headings (no printed Contents page)

typealias H = HeadingFinder
func piece(_ text: String, x: CGFloat = 72, y: CGFloat, size: CGFloat = 10, bold: Bool = false, width: CGFloat? = nil) -> HeadingPiece {
    HeadingPiece(text: text, rect: CGRect(x: x, y: y, width: width ?? CGFloat(text.count) * size * 0.5, height: size), size: size, bold: bold)
}
/// Lines of ordinary text going down from `y`, 12pt apart.
func text(from y: CGFloat, lines: Int, x: CGFloat = 72, width: CGFloat = 468) -> [HeadingPiece] {
    (0..<lines).map { piece("Ordinary text of the page that runs on for a full line of words, line \($0).", x: x, y: y - CGFloat($0) * 12, width: width) }
}
let page612 = CGRect(x: 0, y: 0, width: 612, height: 792)
func headingPage(_ index: Int, _ pieces: [HeadingPiece], label: String? = nil) -> HeadingPage {
    HeadingPage(index: index, box: page612, label: label, pieces: pieces)
}

let joinedLines = H.lines(of: [piece("3.2", y: 500, size: 12, width: 20), piece("Spin waves", x: 130, y: 500, size: 12, width: 70),
                               piece("Left column", y: 400, width: 200), piece("right column", x: 300, y: 400, width: 200),
                               piece("Close", y: 300, width: 40), piece("words", x: 115, y: 300, width: 40)])
check("lines: a number joins its title from farther; two columns stay apart; close pieces join",
      joinedLines.map(\.text) == ["3.2 Spin waves", "Left column", "right column", "Close words"], "\(joinedLines.map(\.text))")
func numbered(_ text: String) -> String {
    guard let found = H.number(of: text) else { return "-" }
    return "\(found.word ?? "")|\(found.number)|\(found.title)|\(found.family)"
}
check("heading numbers", numbered("3.2 Spin waves") == "|3.2|Spin waves|arabic" && numbered("§12. Gravity waves") == "§|12|Gravity waves|arabic"
      && numbered("IV. RESULTS") == "|IV|RESULTS|roman" && numbered("Chapter 3: Fields") == "Chapter|3|Fields|chapter"
      && numbered("APPENDIX B Details") == "Appendix|B|Details|appendix" && numbered("B.2 More details") == "|B.2|More details|appendix"
      && numbered("3.2Spin waves") == "|3.2|Spin waves|arabic" && numbered("§105. Shock waves") == "§|105|Shock waves|arabic",
      [numbered("3.2 Spin waves"), numbered("§12. Gravity waves"), numbered("IV. RESULTS"), numbered("Chapter 3: Fields"),
       numbered("APPENDIX B Details"), numbered("B.2 More details"), numbered("3.2Spin waves")].joined(separator: " · "))
check("not heading numbers: a title starting with a capital letter word, \"2D\", a year", numbered("A Short History") == "-"
      && numbered("2D materials") == "-" && numbered("2015 Results") == "-")
check("a number alone, a title's number after it", H.numberAlone("CHAPTER I")?.number == "I" && H.numberAlone("2")?.number == "2"
      && H.trailingNumber("The Quantum Hall Effect 1")?.number == "1" && H.trailingNumber("Fundamentals Appendix A")?.word == "Appendix"
      && H.trailingNumber("Vitamin C") == nil)
check("which number can follow which", H.follows([2, 3], [2, 4]) && H.follows([2, 3], [2, 3, 1]) && H.follows([2, 3, 2], [3])
      && H.follows([2, 3], [3, 1]) && !H.follows([2, 3], [2, 6]) && !H.follows([2, 3], [2, 2]) && !H.follows([2, 3], [2]))
check("the longest chain leaves out a stray number", H.chain([[1], [1, 1], [1, 2], [7], [2], [2, 1]]) == [0, 1, 2, 4, 5])
check("capitals and words", H.isCapitals("THE SOLUTIONS WITH ζ") && !H.isCapitals("The Model") && H.isWords("Gravity waves")
      && !H.isWords("x = y + z"))

// A book: a title page, a Preface, numbered chapters and sections, running heads, a list item and a sentence starting
// with a number, a minor heading, References.
let bookPages = [
    headingPage(0, [piece("A Book Title", x: 200, y: 600, size: 24), piece("An Author", x: 250, y: 560, size: 12)]),
    headingPage(1, [piece("Preface", y: 680, size: 16)] + text(from: 640, lines: 20)),
    headingPage(2, [piece("2 A Book Title", y: 760, size: 9), piece("1 Introduction", y: 680, size: 16)] + text(from: 650, lines: 10)
                + [piece("1.1 Motivation", y: 510, size: 12)] + text(from: 485, lines: 10)),
    headingPage(3, [piece("1.1 Motivation 3", y: 760, size: 9)] + text(from: 730, lines: 8)
                + [piece("1.2 Methods", y: 610, bold: true, width: 80)] + text(from: 590, lines: 3)
                + [piece("2 of the cases are shown in this line, which runs on like any other line of text.", y: 554, width: 468),
                   piece("3. Take the first step", y: 542, width: 200)] + text(from: 530, lines: 8)),
    headingPage(4, [piece("2 Results", y: 680, size: 16)] + text(from: 650, lines: 10) + [piece("2.1 Numbers", y: 510, size: 12)]
                + text(from: 485, lines: 10) + [piece("Problems", y: 340, bold: true, width: 60)] + text(from: 318, lines: 8)),
    headingPage(5, [piece("References", y: 680, size: 16)]
                + (1...12).map { piece("[\($0)] A. Author, A Journal of Things \($0), \($0 * 10) (1999).", y: 640 - CGFloat($0) * 14, width: 300) }),
]
let bookHeadings = H.headings(in: bookPages)
check("a book's headings: numbered ones in order, Preface and References, a minor heading; not the title page, running heads, "
      + "a sentence or a list item", bookHeadings.map(\.label) == ["Preface", "1 Introduction", "1.1 Motivation", "1.2 Methods", "2 Results",
                                                                 "2.1 Numbers", "Problems", "References"], "\(bookHeadings.map(\.label))")
check("a book's levels", bookHeadings.map(\.level) == [0, 0, 1, 1, 0, 1, 1, 0], "\(bookHeadings.map(\.level))")
let bookEntries = H.entries(in: bookPages)
check("an entry goes to its heading's line (a little above and left of it)", bookEntries.count == 8 && bookEntries[1].page == 2
      && bookEntries[1].point == CGPoint(x: 68, y: 700) && bookEntries.allSatisfy(\.found), "\(bookEntries.first.map { "\($0)" } ?? "")")

// A paper in two columns: its title and authors aren't entries; "I." with its "A.", capitals across the column, a
// second line in the heading's type, ACKNOWLEDGMENTS.
let leftColumn = { (y: CGFloat, lines: Int) in text(from: y, lines: lines, x: 54, width: 245) }
let rightColumn = { (y: CGFloat, lines: Int) in text(from: y, lines: lines, x: 317, width: 245) }
let paperPages = [
    headingPage(0, [piece("A Paper on Things", x: 200, y: 720, size: 14), piece("First Author and Second Author", x: 230, y: 700)]
                + text(from: 660, lines: 4, x: 110, width: 392).map { var line = $0; line.size = 9; return line }
                + [piece("I. INTRODUCTION", x: 120, y: 590, size: 9, width: 110)] + leftColumn(570, 12)
                + rightColumn(590, 6) + [piece("A. The model", x: 317, y: 500, width: 70)] + rightColumn(480, 6)),
    headingPage(1, [piece("II. METHODS", x: 130, y: 700, size: 9, width: 70)] + leftColumn(680, 12) + rightColumn(700, 10)
                + [piece("ACKNOWLEDGMENTS", x: 380, y: 560, size: 9, width: 100)] + rightColumn(540, 6)
                + [piece("Appendix A: Details", x: 330, y: 440, size: 9, width: 150), piece("of the proof", x: 400, y: 428, size: 9, width: 60)]
                + rightColumn(410, 6)),
]
let paperHeadings = H.headings(in: paperPages)
check("a paper's headings", paperHeadings.map(\.label) == ["I. INTRODUCTION", "A. The model", "II. METHODS", "ACKNOWLEDGMENTS",
                                                           "Appendix A Details of the proof"], "\(paperHeadings.map(\.label))")
check("a paper's levels", paperHeadings.map(\.level) == [0, 1, 0, 0, 0], "\(paperHeadings.map(\.level))")

// An old book: "CHAPTER I" alone over its title, § sections in bold, PROBLEMS under its section.
let oldPages = [
    headingPage(0, [piece("PREFACE", x: 260, y: 680, size: 16)] + text(from: 640, lines: 20)),
    headingPage(1, [piece("CHAPTER I", x: 260, y: 650, size: 12, width: 80), piece("IDEAL FLUIDS", x: 240, y: 620, size: 16, width: 130),
                    piece("§1. The equation of continuity", y: 580, bold: true, width: 200)] + text(from: 560, lines: 10)
                + [piece("§2. Euler's equation", y: 420, bold: true, width: 140)] + text(from: 400, lines: 10)),
    headingPage(2, text(from: 700, lines: 10) + [piece("PROBLEMS", x: 260, y: 560, width: 80)] + text(from: 540, lines: 10)),
]
let oldHeadings = H.headings(in: oldPages)
check("an old book's headings", oldHeadings.map(\.label) == ["PREFACE", "Chapter I IDEAL FLUIDS", "§1 The equation of continuity",
                                                             "§2 Euler's equation", "PROBLEMS"], "\(oldHeadings.map(\.label))")
check("an old book's levels", oldHeadings.map(\.level) == [0, 0, 1, 1, 2], "\(oldHeadings.map(\.level))")

// Running heads with the printed page number (an offset from the file's pages), set close to the text.
let headed = (0..<5).map { index in
    headingPage(index, [piece(index % 2 == 0 ? "\(index + 10) Waves" : "1.\(index) Gravity waves \(index + 10)", y: 720, width: 150)]
                + text(from: 706, lines: 30))
}
let headedBands = H.bands(headed.map { ($0.index, $0.box, H.lines(of: $0.pieces)) })
check("running heads: the printed page number's offset", headedBands.offset == 10, "\(String(describing: headedBands.offset))")
check("…and a running head on it isn't a heading", H.candidates(on: headed[1], bookSize: 10, bands: headedBands).isEmpty)

// A Contents page: only what's below its list.
let listPage = headingPage(0, [piece("Contents", x: 260, y: 720, size: 16)]
    + ["1 Introduction", "2 Methods", "3 Results", "4 Outlook"].enumerated().map { index, title in
        piece("\(title) . . . . . . . . . . . . . . . . . . . . . . . \(index * 3 + 1)", y: 680 - CGFloat(index) * 14, width: 440) }
    + [piece("1 Introduction", y: 560, size: 16)] + text(from: 530, lines: 12))
check("a Contents page: its rows aren't headings, a heading below it is",
      H.candidates(on: listPage, bookSize: 10).map(\.label) == ["1 Introduction"], "\(H.candidates(on: listPage, bookSize: 10).map(\.label))")

// MARK: The helper's output

if case .stopped(let page) = ContentsHelper.parse("page 3\npage 4\n") { check("a helper that stopped: the page it was on", page == 4) }
else { check("a helper that stopped: the page it was on", false) }
if case .result(let none) = ContentsHelper.parse("page 3\nnone\n") { check("a helper that found no Contents page", none == nil) }
else { check("a helper that found no Contents page", false) }
let sample = ContentsReading.Result(made: [MadeEntry(title: "1 Introduction", level: 0, page: 5, point: CGPoint(x: 68, y: 670), found: true)],
                                    contentsPages: [1], contentsLabels: ["ii"], merged: nil, seconds: 0.5)
let sampleLine = "result " + String(data: try! JSONEncoder().encode(sample), encoding: .utf8)!
if case .result(let read?) = ContentsHelper.parse("page 1\npage 2\n" + sampleLine + "\n") {
    check("a helper's result read back", read.made == sample.made && read.contentsLabels == ["ii"])
} else {
    check("a helper's result read back", false)
}
let fromHeadings = ContentsReading.Result(made: sample.made, contentsPages: [], contentsLabels: [], merged: nil, seconds: 1, fromHeadings: true)
let headingsLine = "result " + String(data: try! JSONEncoder().encode(fromHeadings), encoding: .utf8)!
if case .result(let read?) = ContentsHelper.parse(headingsLine + "\n") { check("…one made from the headings", read.fromHeadings == true) }
else { check("…one made from the headings", false) }

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
