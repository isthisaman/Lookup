import AppKit
@testable import Lookup

// Window-free checks for OCR's pure parts: reading order, splitting lines at column gaps, turned pages, where the
// invisible text goes, ligatures, languages, and the saved forms (words, journal, words file).
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

func word(_ text: String, _ x: CGFloat, _ y: CGFloat, w: CGFloat = 40, h: CGFloat = 12) -> OCRWord {
    OCRWord(text: text, box: CGRect(x: x, y: y, width: w, height: h))
}
func line(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat = 200) -> OCRLine {
    OCRLine(words: [word(text, x, y, w: w)])
}
func texts(_ lines: [OCRLine]) -> [String] { lines.map { $0.words.map(\.text).joined(separator: " ") } }

// Reading order.
let columns = (0..<4).flatMap { i in [line("L\(i)", x: 72, y: 700 - CGFloat(i) * 16), line("R\(i)", x: 340, y: 700 - CGFloat(i) * 16)] }
check("two columns on the same baselines: left column, then right", texts(OCRLayout.readingOrder(columns.shuffled()))
      == ["L0", "L1", "L2", "L3", "R0", "R1", "R2", "R3"], "\(texts(OCRLayout.readingOrder(columns)))")
let heading = line("Heading", x: 72, y: 740, w: 470)
let footer = line("Footer", x: 250, y: 60, w: 100)
check("a heading across both columns first, a footer last",
      texts(OCRLayout.readingOrder([footer] + columns + [heading])) == ["Heading", "L0", "L1", "L2", "L3", "R0", "R1", "R2", "R3", "Footer"])
let single = (0..<5).map { line("P\($0)", x: 72 + CGFloat($0 % 2) * 20, y: 700 - CGFloat($0) * 16, w: 400) }
check("one column, ragged left edge: top to bottom", texts(OCRLayout.readingOrder(single.reversed())) == ["P0", "P1", "P2", "P3", "P4"])
let figure = [line("Text above", x: 72, y: 700, w: 450), line("Figure 1. Caption", x: 120, y: 420, w: 300),
              line("Text below", x: 72, y: 380, w: 450)]
check("a figure's caption between the text above and below", texts(OCRLayout.readingOrder(figure.reversed())) == ["Text above", "Figure 1. Caption", "Text below"])
check("empty and one line", OCRLayout.readingOrder([]).isEmpty && texts(OCRLayout.readingOrder([heading])) == ["Heading"])

// Splitting lines Vision ran across a column gap.
let merged = OCRLine(words: [word("end", 250, 500), word("of", 295, 500, w: 15), word("left", 315, 500), word("right", 380, 500)])
let split = OCRLayout.splitAtGaps(merged)
check("a gap of 25 pt (twice the line height) splits the line", texts(split) == ["end of left", "right"], "\(texts(split))")
let spaced = OCRLine(words: [word("wide", 72, 500), word("justified", 120, 500), word("text", 175, 500)])
check("word spaces don't split it", OCRLayout.splitAtGaps(spaced).count == 1)

// Turned pages: page space ↔ as shown.
let box = CGRect(x: 0, y: 0, width: 612, height: 792)
func shown(_ p: CGPoint, _ r: Int, _ b: CGRect = box) -> CGPoint { p.applying(OCRLayout.pageToShown(box: b, rotation: r)) }
func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }
check("rotation 0: the box corner goes to 0,0", near(shown(CGPoint(x: 0, y: 0), 0), .zero)
      && near(shown(CGPoint(x: 50, y: 60), 0, CGRect(x: 40, y: 60, width: 520, height: 680)), CGPoint(x: 10, y: 0)))
check("rotation 90: the page's top left goes to the shown top right", near(shown(CGPoint(x: 0, y: 792), 90), CGPoint(x: 792, y: 612)))
check("rotation 90: the page's bottom left goes to the shown top left", near(shown(CGPoint(x: 0, y: 0), 90), CGPoint(x: 0, y: 612)))
check("rotation 180: corners swap", near(shown(CGPoint(x: 0, y: 0), 180), CGPoint(x: 612, y: 792)))
check("rotation 270: the page's top left goes to the shown bottom left", near(shown(CGPoint(x: 0, y: 792), 270), CGPoint(x: 0, y: 0)))
check("-90 is 270", near(shown(CGPoint(x: 10, y: 20), -90), shown(CGPoint(x: 10, y: 20), 270)))
check("shown size swaps when turned", OCRLayout.shownSize(box: box, rotation: 90) == CGSize(width: 792, height: 612)
      && OCRLayout.shownSize(box: box, rotation: 180) == box.size)
