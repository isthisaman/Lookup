import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for the text copy: known words in, read back with PDFKit: the same boxes, the words whole and in
// order (no inner spaces, one space between words, one line per line), selection where the words were, find, a crop box
// away from 0,0, and a turned page once the copy's page gets the original's rotation.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.removeItem(at: folder)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// Words laid out like a scan's: boxes as wide as a typeset word would be, which isn't Helvetica's width.
func line(_ text: String, x: CGFloat, y: CGFloat, height: CGFloat = 12, letterWidth: CGFloat = 7.3) -> OCRLine {
    var words: [OCRWord] = []
    var cursor = x
    for w in text.split(separator: " ") {
        let width = CGFloat(w.count) * letterWidth
        words.append(OCRWord(text: String(w), box: CGRect(x: cursor, y: y, width: width, height: height)))
        cursor += width + letterWidth * 0.9
    }
    return OCRLine(words: words)
}

let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
let cropped = CGRect(x: 40, y: 60, width: 520, height: 680)
let geometry = [
    OCRWriter.PageGeometry(mediaBox: letter, cropBox: letter, rotation: 0),
    OCRWriter.PageGeometry(mediaBox: letter, cropBox: cropped, rotation: 0),
    OCRWriter.PageGeometry(mediaBox: letter, cropBox: letter, rotation: 90),
    OCRWriter.PageGeometry(mediaBox: letter, cropBox: letter, rotation: 0),
]
let page0 = [line("The low temperature incommensurate phase", x: 72, y: 700),
             line("ferromagnetic ferrimagnetic icosahedral diffraction", x: 72, y: 680, letterWidth: 8.6),
             line("Left column", x: 72, y: 600), line("Right column", x: 340, y: 600)]
let page1 = [line("Cropped page words stay put", x: 60, y: 600)]
// A turned page: words given in page space, running up the page (as Vision's boxes come back for /Rotate 90).
let turnedWords = ["Sideways", "page", "reads", "upright"]
var turned: [OCRWord] = []
var up: CGFloat = 100
for w in turnedWords {
    let length = CGFloat(w.count) * 7.3
    turned.append(OCRWord(text: w, box: CGRect(x: 300, y: up, width: 12, height: length)))   // tall and thin in page space
    up += length + 6.5
}
let page2 = [OCRLine(words: turned)]
let page3 = [line("e\u{FB03}cient \u{FB01}eld", x: 72, y: 700)]
let texts: [OCRPageText?] = [OCRPageText(page: 0, source: .recognised, lines: page0),
                             OCRPageText(page: 1, source: .recognised, lines: page1),
                             OCRPageText(page: 2, source: .recognised, lines: page2),
                             OCRPageText(page: 3, source: .recognised, lines: page3)]
let url = folder.appendingPathComponent("copy.pdf")
try! OCRWriter.write(geometry: geometry, text: texts, to: url)
guard let copy = PDFDocument(url: url) else { print("FAIL  the copy opens"); exit(1) }
check("one page per page", copy.pageCount == 4)
func same(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01 }
check("media and crop boxes as the original's", (0..<4).allSatisfy { i in
    same(copy.page(at: i)!.bounds(for: .mediaBox), geometry[i].mediaBox) && same(copy.page(at: i)!.bounds(for: .cropBox), geometry[i].cropBox) })

let text0 = copy.page(at: 0)!.string ?? ""
let lines0 = text0.split(separator: "\n").map(String.init)
check("words whole, one space between them, one line per line",
      lines0.first == "The low temperature incommensurate phase" && lines0.dropFirst().first == "ferromagnetic ferrimagnetic icosahedral diffraction",
      lines0.joined(separator: " | "))
check("drawn order is reading order (left column before right)", text0.range(of: "Left column")!.lowerBound < text0.range(of: "Right column")!.lowerBound)
let expected = page0.flatMap(\.words)
let ns0 = text0 as NSString
var worst: CGFloat = 0
var from = 0
for w in expected {
    let r = ns0.range(of: w.text, options: [], range: NSRange(location: from, length: ns0.length - from))
    from = r.location == NSNotFound ? from : NSMaxRange(r)
    guard r.location != NSNotFound, let b = copy.page(at: 0)!.selection(for: r)?.bounds(for: copy.page(at: 0)!) else { worst = .infinity; continue }
    worst = max(worst, abs(b.minX - w.box.minX), abs(b.maxX - w.box.maxX))
}
check("selection where the words were (left and right edges within 0.5 pt)", worst < 0.5, "worst \(worst) pt")
let found = copy.findString("incommensurate", withOptions: .caseInsensitive)
check("PDFKit's find finds a word", found.count == 1 && found.first?.pages.first === copy.page(at: 0))

let text1 = copy.page(at: 1)!.string ?? ""
check("a crop box away from 0,0: the text is there", text1 == "Cropped page words stay put", text1)
let r1 = (text1 as NSString).range(of: "Cropped")
let b1 = copy.page(at: 1)!.selection(for: r1)!.bounds(for: copy.page(at: 1)!)
check("…and where it was put, in page space", abs(b1.minX - 60) < 0.5 && abs(b1.minY - 600) < 3, "\(b1)")

let turnedPage = copy.page(at: 2)!
turnedPage.rotation = 90   // as Lookup does when it opens the copy
let text2 = turnedPage.string ?? ""
check("a turned page reads in order once rotated", text2 == "Sideways page reads upright", text2)
let r2 = (text2 as NSString).range(of: "Sideways")
let b2 = turnedPage.selection(for: r2)!.bounds(for: turnedPage)
check("…its words' selection is where they were in page space", abs(b2.minX - 300) < 3 && abs(b2.minY - 100) < 0.5 && b2.height > b2.width,
      "\(b2)")

check("ligatures written as letters", copy.page(at: 3)!.string == "efficient field", copy.page(at: 3)!.string ?? "")

let nilURL = folder.appendingPathComponent("blank.pdf")
try! OCRWriter.write(geometry: [geometry[0], geometry[0]], text: [nil, OCRPageText(page: 1, source: .none, lines: [])], to: nilURL)
let blank = PDFDocument(url: nilURL)
check("pages without text are still written (every page is there)", blank?.pageCount == 2 && (blank?.page(at: 0)?.string ?? "").isEmpty)

let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
check("small: a few KB for these pages", size < 40_000, "\(size) bytes")

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
