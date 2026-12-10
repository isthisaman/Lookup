import AppKit
import PDFKit
@testable import Lookup

// Checks for reading a scanned book with real Vision (no window): the scanned test book's known words are found
// (matched loosely, since recognition varies across macOS updates), in reading order, on the turned and cropped pages
// too; a page with real text keeps it exactly; reading carries on from a journal; and the helper process (this
// executable started with --ocr-helper) reads a book and reports progress.
launchStart = CFAbsoluteTimeGetCurrent()
OCRHelper.runIfRequested()   // when started as the helper (below), read and exit here

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let source = URL(fileURLWithPath: CommandLine.arguments[2])
try? FileManager.default.removeItem(at: out)
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let original = PDFDocument(url: source)!
check("the book's contents titles become Vision's custom words",
      Set(OCREngine.contentsWords(of: original)).isSuperset(of: ["Chapter", "Columns", "Sideways"]), "\(OCREngine.contentsWords(of: original))")

// Read it in this process.
var calls: [(Int, Int)] = []
let job = OCRHelper.Job(source: source.path, folder: out.path, id: "book", languages: [])
let started = Date()
do { try OCRHelper.run(job) { calls.append(($0, $1)) } } catch { check("reading runs", false, "\(error)") }
let seconds = Date().timeIntervalSince(started)
let files = OCRFiles(folder: out, id: "book")
check("progress from 0 to 10 of 10", calls.first.map { $0 == (0, 10) } == true && calls.last.map { $0 == (10, 10) } == true
      && calls.count == 11, "\(calls)")
check("the copy and its words are written, the journal removed", FileManager.default.fileExists(atPath: files.copy.path)
      && FileManager.default.fileExists(atPath: files.words.path) && !FileManager.default.fileExists(atPath: files.journal.path))
print(String(format: "      (read in %.1f s)", seconds))

