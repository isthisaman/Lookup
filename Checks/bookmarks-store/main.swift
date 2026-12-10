import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for bookmarks: finding a PDF's entry (by path, a moved file by its ID), names, order, saving,
// and ⌘;'s ranking of contents entries and bookmarks.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

// Which saved entry is a PDF's.
let thesis = BookmarkedFile(path: "/Books/thesis.pdf", pdfID: "abc", pageCount: 63, bookmarks: [])
let paper = BookmarkedFile(path: "/Books/paper.pdf", pdfID: nil, pageCount: 4, bookmarks: [])
let files = [thesis, paper]
func find(_ path: String, _ id: String?, _ pages: Int, existing: Set<String>) -> Int? {
    BookmarkMatching.index(in: files, path: path, pdfID: id, pageCount: pages, exists: { existing.contains($0) })
}
check("the same path: its entry", find("/Books/thesis.pdf", "abc", 63, existing: ["/Books/thesis.pdf"]) == 0)
check("renamed or moved (the old path is gone): found by its ID", find("/Elsewhere/Nisarg.pdf", "abc", 63, existing: []) == 0)
check("a copy (the old path is still there): its own, none yet", find("/Copy/thesis.pdf", "abc", 63, existing: ["/Books/thesis.pdf"]) == nil)
check("the same ID with other page counts: not the same PDF", find("/Elsewhere/x.pdf", "abc", 64, existing: []) == nil)
check("a PDF without an ID or file number: by path only", find("/Books/paper.pdf", nil, 4, existing: []) == 1 && find("/Moved/paper.pdf", nil, 4, existing: []) == nil)

// Without an ID, a renamed or moved file is found by its file number (same disk); a copy is another file.
let scan = BookmarkedFile(path: "/Scans/old.pdf", pdfID: nil, pageCount: 120, fileID: "VOL:42", bookmarks: [])
@MainActor func findScan(_ path: String, fileID: String?, pages: Int = 120, existing: Set<String> = []) -> Int? {
    BookmarkMatching.index(in: [scan], path: path, pdfID: nil, pageCount: pages, fileID: fileID, exists: { existing.contains($0) })
}
check("no ID, renamed or moved on the same disk: found by its file number", findScan("/Scans/new name.pdf", fileID: "VOL:42") == 0)
check("…not a copy, nor with the old path still there, nor with other page counts", findScan("/Copy/old.pdf", fileID: "VOL:43") == nil
      && findScan("/Scans/new.pdf", fileID: "VOL:42", existing: ["/Scans/old.pdf"]) == nil
      && findScan("/x.pdf", fileID: "VOL:42", pages: 121) == nil)
// Two copies of one PDF (the same ID) moved together: each is its own file, so each keeps its own.
let original1 = BookmarkedFile(path: "/Papers/paper.pdf", pdfID: "same", pageCount: 9, fileID: "VOL:1", bookmarks: [])
let copy1 = BookmarkedFile(path: "/Papers/paper copy.pdf", pdfID: "same", pageCount: 9, fileID: "VOL:2", bookmarks: [])
@MainActor func findPaper(_ path: String, fileID: String?, pdfID: String? = "same") -> Int? {
    BookmarkMatching.index(in: [original1, copy1], path: path, pdfID: pdfID, pageCount: 9, fileID: fileID, exists: { _ in false })
}
check("copies moved together: each finds its own (file number first)", findPaper("/Moved/paper copy.pdf", fileID: "VOL:2") == 1
      && findPaper("/Moved/paper.pdf", fileID: "VOL:1") == 0)
check("…moved to another disk (a new file): found by the ID", findPaper("/Volumes/USB/paper.pdf", fileID: "USB:7") == 0)
check("…the same file number with another ID: not the same PDF", findPaper("/x.pdf", fileID: "VOL:2", pdfID: "other") == nil)

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bookmarks-store-\(getpid())")
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let original = folder.appendingPathComponent("a.pdf"), renamed = folder.appendingPathComponent("b.pdf"), copy = folder.appendingPathComponent("c.pdf")
try? Data("%PDF-1.4".utf8).write(to: original)
let numberBefore = BookmarkKey.fileID(of: original.path)
try? FileManager.default.moveItem(at: original, to: renamed)
try? FileManager.default.copyItem(at: renamed, to: copy)
check("a file keeps its number when renamed; a copy gets its own", numberBefore != nil
      && BookmarkKey.fileID(of: renamed.path) == numberBefore && BookmarkKey.fileID(of: copy.path) != numberBefore,
      "\(numberBefore ?? "nil") \(BookmarkKey.fileID(of: renamed.path) ?? "nil") \(BookmarkKey.fileID(of: copy.path) ?? "nil")")
