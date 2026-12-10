import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for Save a Copy: which folders are temporary, the suggested name, telling the same file apart,
// the copy itself (a changeable file, replacing one there, never onto the PDF, nothing left behind), and moving a
// kept PDF's saved bookmarks, highlights and read text (the entries alone: never the real stores).
// Argument: a folder to work in (Checks/out/save-copy), then a PDF to copy.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let pdf = URL(fileURLWithPath: CommandLine.arguments[2])
let manager = FileManager.default
try? manager.removeItem(at: work)
try! manager.createDirectory(at: work, withIntermediateDirectories: true)

// Temporary folders.
let temp = URL(fileURLWithPath: "/var/folders/y6/abc/T/")
check("a browser's PDF under /var/folders is temporary",
      SaveCopy.isTemporary(URL(fileURLWithPath: "/var/folders/y6/abc/T/WebKitPDFs-aXJp5G/fluids.pdf"), temporaryDirectory: temp))
check("…also spelled /private/var/folders",
      SaveCopy.isTemporary(URL(fileURLWithPath: "/private/var/folders/y6/abc/T/WebKitPDFs-aXJp5G/fluids.pdf"), temporaryDirectory: temp))
check("/tmp is temporary", SaveCopy.isTemporary(URL(fileURLWithPath: "/tmp/x/paper.pdf"), temporaryDirectory: temp))
check("this Mac's own temporary folder is", SaveCopy.isTemporary(manager.temporaryDirectory.appendingPathComponent("a/b.pdf")))
check("a PDF in Drive/Books isn't",
      !SaveCopy.isTemporary(URL(fileURLWithPath: NSHomeDirectory() + "/Drive/Books/Toshi.pdf"), temporaryDirectory: temp))
check("a folder merely named like one isn't", !SaveCopy.isTemporary(URL(fileURLWithPath: "/Users/x/tmp/paper.pdf"), temporaryDirectory: temp)
      && !SaveCopy.isTemporary(URL(fileURLWithPath: "/var/foldersX/paper.pdf"), temporaryDirectory: temp))

// The name the save sheet starts with.
func name(_ path: String) -> String { SaveCopy.suggestedName(for: URL(fileURLWithPath: path)) }
check("the file's own name", name("/var/folders/T/WebKitPDFs-aXJp5G/2105.08074v2.pdf") == "2105.08074v2.pdf")
check("WebKit's six letters and dash for a second file of that name go",
      name("/var/folders/T/WebKitPDFs-aXJp5G/F6znvY-2105.08074v2.pdf") == "2105.08074v2.pdf",
      name("/var/folders/T/WebKitPDFs-aXJp5G/F6znvY-2105.08074v2.pdf"))
check("…only in WebKit's folder", name("/Users/x/Papers/F6znvY-notes.pdf") == "F6znvY-notes.pdf")
check("…and only six letters or digits", name("/var/folders/T/WebKitPDFs-a/Smith-2020.pdf") == "Smith-2020.pdf"
      && name("/var/folders/T/WebKitPDFs-a/ab cd-x.pdf") == "ab cd-x.pdf")

// The same file?
let original = work.appendingPathComponent("original.pdf")
try! manager.copyItem(at: pdf, to: original)
try! manager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: original.path)   // as browsers hand them over
let link = work.appendingPathComponent("link.pdf")
try? manager.createSymbolicLink(at: link, withDestinationURL: original)
let hard = work.appendingPathComponent("hard.pdf")
try? manager.linkItem(at: original, to: hard)
check("the same path is the same file", SaveCopy.isSameFile(original, URL(fileURLWithPath: work.path + "/./original.pdf")))
check("a link to it is", SaveCopy.isSameFile(original, link))
check("a hard link to it is", SaveCopy.isSameFile(original, hard))
check("another spelling of its name on a disk that ignores case is",
      SaveCopy.isSameFile(original, work.appendingPathComponent("ORIGINAL.pdf")))
