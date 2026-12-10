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

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