try? FileManager.default.removeItem(at: folder)

// Names.
check("named after the chapter and the printed page", BookmarkNaming.name(chapter: "3.1 Transport and\nMagnetization  Currents", pageLabel: "16")
      == "3.1 Transport and Magnetization Currents · p. 16")
check("without a contents entry: just the page", BookmarkNaming.name(chapter: nil, pageLabel: "xii") == "p. xii"
      && BookmarkNaming.name(chapter: "  ", pageLabel: "3") == "p. 3")

// Order and spots.
func mark(_ page: Int, _ y: Double) -> Bookmark { Bookmark(name: "b\(page)", position: ReadingPosition(page: page, x: 0, y: y, scale: 1.5)) }
let sorted = [mark(9, 300), mark(2, 700), mark(9, 600)].sorted { Bookmark.pageOrder($0, $1) }.map { ($0.position.page, $0.position.y) }
check("page order: by page, then top to bottom", sorted.map(\.0) == [2, 9, 9] && sorted.map(\.1) == [700, 600, 300])
check("a bookmark keeps no zoom", mark(1, 1).position.scale == nil)
check("the same spot (within a couple of points)", mark(5, 400).isAt(ReadingPosition(page: 5, x: 1, y: 401, scale: nil))
      && !mark(5, 400).isAt(ReadingPosition(page: 5, x: 0, y: 380, scale: nil)))
check("earlier / later", ReadingPosition(page: 3, x: 0, y: 100, scale: nil).comesBefore(ReadingPosition(page: 4, x: 0, y: 700, scale: nil))
      && ReadingPosition(page: 4, x: 0, y: 700, scale: nil).comesBefore(ReadingPosition(page: 4, x: 0, y: 100, scale: nil))
      && !ReadingPosition(page: 4, x: 0, y: 500, scale: nil).comesBefore(ReadingPosition(page: 4, x: 0, y: 501, scale: nil)))

// Turned pages: "down" as the page is shown.
func spot(_ x: Double, _ y: Double) -> ReadingPosition { ReadingPosition(page: 7, x: x, y: y, scale: nil) }
check("a page turned a quarter (90°): down the page runs along x", spot(100, 0).comesBefore(spot(300, 0), rotation: 90)
      && !spot(300, 0).comesBefore(spot(100, 0), rotation: 90))
check("…270°: along x the other way; 180°: upward in page space", spot(300, 0).comesBefore(spot(100, 0), rotation: 270)
      && spot(0, 100).comesBefore(spot(0, 300), rotation: 180) && spot(0, 300).comesBefore(spot(0, 100), rotation: 0))
let turned = [Bookmark(name: "lower", position: spot(300, 0)), Bookmark(name: "upper", position: spot(100, 0))]
check("page order on a turned page: top to bottom as shown", turned.sorted { Bookmark.pageOrder($0, $1, rotation: 90) }.map(\.name) == ["upper", "lower"])

// Saving.
var saved = thesis
saved.bookmarks = [mark(9, 600)]
let decoded = (try? JSONEncoder().encode([saved])).flatMap { try? JSONDecoder().decode([BookmarkedFile].self, from: $0) }
check("saved and read back as they were", decoded == [saved])

// ⌘;: chapters and bookmarks ranked like ⌘K.
let chapters = ["1 Introduction", "2 Basics", "3 Theory", "3.1 Transport and Magnetization Currents", "Introduction"]
var candidates = [TabSearchCandidate(title: "My note · p. 20", folder: "", kind: .bookmark, recency: 0, isCurrent: false, trailing: "20")]
for (order, title) in chapters.enumerated() {
    let inTheory = title.hasPrefix("3.") || title == "Introduction"
    candidates.append(TabSearchCandidate(title: title, folder: inTheory ? "3 Theory" : "", kind: .chapter,
                                         recency: UInt64(chapters.count - order), isCurrent: false,
                                         detail: inTheory ? "in 3 Theory" : "", trailing: "\(order + 1)"))
}
@MainActor func top(_ query: String) -> String { TabSearchMatcher.rank(query, candidates).first.map { candidates[$0.index].title } ?? "none" }
check("“mag cur” finds the section", top("mag cur") == "3.1 Transport and Magnetization Currents", top("mag cur"))
check("a bookmark is found by its name", top("note") == "My note · p. 20")
check("a sub-section is found by its chapter too (“theory intro”)", top("theory intro") == "Introduction", top("theory intro"))
let empty = TabSearchMatcher.rank("", candidates).map { candidates[$0.index].title }
check("nothing typed: bookmarks first, then the contents in book order", empty == ["My note · p. 20"] + chapters, "\(empty)")

exit(failures == 0 ? 0 : 1)