check("another file isn't", !SaveCopy.isSameFile(original, work.appendingPathComponent("other.pdf")))

// The copy.
let kept = work.appendingPathComponent("Kept/paper.pdf")
try! manager.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
var copied = true
do { try SaveCopy.copy(original, to: kept) } catch { copied = false; check("copying", false, "\(error)") }
let same = (try? Data(contentsOf: kept)) == (try? Data(contentsOf: original))
check("the copy is the file, byte for byte", copied && same)
let mode = (try? manager.attributesOfItem(atPath: kept.path)[.posixPermissions] as? Int) ?? 0
check("…as a file you can change (the original was read-only)", mode == 0o644, String(mode, radix: 8))
check("the original is as it was", (try? manager.attributesOfItem(atPath: original.path)[.posixPermissions] as? Int) == 0o400)
// A name near the 255-byte limit (here 214 bytes, in Devanagari; the old temporary name added 45) is fine: the copy's temporary name doesn't grow with it.
let longName = String(repeating: "पृष्ठ", count: 14) + ".pdf"
let long = work.appendingPathComponent("Kept/\(longName)")
var longCopied = true
do { try SaveCopy.copy(original, to: long) } catch { longCopied = false; check("a long name", false, "\(error)") }
check("a long file name copies (\(longName.utf8.count) bytes)", longCopied && manager.fileExists(atPath: long.path))
// Replacing a file there.
let other = work.appendingPathComponent("Kept/old.pdf")
try! Data("not a pdf".utf8).write(to: other)
do { try SaveCopy.copy(original, to: other) } catch { check("replacing a file", false, "\(error)") }
check("replacing a file there: it's the PDF now", (try? Data(contentsOf: other)) == (try? Data(contentsOf: original)))
// Never onto the PDF itself.
for target in [original, link, hard] {
    var refused = false
    do { try SaveCopy.copy(original, to: target) } catch SaveCopy.Failure.original { refused = true } catch {}
    check("never onto the PDF itself (\(target.lastPathComponent))", refused)
}
check("…which is untouched", (try? manager.attributesOfItem(atPath: original.path)[.size] as? Int)
      == (try? manager.attributesOfItem(atPath: pdf.path)[.size] as? Int))
// A folder in the way, or a folder that isn't there: an error and nothing left behind.
let folder = work.appendingPathComponent("Kept/folder.pdf")
try! manager.createDirectory(at: folder, withIntermediateDirectories: true)
var inTheWay = false
do { try SaveCopy.copy(original, to: folder) } catch SaveCopy.Failure.folderInTheWay { inTheWay = true } catch {}
check("a folder of that name: refused, the folder kept", inTheWay && manager.fileExists(atPath: folder.path))
var missing = false
do { try SaveCopy.copy(original, to: work.appendingPathComponent("Nowhere/x.pdf")) } catch { missing = true }
check("a folder that isn't there: an error", missing)
let leftovers = ((try? manager.contentsOfDirectory(atPath: kept.deletingLastPathComponent().path)) ?? []).filter { $0.hasPrefix(".") }
check("no half-made copies left behind", leftovers.isEmpty, "\(leftovers)")

// Moving a kept PDF's saved entries.
let mark = Bookmark(name: "p. 3", position: ReadingPosition(page: 2, x: 0, y: 500, scale: nil))
let otherMark = Bookmark(name: "p. 9", position: ReadingPosition(page: 8, x: 0, y: 300, scale: nil))
let tempEntry = BookmarkedFile(path: "/var/folders/T/W/paper.pdf", pdfID: "id1", pageCount: 12, fileID: "VOL:1", bookmarks: [mark, otherMark])
let unrelated = BookmarkedFile(path: "/Books/book.pdf", pdfID: "id9", pageCount: 300, bookmarks: [])
var moved = BookmarkMatching.moving([unrelated, tempEntry], at: 1, to: "/Papers/paper.pdf", fileID: "VOL:2", merge: BookmarkedFile.join)
check("moved: one entry, at the new path with the new file number",
      moved.count == 2 && moved.contains { $0.path == "/Papers/paper.pdf" && $0.fileID == "VOL:2" && $0.bookmarks.count == 2 }
      && !moved.contains { $0.path == tempEntry.path } && moved.contains { $0 == unrelated })
