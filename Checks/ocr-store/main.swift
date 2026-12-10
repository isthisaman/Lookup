import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for where scanned books' text lives: entries found after a rename, whether a copy still belongs to
// its file (same bytes / same pages / different), forgetting, removing unused files, an unreadable index set aside,
// and which PDFs count as mostly scanned. Uses its own folder (never a real store).
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let scannedSource = URL(fileURLWithPath: CommandLine.arguments[2])
let plainSource = URL(fileURLWithPath: CommandLine.arguments[3])
try? FileManager.default.removeItem(at: out)
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

// Pure parts.
let geometry = [OCRWriter.PageGeometry(mediaBox: CGRect(x: 0, y: 0, width: 612, height: 792), cropBox: CGRect(x: 0, y: 0, width: 612, height: 792), rotation: 0)]
var turned = geometry; turned[0].rotation = 90
check("the pages' fingerprint is stable, and a turned page changes it",
      OCRStaleness.pagesFingerprint(geometry) == OCRStaleness.pagesFingerprint(geometry)
      && OCRStaleness.pagesFingerprint(geometry) != OCRStaleness.pagesFingerprint(turned))
let sample = OCREntry(id: "x", path: "/a.pdf", pdfID: nil, pageCount: 1, fileID: nil, size: 100, modified: 1000, sha256: "abc",
                      pages: OCRStaleness.pagesFingerprint(geometry), complete: true, format: 1, layout: 1, engine: "e")
check("same size and date: current", OCRStaleness.quick(sample, size: 100, modified: 1000) == .current)
check("another size or date: compare the contents", OCRStaleness.quick(sample, size: 101, modified: 1000) == .checkContents
      && OCRStaleness.quick(sample, size: 100, modified: 1001) == .checkContents)
check("same bytes", OCRStaleness.compare(sample, sha256: "abc", pages: "whatever") == .same)
check("other bytes, same pages", OCRStaleness.compare(sample, sha256: "def", pages: sample.pages) == .samePages)
check("other pages", OCRStaleness.compare(sample, sha256: "def", pages: "other") == .different)

/// Where a callback's answer lands.
final class Answer: @unchecked Sendable { var value: Bool? }

