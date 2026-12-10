import Foundation
import CoreGraphics
@testable import Lookup

// Window-free checks for highlights and notes: joining overlapping highlights, notes kept, changes and their undo,
// page order and the item at the reading line, Copy Highlights and Notes' text, colours (a deleted one falls back),
// and the saved form loading back. Saving to the file is checked by the highlights test app (its own bundle id).
launchStart = CFAbsoluteTimeGetCurrent()

var failures = 0, passes = 0
@MainActor func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok { passes += 1 } else { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

func piece(_ page: Int, _ location: Int, _ length: Int) -> TextPiece { TextPiece(page: page, location: location, length: length) }
func line(_ page: Int, x: Double, y: Double, width: Double = 200, height: Double = 12) -> PageRect {
    PageRect(page: page, CGRect(x: x, y: y, width: width, height: height))
}
func highlight(_ id: String, _ pieces: [TextPiece], _ rects: [PageRect], note: String? = nil, color: String = "yellow") -> Highlight {
    Highlight(id: id, color: color, pieces: pieces, rects: rects, text: id, note: note, created: Date(timeIntervalSince1970: 0))
}

// Overlaps and joining
check("overlapping pieces on a page overlap", HighlightLogic.overlaps([piece(3, 10, 20)], [piece(3, 25, 10)]))
check("touching pieces don't", !HighlightLogic.overlaps([piece(3, 10, 20)], [piece(3, 30, 5)]))
check("the same range on another page doesn't", !HighlightLogic.overlaps([piece(3, 10, 20)], [piece(4, 10, 20)]))
check("a piece inside another overlaps", HighlightLogic.overlaps([piece(0, 0, 100)], [piece(0, 40, 2)]))
let joined = HighlightLogic.union([piece(5, 30, 10), piece(4, 50, 20), piece(5, 0, 10), piece(5, 8, 5), piece(5, 40, 3)])
check("union: per page, overlapping and touching runs join, in page order",
      joined == [piece(4, 50, 20), piece(5, 0, 13), piece(5, 30, 13)], "\(joined)")
check("union drops empty pieces", HighlightLogic.union([piece(1, 4, 0), piece(1, 9, 2)]) == [piece(1, 9, 2)])
check("joined notes: in order, blank line between, empty ones dropped",
      HighlightLogic.joinNotes([" First ", nil, "  \n ", "Second\nline"]) == "First\n\nSecond\nline")
check("no notes: nil", HighlightLogic.joinNotes([nil, " "]) == nil)
check("a note of spaces is no note", highlight("a", [], [], note: "  \n").hasNote == false && highlight("b", [], [], note: "x").hasNote)

// Changes and undo
var file = AnnotatedFile(path: "/a.pdf", pdfID: "ab", pageCount: 10, fileID: nil)
let first = highlight("h1", [piece(1, 0, 10)], [line(1, x: 72, y: 600)])
let undoAdd = HighlightChange.apply(HighlightChange(highlights: [first]), to: &file)
check("adding a highlight", file.highlights == [first] && undoAdd == HighlightChange(removedHighlights: ["h1"]))
var recoloured = first
recoloured.color = "green"
let undoRecolour = HighlightChange.apply(HighlightChange(highlights: [recoloured]), to: &file)
check("replacing it (same id) keeps one, its undo puts the old one back",
      file.highlights == [recoloured] && undoRecolour == HighlightChange(highlights: [first]))
_ = HighlightChange.apply(undoRecolour, to: &file)
check("undo of the change", file.highlights == [first])
let note = PageNote(id: "n1", color: "blue", page: 2, x: 30, y: 500, text: "Hello", created: Date(timeIntervalSince1970: 0))
_ = HighlightChange.apply(HighlightChange(notes: [note]), to: &file)
let undoRemove = HighlightChange.apply(HighlightChange(removedHighlights: ["h1"], removedNotes: ["n1"]), to: &file)
check("removing both; undo brings both back", file.isEmpty && undoRemove == HighlightChange(highlights: [first], notes: [note]))
let redo = HighlightChange.apply(undoRemove, to: &file)
check("undo then redo", file.highlights == [first] && file.notes == [note] && redo == HighlightChange(removedHighlights: ["h1"], removedNotes: ["n1"]))
let missing = HighlightChange.apply(HighlightChange(removedHighlights: ["nope"]), to: &file)
check("removing what isn't there changes nothing", missing.isEmpty && file.highlights.count == 1)

// Where things start, and page order
let twoLines = highlight("two", [piece(4, 0, 80)], [line(4, x: 100, y: 500), line(4, x: 72, y: 486, width: 80)])
check("a highlight starts at its first line's top-left", twoLines.start() == ReadingPosition(page: 4, x: 100, y: 512, scale: nil),
      "\(twoLines.start())")
check("its last line is the lowest", twoLines.lastLine == line(4, x: 72, y: 486, width: 80))
let acrossPages = highlight("across", [piece(4, 70, 20), piece(5, 0, 10)], [line(4, x: 72, y: 60), line(5, x: 72, y: 700)])
check("across pages: starts on the first page, ends on the last", acrossPages.firstPage == 4 && acrossPages.lastLine?.page == 5)
// Lines in reading order (as PDFKit gives them): the last is the end, even when it's higher up (a second column).
let twoColumns = highlight("cols", [piece(2, 0, 90)], [line(2, x: 72, y: 100, width: 220), line(2, x: 320, y: 700, width: 220)])
check("in two columns the last line is the one in the second column", twoColumns.lastLine == line(2, x: 320, y: 700, width: 220))
// On a turned page, a highlight starts at its line's corner that is top-left as shown, and going there puts the view a
// little above it, at the page's left edge as shown (page space is turned: "up" runs along x at 90° and 270°).
let turned = highlight("turned", [piece(1, 0, 10)], [line(1, x: 100, y: 500, width: 200)])
let box = CGRect(x: 0, y: 0, width: 612, height: 792)
let corners = [0, 90, 180, 270].map { turned.start(rotation: $0) }.map { "\(Int($0.x)),\(Int($0.y))" }
check("a turned page: the start is the shown top-left corner", corners == ["100,512", "100,500", "300,500", "300,512"], "\(corners)")
let jumps = [0, 90, 180, 270].map { HighlightItem.highlight(turned).jumpPosition(rotation: $0, box: box) }.map { "\(Int($0.x)),\(Int($0.y))" }
check("…going to it: a little above, at the shown left edge", jumps == ["0,536", "76,0", "612,476", "324,792"], "\(jumps)")
// Two on one line of a page turned 180°: the one on the left as shown (higher page x) first.
let leftShown = highlight("left", [piece(1, 0, 5)], [line(1, x: 400, y: 300, width: 50)])
let rightShown = highlight("right", [piece(1, 10, 5)], [line(1, x: 100, y: 300, width: 50)])
let sameLine = HighlightLogic.inPageOrder([.highlight(rightShown), .highlight(leftShown)], rotation: { _ in 180 })
check("a turned page: two on one line in order as shown", sameLine.map(\.id) == [HighlightItem.highlight(leftShown).id, HighlightItem.highlight(rightShown).id])
// The pencil goes just after the line's end as the page is shown.
let lineRect = CGRect(x: 100, y: 500, width: 200, height: 12)
let s = PageMarks.pencilSize
check("pencil, upright page: right of the line", PageMarks.pencilRect(after: lineRect, rotation: 0) == CGRect(x: 301, y: 506 - s / 2, width: s, height: s))
check("pencil, page turned 90°: past the line's top in page space", PageMarks.pencilRect(after: lineRect, rotation: 90).minY == 513)
check("pencil, page turned 180°: left of the line", PageMarks.pencilRect(after: lineRect, rotation: 180).maxX == 99)
check("pencil, page turned 270°: below the line in page space", PageMarks.pencilRect(after: lineRect, rotation: -90).maxY == 499)
let high = highlight("high", [piece(4, 0, 5)], [line(4, x: 72, y: 700)])
let freeNote = PageNote(id: "free", color: "yellow", page: 4, x: 20, y: 600)
let earlier = PageNote(id: "p2", color: "yellow", page: 2, x: 500, y: 100)
let ordered = HighlightLogic.inPageOrder([.highlight(twoLines), .note(freeNote), .highlight(high), .note(earlier), .highlight(acrossPages)])
check("page order: by page, then top to bottom", ordered.map(\.id) == ["p2", "high", "free", "two", "across"], "\(ordered.map(\.id))")
let reading = HighlightLogic.item(in: ordered, at: [ReadingPosition(page: 4, x: 100, y: 550, scale: nil)])
check("the item being read: the last at or above the reading line", reading?.id == "free", reading?.id ?? "none")
let spread = HighlightLogic.item(in: ordered, at: [ReadingPosition(page: 3, x: 0, y: 100, scale: nil), ReadingPosition(page: 4, x: 0, y: 650, scale: nil)])
check("two pages side by side: the right page's if it has one at or above the line", spread?.id == "high", spread?.id ?? "none")
check("nothing above the line on the first page: nil",
      HighlightLogic.item(in: ordered, at: [ReadingPosition(page: 1, x: 0, y: 800, scale: nil)]) == nil)

// Copy Highlights and Notes
let text = HighlightExport.text(title: "Viscous electron fluids", entries: [
    .init(chapter: nil, pageLabel: "iv", text: "A preface\nline", note: nil),
    .init(chapter: "3.1 Transport", pageLabel: "16", text: "the heat flux is proportional", note: "Check this\n\nagainst eq. 3.2"),
    .init(chapter: "3.1 Transport", pageLabel: "17", text: nil, note: "Free note"),
    .init(chapter: "3.2 Magnetization", pageLabel: "18", text: "Onsager", note: nil),
])
let expected = """
# Viscous electron fluids

- p. iv: \u{201C}A preface line\u{201D}

## 3.1 Transport
- p. 16: \u{201C}the heat flux is proportional\u{201D}
  Note: Check this / against eq. 3.2
- p. 17, note: Free note

## 3.2 Magnetization
- p. 18: \u{201C}Onsager\u{201D}

"""
check("Copy Highlights and Notes: title, chapters, pages, notes", text == expected, "\n" + text)

// Colours
let palette = HighlightPalette(colors: HighlightColor.defaults, followsPageColors: true)
check("five unnamed default colours", HighlightColor.defaults.count == 5 && HighlightColor.defaults.allSatisfy { $0.name == nil })
check("a colour's id finds it", palette.color(for: "green") == HighlightColor.defaults[1].color)
check("a deleted colour draws in the first", palette.color(for: "gone") == HighlightColor.defaults[0].color)
check("unnamed defaults are spoken by colour", HighlightColor.defaults[3].spokenName(at: 3) == "pink")
check("a named colour is spoken by its name", HighlightColor(id: "x", name: " Question ", color: .white).spokenName(at: 5) == "Question")
check("an unnamed new colour is spoken by its place", HighlightColor.new(.white).spokenName(at: 5) == "colour 6")

// The saved form loads back
var saved = AnnotatedFile(path: "/b.pdf", pdfID: nil, pageCount: 3, fileID: "vol:9")
saved.highlights = [twoLines]
saved.notes = [freeNote]
let data = try! JSONEncoder().encode([saved])
let loaded = try? JSONDecoder().decode([AnnotatedFile].self, from: data)
check("saved and read back", loaded == [saved])
check("matching finds a PDF's entry by path", BookmarkMatching.index(in: [saved], path: "/b.pdf", pdfID: nil, pageCount: 3, exists: { _ in true }) == 0)
check("and a moved one by its file number", BookmarkMatching.index(in: [saved], path: "/c.pdf", pdfID: nil, pageCount: 3, fileID: "vol:9",
                                                                     exists: { $0 == "/c.pdf" }) == 0)

// The Highlights list's page label is as wide as it needs ("xxxviii"), at least as wide as a short number's.
check("Highlights rows: a short page number keeps the usual width, a long label gets more",
      HighlightCellView.pageWidth(for: "12") == 34 && HighlightCellView.pageWidth(for: "xxxviii") > 34,
      "\(HighlightCellView.pageWidth(for: "xxxviii"))")

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
