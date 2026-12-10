import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for renaming a PDF: the rule for a new name, telling paths and files apart, the file watch that
// follows a PDF renamed or moved elsewhere (a temporary folder; the watch's own run loop), finding a saved tab's file
// from its bookmark after it was renamed while nothing watched it, and the stores never moving an entry back to a
// path that's gone. Arguments: a folder to work in (Checks/out/file-rename), then a PDF to copy.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}
func spin(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let pdf = URL(fileURLWithPath: CommandLine.arguments[2])
let manager = FileManager.default
try? manager.removeItem(at: work)
try! manager.createDirectory(at: work, withIntermediateDirectories: true)

// MARK: The rule for a new name

let book = work.appendingPathComponent("kinetic.pdf")
try! manager.copyItem(at: pdf, to: book)
manager.createFile(atPath: work.appendingPathComponent("other.pdf").path, contents: Data("x".utf8))
func problem(_ name: String) -> String? { FileRename.problem(name, for: book) }
check("a good name is fine", problem("Kinetic Theory") == nil)
check("…its extension is kept", FileRename.url("Kinetic Theory", for: book).lastPathComponent == "Kinetic Theory.pdf")
check("…typed with it, it isn't added twice", FileRename.url("notes.PDF", for: book).lastPathComponent == "notes.PDF")
check("the field shows the name without its extension", FileRename.editableName(of: book) == "kinetic")
check("an empty name isn't", problem("   ") != nil)
check("nor one with / or :", problem("a/b") != nil && problem("a:b") != nil)
check("nor one starting with . (a hidden file)", problem(".kinetic") != nil)
check("nor one too long (255 bytes, counted decomposed)", problem(String(repeating: "é", count: 128)) != nil
      && problem(String(repeating: "e", count: 200)) == nil)
check("nor another file's", problem("other") != nil, problem("other") ?? "")
check("the same name is fine (nothing happens)", problem("kinetic") == nil)
check("a change of case only is fine (the same file on this disk)", problem("Kinetic") == nil, problem("Kinetic") ?? "")
check("accents and Devanagari are fine", problem("Théorie cinétique") == nil && problem("गतिज सिद्धांत") == nil)

// MARK: Paths and files

check("/var and /private/var are the same place", FileRename.samePlace("/var/folders/x/a.pdf", "/private/var/folders/x/a.pdf"))
check("…shown as /var", FileRename.shownPath("/private/var/folders/x/a.pdf") == "/var/folders/x/a.pdf"
      && FileRename.shownPath("/Users/me/a.pdf") == "/Users/me/a.pdf")
check("a change of case is another place", !FileRename.samePlace(book.path, work.appendingPathComponent("Kinetic.pdf").path))
check("…but the same file", FileRename.isSameFile(book, work.appendingPathComponent("Kinetic.pdf")))
check("Trash folders", FileRename.isInTrash("/Users/me/.Trash/a.pdf") && FileRename.isInTrash("/Volumes/X/.Trashes/501/a.pdf")
      && !FileRename.isInTrash("/Users/me/Trash notes/a.pdf"))

// MARK: Renaming

let renamed = FileRename.url("Kinetic Theory", for: book)
var renameError: Error?
do { try FileRename.rename(book, to: renamed) } catch { renameError = error }
check("renaming moves the file", renameError == nil && manager.fileExists(atPath: renamed.path) && !manager.fileExists(atPath: book.path))
var overError: Error?
do { try FileRename.rename(renamed, to: work.appendingPathComponent("other.pdf")) } catch { overError = error }
check("…never over another file", overError != nil && manager.fileExists(atPath: renamed.path))
try! FileRename.rename(renamed, to: book)

// MARK: Following a file renamed or moved elsewhere

MainActor.assumeIsolated {
    let watcher = FileWatcher.shared
    var open = [book.path]
    var moves: [(String, String)] = []
    watcher.openPaths = { open }
    watcher.onMove = { old, new in
        moves.append((old.path, new.path))
        open = open.map { FileRename.samePlace($0, old.path) ? new.path : $0 }   // the tabs follow
        watcher.update()
    }
    watcher.updateNow()
    check("one watch per open file", watcher.watchedPaths == [book.path], "\(watcher.watchedPaths)")

    func moved(_ action: () throws -> Void) -> (String, String)? {
        moves = []
        try! action()
        spin()
        return moves.last
    }
    let b = work.appendingPathComponent("b.pdf")
    var move = moved { try manager.moveItem(at: book, to: b) }
    check("renamed elsewhere: followed at once", move.map { FileRename.samePlace($0.0, book.path) && FileRename.samePlace($0.1, b.path) } == true,
          "\(String(describing: move))")
    check("…and the watch moved with it", watcher.watchedPaths.map(FileRename.plainPath) == [FileRename.plainPath(b.path)], "\(watcher.watchedPaths)")
    let capital = work.appendingPathComponent("B.pdf")
    move = moved { _ = rename(b.path, capital.path) }
    check("a change of case only: followed", move.map { $0.1.hasSuffix("/B.pdf") } == true, "\(String(describing: move))")
    let folder = work.appendingPathComponent("folder")
    try! manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let inFolder = folder.appendingPathComponent("B.pdf")
    move = moved { try manager.moveItem(at: capital, to: inFolder) }
    check("moved to another folder: followed", move.map { FileRename.samePlace($0.1, inFolder.path) } == true, "\(String(describing: move))")
    let folder2 = work.appendingPathComponent("folder 2")
    move = moved { try manager.moveItem(at: folder, to: folder2) }
    check("its folder renamed: nothing is said…", move == nil)
    moves = []
    watcher.recheck()
    let inFolder2 = folder2.appendingPathComponent("B.pdf")
    check("…until Lookup comes to the front and asks", moves.last.map { FileRename.samePlace($0.1, inFolder2.path) } == true,
          "\(moves)")
    spin(0.1)   // (the watches follow the tabs a moment later)
    move = moved {
        try manager.moveItem(at: inFolder2, to: work.appendingPathComponent("c.pdf"))
        try manager.moveItem(at: work.appendingPathComponent("c.pdf"), to: inFolder2)
    }
    check("renamed and back before Lookup looked: nothing to do", move == nil, "\(String(describing: move))")
    // Replaced by another file (a sync tool's save): the watch goes to the new file, and follows it.
    let tmp = folder2.appendingPathComponent(".tmp")
    manager.createFile(atPath: tmp.path, contents: Data("new".utf8))
    move = moved { _ = rename(tmp.path, inFolder2.path) }
    spin(0.2)
    check("replaced by another file: not a move", move == nil)
    let afterReplace = folder2.appendingPathComponent("D.pdf")
    move = moved { try manager.moveItem(at: inFolder2, to: afterReplace) }
    check("…and the new file is watched", move.map { FileRename.samePlace($0.1, afterReplace.path) } == true, "\(String(describing: move))")
    // Into a Trash: the tabs stay as they are (the owner's choice).
    let trash = work.appendingPathComponent(".Trash")
    try! manager.createDirectory(at: trash, withIntermediateDirectories: true)
    move = moved { try manager.moveItem(at: afterReplace, to: trash.appendingPathComponent("D.pdf")) }
    check("moved to the Trash: the tabs stay as they are", move == nil, "\(String(describing: move))")
    move = moved { try manager.moveItem(at: trash.appendingPathComponent("D.pdf"), to: afterReplace) }
    check("…and Put Back changes nothing", move == nil, "\(String(describing: move))")
    open = []
    watcher.updateNow()
    check("no open file: no watch", watcher.watchedPaths.isEmpty)
}

// MARK: Renamed while nothing watched (a closed tab, Lookup closed): the file bookmark

MainActor.assumeIsolated {
    let file = work.appendingPathComponent("saved.pdf")
    try! manager.copyItem(at: pdf, to: file)
    let pages = PDFDocument(url: file)?.pageCount
    let saved = SavedTab(path: file.path, position: nil, bookmark: try? file.bookmarkData(), pageCount: pages)
    check("a saved tab whose file is there stays as it is", saved.located() == saved)
    let elsewhere = work.appendingPathComponent("folder 2/Saved Elsewhere.pdf")
    try! manager.moveItem(at: file, to: elsewhere)
    check("renamed and moved meanwhile: found by its bookmark", FileRename.samePlace(saved.located().path, elsewhere.path),
          saved.located().path)
    var wrongCount = saved
    wrongCount.pageCount = (pages ?? 0) + 1
    check("…unless the bookmark leads to another PDF (its page count)", wrongCount.located().path == file.path)
    let old = SavedTab(path: file.path, position: nil)
    check("an older saved tab (no bookmark) stays as it is", old.located() == old)
    let trash = work.appendingPathComponent(".Trash")
    try! manager.moveItem(at: elsewhere, to: trash.appendingPathComponent("Saved Elsewhere.pdf"))
    check("…and one in the Trash isn't reopened from there", saved.located().path == file.path)
    let session = try? JSONDecoder().decode(SavedTab.self, from: Data(#"{"path":"/x.pdf"}"#.utf8))
    check("older sessions still load", session?.path == "/x.pdf" && session?.bookmark == nil)
}

// MARK: The stores never move an entry back to a path that's gone

MainActor.assumeIsolated {
    let file = work.appendingPathComponent("store.pdf")
    try! manager.copyItem(at: pdf, to: file)
    let document = PDFDocument(url: file)!
    let oldKey = BookmarkKey(document: document, url: file)
    let saved = SavedEntries<BookmarkedFile>(url: work.appendingPathComponent("bookmarks.json"), asideName: "bookmarks",
                                             fileNumbers: .whenDifferent)
    saved.all = [BookmarkedFile(path: file.path, pdfID: oldKey.pdfID, pageCount: oldKey.pageCount, fileID: oldKey.fileID, bookmarks: [])]
    let newFile = work.appendingPathComponent("store renamed.pdf")
    try! manager.moveItem(at: file, to: newFile)
    let newKey = BookmarkKey(document: document, url: newFile)
    check("the renamed PDF's entry is found and moved to its new path", saved.index(for: newKey) == 0 && saved.all[0].path == newFile.path)
    _ = saved.index(for: oldKey)
    check("asked with the old path afterwards (an Undo step, a timer): not moved back", saved.all.count == 1
          && saved.all[0].path == newFile.path, saved.all.map(\.path).joined(separator: ", "))
    let gone = BookmarkKey(document: document, url: work.appendingPathComponent("never there.pdf"))
    saved.all[0].path = work.appendingPathComponent("gone too.pdf").path   // an entry whose file moved while unwatched
    _ = saved.index(for: gone)
    check("an entry is never moved to a path that doesn't exist", saved.all[0].path.hasSuffix("gone too.pdf"), saved.all[0].path)
}

try? manager.removeItem(at: work)
exit(failures == 0 ? 0 : 1)