MainActor.assumeIsolated {
    // Mostly scanned or not.
    let scanned = PDFDocument(url: scannedSource)!, plain = PDFDocument(url: plainSource)!
    check("the scanned test book is mostly scanned", ScannedPDF.isMostlyScanned(scanned))
    check("a typeset PDF isn't", !ScannedPDF.isMostlyScanned(plain))

    // A book of our own to read, rename and change.
    let books = out.appendingPathComponent("books")
    try! FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
    let book = books.appendingPathComponent("book.pdf")
    try! FileManager.default.copyItem(at: scannedSource, to: book)
    let store = OCRStore(folder: out.appendingPathComponent("store"))
    check("nothing read until asked", !store.hasRead)
    var document = PDFDocument(url: book)!
    var key = BookmarkKey(document: document, url: book)
    check("no entry for a book never read", store.entry(for: key) == nil && store.usableCopy(for: key, url: book) == nil)
    let entry = store.entryForReading(key, url: book, document: document)
    check("reading starts a new, incomplete entry", !entry.complete && entry.pageCount == 10 && entry.path == book.path && !entry.id.isEmpty)
    check("asked again before it's done: the same entry (carry on)", store.entryForReading(key, url: book, document: document).id == entry.id)
    check("an incomplete entry has no copy to show", store.usableCopy(for: key, url: book) == nil)

    let files = store.files(for: entry)
    try! Data("copy".utf8).write(to: files.copy)
    store.markComplete(entry, url: book)
    let until = Date().addingTimeInterval(5)
    while store.entry(for: key)?.sha256 == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    check("done: complete, with the file's SHA-256", store.entry(for: key)?.complete == true && store.entry(for: key)?.sha256?.count == 64)
    check("its copy is shown as current", store.usableCopy(for: key, url: book)?.verdict == .current)

    @MainActor func verify() -> Bool? {
        guard let usable = store.usableCopy(for: key, url: book) else { return nil }
        let answer = Answer()
        store.verify(usable.entry, url: book, document: document) { answer.value = $0 }
        let until = Date().addingTimeInterval(5)
        while answer.value == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        return answer.value
    }

    // Touched (a new date), same bytes.
    try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: book.path)
    check("a new date: its contents must be compared", store.usableCopy(for: key, url: book)?.verdict == .checkContents)
    check("…same bytes: usable, dates brought up to date", verify() == true && store.usableCopy(for: key, url: book)?.verdict == .current
          && store.entry(for: key)?.fileChanged == false)

    // Saved again with the same pages (a comment appended: other bytes, same pages).
    let handle = try! FileHandle(forWritingTo: book)
    try! handle.seekToEnd(); try! handle.write(contentsOf: Data("\n% saved again\n".utf8)); try! handle.close()
    document = PDFDocument(url: book)!
    check("other bytes, same pages: usable, marked changed", verify() == true && store.entry(for: key)?.fileChanged == true)

    // Renamed: found by its file number; the entry's path follows.
    let renamed = books.appendingPathComponent("renamed.pdf")
    try! FileManager.default.moveItem(at: book, to: renamed)
    document = PDFDocument(url: renamed)!
    key = BookmarkKey(document: document, url: renamed)
    check("a renamed book keeps its text", store.entry(for: key)?.id == entry.id && store.entry(for: key)?.path == renamed.path)

    // Replaced by a different PDF at the same path: its pages differ, so the copy isn't used.
    try! FileManager.default.removeItem(at: renamed)
    try! FileManager.default.copyItem(at: plainSource, to: renamed)
    document = PDFDocument(url: renamed)!
    key = BookmarkKey(document: document, url: renamed)
    let answer = Answer()
    if let found = store.entry(for: key) {
        store.verify(found, url: renamed, document: document) { answer.value = $0 }
        let until = Date().addingTimeInterval(5)
        while answer.value == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    check("a different PDF in its place: not used", answer.value == false)

    // Unused files, forgetting.
    let orphan = store.folder.appendingPathComponent("orphan.pdf")
    try! Data("x".utf8).write(to: orphan)
    let inUse = store.folder.appendingPathComponent("open-now.pdf")
    try! Data("x".utf8).write(to: inUse)
    store.removeUnusedFiles(inUse: ["open-now"])
    check("files no entry knows are removed, unless open now",
          !FileManager.default.fileExists(atPath: orphan.path) && FileManager.default.fileExists(atPath: inUse.path)
          && FileManager.default.fileExists(atPath: files.copy.path))
    store.forget(store.entry(for: key)!)
    check("forgetting removes the entry and its files", store.entry(for: key) == nil && !FileManager.default.fileExists(atPath: files.copy.path))

    // A reading stopped before the file changed isn't carried on: another file's pages would be mixed in.
    let other = books.appendingPathComponent("other.pdf")
    try! FileManager.default.copyItem(at: scannedSource, to: other)
    let otherDocument = PDFDocument(url: other)!
    let stopped = store.entryForReading(BookmarkKey(document: otherDocument, url: other), url: other, document: otherDocument)
    let journal = store.files(for: stopped).journal
    try! Data("{}\n".utf8).write(to: journal)
    try! FileManager.default.removeItem(at: other)
    try! FileManager.default.copyItem(at: plainSource, to: other)
    let changed = PDFDocument(url: other)!
    let fresh = store.entryForReading(BookmarkKey(document: changed, url: other), url: other, document: changed)
    check("reading a changed file again starts afresh, its old journal gone", fresh.id != stopped.id && fresh.pageCount == changed.pageCount
          && !FileManager.default.fileExists(atPath: journal.path))
    store.forget(fresh)

    // An unreadable index is set aside, never written over.
    try! Data("not json".utf8).write(to: store.indexURL)
    store.reload()
    check("an unreadable index reads as empty", store.entry(for: key) == nil)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: store.folder.path)) ?? []
    check("…and is kept aside", names.contains { $0.hasPrefix("index-unreadable-") }, names.joined(separator: ", "))
    let keptCopy = store.folder.appendingPathComponent("kept.pdf")
    try! Data("x".utf8).write(to: keptCopy)
    store.removeUnusedFiles(inUse: [])
    check("…and while it's aside, no book's copy is removed as unused", FileManager.default.fileExists(atPath: keptCopy.path))
}

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