// A copy of the same PDF saved there before: the bookmarks join, one at the same spot isn't added twice.
let earlier = BookmarkedFile(path: "/Papers/paper.pdf", pdfID: "id1", pageCount: 12, fileID: "VOL:3",
                             bookmarks: [Bookmark(name: "mine", position: mark.position)])
moved = BookmarkMatching.moving([earlier, tempEntry], at: 1, to: "/Papers/paper.pdf", fileID: "VOL:2", merge: BookmarkedFile.join)
check("saved over a copy of the same PDF: the bookmarks join, the same spot once",
      moved.count == 1 && moved[0].bookmarks.map(\.name) == ["mine", "p. 9"] && moved[0].fileID == "VOL:2",
      "\(moved.map { $0.bookmarks.map(\.name) })")
// Another PDF that was there (the copy replaced it): its entry gives way.
let replaced = BookmarkedFile(path: "/Papers/paper.pdf", pdfID: "other", pageCount: 40, bookmarks: [otherMark])
moved = BookmarkMatching.moving([replaced, tempEntry], at: 1, to: "/Papers/paper.pdf", fileID: "VOL:2", merge: BookmarkedFile.join)
check("saved over another PDF: the kept one's entry takes the place", moved.count == 1 && moved[0].pdfID == "id1" && moved[0].bookmarks.count == 2)
check("the same PDF: page count and ID (when both have one)", BookmarkMatching.samePDF(tempEntry, earlier)
      && !BookmarkMatching.samePDF(tempEntry, replaced)
      && BookmarkMatching.samePDF(tempEntry, BookmarkedFile(path: "/x", pdfID: nil, pageCount: 12, bookmarks: [])))

// Highlights and notes join by id.
func highlight(_ id: String) -> Highlight {
    Highlight(id: id, color: "yellow", pieces: [TextPiece(page: 1, location: 0, length: 4)], rects: [PageRect(page: 1, CGRect(x: 0, y: 0, width: 10, height: 10))], text: id)
}
var keptFile = AnnotatedFile(path: "/Papers/paper.pdf", pdfID: "id1", pageCount: 12, highlights: [highlight("a")],
                             notes: [PageNote(id: "n1", color: "blue", page: 0, x: 1, y: 2)])
let tempFile = AnnotatedFile(path: "/var/folders/T/W/paper.pdf", pdfID: "id1", pageCount: 12, highlights: [highlight("a"), highlight("b")],
                             notes: [PageNote(id: "n1", color: "blue", page: 0, x: 1, y: 2), PageNote(id: "n2", color: "blue", page: 3, x: 1, y: 2)])
AnnotatedFile.join(&keptFile, tempFile)
check("highlights and notes join, each once", keptFile.highlights.map(\.id) == ["a", "b"] && keptFile.notes.map(\.id) == ["n1", "n2"])

// Read text: a finished one is kept over an unfinished one.
func text(_ id: String, complete: Bool) -> OCREntry {
    OCREntry(id: id, path: "/p", pdfID: nil, pageCount: 10, fileID: nil, size: 1, modified: 0, sha256: nil, pages: "",
             complete: complete, format: 1, layout: 1, engine: "")
}
var there = text("there", complete: true)
OCREntry.join(&there, text("moved", complete: false))
check("read text: a finished one there stays over an unfinished one", there.id == "there")
OCREntry.join(&there, text("moved", complete: true))
check("…a finished one moved in replaces it", there.id == "moved")
var unfinished = text("there", complete: false)
OCREntry.join(&unfinished, text("moved", complete: false))
check("…of two unfinished, the one being moved", unfinished.id == "moved")

try? manager.removeItem(at: work)
exit(failures == 0 ? 0 : 1)