let back = shown(CGPoint(x: 123, y: 456), 270).applying(OCRLayout.pageToShown(box: box, rotation: 270).inverted())
check("as shown and back", near(back, CGPoint(x: 123, y: 456)))

// Where the invisible text goes.
let place = OCRLayout.placement(widthAtOnePoint: 2.5, box: CGRect(x: 100, y: 500, width: 50, height: 12), lineBottom: 497,
                                lineHeight: 15, ascent: 0.77, descent: 0.23)
check("font size: the word exactly as wide as its box", abs(place.size * 2.5 - 50) < 0.001, "size \(place.size)")
check("vertical stretch: as tall as the line", abs(place.size * place.verticalScale * (0.77 + 0.23) - 15) < 0.001)
check("baseline: descenders reach the line's bottom", abs(place.origin.y - (497 + 0.23 * place.size * place.verticalScale)) < 0.001
      && place.origin.x == 100)
let extreme = OCRLayout.placement(widthAtOnePoint: 2.5, box: CGRect(x: 0, y: 0, width: 500, height: 12), lineBottom: 0,
                                  lineHeight: 12, ascent: 0.77, descent: 0.23)
check("a very wide box: the vertical stretch is kept within 0.25…4", extreme.verticalScale >= 0.25 && extreme.verticalScale <= 4)

// Letters.
check("ligatures become letters", OCRLayout.plainLetters("e\u{FB03}cient \u{FB01}eld \u{FB02}ow") == "efficient field flow")
check("plain text untouched", OCRLayout.plainLetters("Bragg peaks") == "Bragg peaks")
check("letter count ignores digits, spaces and punctuation", OCRLayout.letterCount("Fig. 2.9 (b) é") == 5)

// Languages.
let supported = ["en-US", "fr-FR", "de-DE", "zh-Hans"]
check("English always; a two-letter code finds its region", OCREngine.pick(["de"], from: supported) == ["de-DE", "en-US"])
check("an exact code, underscores accepted", OCREngine.pick(["fr_FR"], from: supported) == ["fr-FR", "en-US"])
check("an unsupported language is dropped", OCREngine.pick(["hi"], from: supported) == ["en-US"])
check("English once", OCREngine.pick(["en"], from: supported) == ["en-US"])

// Saved forms.
let page = OCRPageText(page: 3, source: .recognised, lines: [OCRLine(words: [word("Bragg", 72.123456, 500.98765, w: 33.333333)])])
let data = try! JSONEncoder().encode(page)
let decoded = try! JSONDecoder().decode(OCRPageText.self, from: data)
check("a page's words round-trip (to 1/100 pt)", decoded.page == 3 && decoded.source == .recognised
      && decoded.lines[0].words[0].text == "Bragg" && abs(decoded.lines[0].words[0].box.minX - 72.12) < 0.001)
check("a word is saved compactly", String(decoding: data, as: UTF8.self).contains("[\"Bragg\",72.12,500.99,33.33,12]"),
      String(decoding: data, as: UTF8.self))

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.removeItem(at: folder)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let journal = folder.appendingPathComponent("j.journal")
for i in 0..<3 { try! OCRJournal.append(OCRPageText(page: i, source: .none, lines: []), to: journal) }
let handle = try! FileHandle(forWritingTo: journal)
try! handle.seekToEnd(); try! handle.write(contentsOf: Data("{\"page\":3,\"sou".utf8)); try! handle.close()   // cut off mid-line
let read = OCRJournal.read(journal)
check("the journal: whole lines read, a half-written last line ignored", Set(read.keys) == [0, 1, 2], "\(read.keys.sorted())")
let wordsFile = folder.appendingPathComponent("w.words")
try! OCRWords.write([page, decoded], to: wordsFile)
check("the words file round-trips", OCRWords.read(wordsFile)?.count == 2 && OCRWords.read(wordsFile)?.first?.lines.first?.words.first?.text == "Bragg")
check("a missing words file reads as nil", OCRWords.read(folder.appendingPathComponent("none.words")) == nil)

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