guard let copy = PDFDocument(url: files.copy) else { print("FAIL  the copy opens"); exit(1) }
check("one page per page", copy.pageCount == original.pageCount)
func folded(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " } }
func text(_ i: Int) -> String { folded(copy.page(at: i)?.string?.replacingOccurrences(of: "\n", with: " ") ?? "") }
func has(_ i: Int, _ phrase: String) -> Bool { text(i).contains(folded(phrase)) }

check("page 1: its sentences", has(0, "Chapter One") && has(0, "The quick brown fox jumps over the lazy dog")
      && has(0, "Magnetic fields bend the paths of moving charges"), text(0))
let columns = text(1)
func at(_ s: String) -> Int { columns.range(of: s).map { columns.distance(from: columns.startIndex, to: $0.lowerBound) } ?? -1 }
check("page 2: the left column before the right", at("alpha bravo charlie") >= 0 && at("golf hotel india") >= 0 && at("juliet kilo lima") >= 0
      && at("golf hotel india") < at("right column first line") && at("left column first line") < at("alpha bravo charlie"), columns)
check("page 3: the caption", has(2, "Figure 1") && has(2, "A test figure with a caption"), text(2))
copy.page(at: 3)?.rotation = original.page(at: 3)!.rotation   // as Lookup does when it opens the copy
check("page 4, turned: reads upright", has(3, "Sideways page reads upright") && has(3, "Tables are often printed turned"), text(3))
let turned = copy.page(at: 3)!
let rt = ((turned.string ?? "") as NSString).range(of: "Sideways")
let bt = rt.location == NSNotFound ? CGRect.null : turned.selection(for: rt)!.bounds(for: turned)
check("…and its words run up the page (tall and thin in page space)", !bt.isNull && bt.height > bt.width * 2, "\(bt)")
check("page 5, cropped: its words", has(4, "Cropped page with an offset box"), text(4))
let cropped = copy.page(at: 4)!
let rc = ((cropped.string ?? "") as NSString).range(of: "Cropped")
let bc = rc.location == NSNotFound ? CGRect.null : cropped.selection(for: rc)!.bounds(for: cropped)
check("…where they are on the page (x ≈ 80, y ≈ 660 in page space)", !bc.isNull && abs(bc.minX - 80) < 6 && abs(bc.minY - 657) < 8, "\(bc)")
check("page 6, real text: kept exactly", copy.page(at: 5)?.string == "This page has real text already.\nIts words are carried over as they are.",
      copy.page(at: 5)?.string ?? "")
let words = OCRWords.read(files.words) ?? []
check("…marked as its own text, the others as recognised", words.first { $0.page == 5 }?.source == .own
      && words.first { $0.page == 0 }?.source == .recognised)
check("page 7, handwriting-like: some words", has(6, "magnets") || has(6, "notes") || has(6, "curl"), text(6))
check("pages 8–10", (7...9).allSatisfy { has($0, "Page \($0 + 1) of the test book") && has($0, "Physics books are often scanned") })
let found = copy.findString("quick brown", withOptions: .caseInsensitive)
check("PDFKit's find finds a phrase", found.count == 1)
let r0 = ((copy.page(at: 0)!.string ?? "") as NSString).range(of: "quick")
let b0 = r0.location == NSNotFound ? CGRect.null : copy.page(at: 0)!.selection(for: r0)!.bounds(for: copy.page(at: 0)!)
// "The quick…" is drawn at x 72 on the 650 pt baseline, 14 pt Helvetica: "quick" starts ≈ 98, its box's bottom ≈ 646.
check("a word's selection is where the picture shows it (\"quick\" ≈ x 98, y 646)", !b0.isNull && abs(b0.minX - 98) < 5 && abs(b0.minY - 646) < 5, "\(b0)")

// Carrying on: a journal holding pages 0–4 (as if stopped there); only the rest is read.
let resume = OCRFiles(folder: out, id: "resume")
for page in words.filter({ $0.page < 5 }) { try! OCRJournal.append(page, to: resume.journal) }
var resumed: [(Int, Int)] = []
try? OCRHelper.run(OCRHelper.Job(source: source.path, folder: out.path, id: "resume", languages: [])) { resumed.append(($0, $1)) }
check("carrying on reads only the pages not read yet", resumed.first.map { $0 == (5, 10) } == true && resumed.count == 6, "\(resumed)")
check("…and makes the same copy", PDFDocument(url: resume.copy).map { c in (0..<10).allSatisfy { c.page(at: $0)?.string == copy.page(at: $0)?.string || $0 == 3 } } == true)

// The helper process: this executable started with --ocr-helper.
let helperJob = OCRHelper.Job(source: source.path, folder: out.path, id: "helper", languages: ["de"])
let process = Process()
process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
process.arguments = [OCRHelper.flag, String(data: try! JSONEncoder().encode(helperJob), encoding: .utf8)!]
let pipe = Pipe()
process.standardOutput = pipe
try! process.run()
let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
process.waitUntilExit()
let lines = output.split(separator: "\n").map(String.init)
check("the helper reports progress, then finished, and exits with 0", lines.first == "progress 0 10" && lines.contains("progress 10 10")
      && lines.last == "finished" && process.terminationStatus == 0, lines.suffix(3).joined(separator: " | "))
check("…and writes the copy", PDFDocument(url: OCRFiles(folder: out, id: "helper").copy)?.pageCount == 10)
let bad = Process()
bad.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
bad.arguments = [OCRHelper.flag, "{\"source\": \"/nowhere.pdf\", \"folder\": \"\(out.path)\", \"id\": \"bad\", \"languages\": []}"]
let badPipe = Pipe()
bad.standardOutput = badPipe
try! bad.run()
let badOutput = String(decoding: badPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
bad.waitUntilExit()
check("a book it can't open: an error line and a non-zero exit", badOutput.hasPrefix("error ") && bad.terminationStatus != 0, badOutput)

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
