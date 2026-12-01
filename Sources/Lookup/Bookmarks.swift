import AppKit
import PDFKit

// Bookmarks: ⌘D marks the spot at the top of the window, named after the contents entry being read there and the
// printed page. A PDF's bookmarks are listed in the contents panel (Contents | Bookmarks | Highlights) and in Go ▸
// Bookmarks, and ⌘; searches them along with the contents and highlights. They're kept in Lookup's own file, never in
// the PDF, read the first time they're needed. A renamed or moved PDF finds its bookmarks by its file's number on the
// disk (copies moved together each keep their own), else by the permanent ID PDFs carry (a PDF moved to another
// disk); see `BookmarkMatching`.

/// A marked spot: where (the page and the point at the window's top-left), its name, and when it was made.
struct Bookmark: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var position: ReadingPosition
    var created: Date

    init(name: String, position: ReadingPosition, created: Date = Date()) {
        id = UUID().uuidString
        self.name = name
        self.position = ReadingPosition(page: position.page, x: position.x, y: position.y, scale: nil)
        self.created = created
    }

    /// Whether `position` is this same spot (⌘D there again adds nothing).
    func isAt(_ position: ReadingPosition) -> Bool { !self.position.isFar(from: position) }

    /// Page order: by page, then top to bottom as the page is shown (`rotation`: the page's, when both are on the
    /// same page).
    nonisolated static func pageOrder(_ a: Bookmark, _ b: Bookmark, rotation: Int = 0) -> Bool {
        a.position.page != b.position.page ? a.position.page < b.position.page
            : a.position.down(rotation: rotation) < b.position.down(rotation: rotation)
    }
}

/// How a saved entry says which PDF it belongs to (bookmarks and highlights alike).
protocol SavedPDFEntry {
    var path: String { get set }
    var pdfID: String? { get }
    var pageCount: Int { get }
    var fileID: String? { get set }
}

/// One PDF's bookmarks as saved: its path, and its permanent ID, page count and file number (to find it after a
/// rename or move). `fileID` is optional, so older files still load.
/// Saved as JSON: a field added later must be optional. A default value doesn't help: decoding still refuses a file
/// that lacks the field, so every older file would stop loading.
struct BookmarkedFile: Codable, Equatable, Sendable, SavedPDFEntry {
    var path: String
    var pdfID: String?
    var pageCount: Int
    var fileID: String? = nil
    var bookmarks: [Bookmark]

    /// `other`'s bookmarks added to `file`'s (the same PDF kept twice), except one at a spot `file` already marks.
    nonisolated static func join(_ file: inout BookmarkedFile, _ other: BookmarkedFile) {
        for bookmark in other.bookmarks where !file.bookmarks.contains(where: { $0.isAt(bookmark.position) }) {
            file.bookmarks.append(bookmark)
        }
    }
}

/// What the store needs to find a PDF's bookmarks: its path, permanent ID, page count and file number. It holds no
/// PDFDocument, so what Undo keeps doesn't keep a closed tab's pages in memory.
struct BookmarkKey: Sendable {
    var path: String
    var pdfID: String?
    var pageCount: Int
    var fileID: String?

    @MainActor
    init(document: PDFDocument, url: URL) {
        path = url.standardizedFileURL.path
        pdfID = document.permanentID
        pageCount = document.pageCount
        fileID = BookmarkKey.fileID(of: path)
    }

    /// The file's number on its disk ("volume UUID:inode"): it stays the same when the file is renamed or moved on
    /// the same disk. Nil if the file can't be read.
    nonisolated static func fileID(of path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let volume = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return nil }
        return "\(volume):\(number)"
    }
}

/// Which saved entry belongs to a PDF. Pure, so the checks need no files.
enum BookmarkMatching {
    /// The entry for the PDF at `path`: the one saved with that path; else (a renamed or moved file) one whose saved
    /// path no longer exists and with the same page count: first the same file (its number on the disk, unless the
    /// PDFs' IDs differ), so copies of a PDF moved together each keep their own; else the same permanent ID (a PDF
    /// moved to another disk, which makes it a new file there).
    nonisolated static func index<Entry: SavedPDFEntry>(in files: [Entry], path: String, pdfID: String?, pageCount: Int,
                                                        fileID: String? = nil, exists: (String) -> Bool) -> Int? {
        if let same = files.firstIndex(where: { $0.path == path }) { return same }
        func moved(_ file: Entry) -> Bool { file.pageCount == pageCount && !exists(file.path) }
        if let fileID, let byFile = files.firstIndex(where: {
            $0.fileID == fileID && ($0.pdfID == nil || pdfID == nil || $0.pdfID == pdfID) && moved($0) }) { return byFile }
        if let pdfID, let byID = files.firstIndex(where: { $0.pdfID == pdfID && moved($0) }) { return byID }
        return nil
    }

    /// Whether two entries are for the same PDF: the same page count and, when both have one, the same permanent ID.
    nonisolated static func samePDF(_ a: some SavedPDFEntry, _ b: some SavedPDFEntry) -> Bool {
        a.pageCount == b.pageCount && (a.pdfID == nil || b.pdfID == nil || a.pdfID == b.pdfID)
    }

    /// `files` with the entry at `index` moved to `path` (file number `fileID`): a PDF kept with Save a Copy. An entry
    /// already at `path` for the same PDF (a copy saved there before) takes in the moved one's items (`merge`); one for
    /// another PDF (a file the copy replaced) gives way to it.
    nonisolated static func moving<Entry: SavedPDFEntry>(_ files: [Entry], at index: Int, to path: String, fileID: String?,
                                                         merge: (inout Entry, Entry) -> Void) -> [Entry] {
        var all = files
        var moved = all.remove(at: index)
        moved.path = path
        moved.fileID = fileID
        if let there = all.firstIndex(where: { $0.path == path }) {
            if samePDF(all[there], moved) {
                merge(&all[there], moved)
                all[there].fileID = fileID
            } else {
                all[there] = moved
            }
        } else {
            all.append(moved)
        }
        return all
    }
}

enum BookmarkNaming {
    /// "3.1 Transport and Magnetization Currents · p. 16", or "p. 16" without a contents entry.
    nonisolated static func name(chapter: String?, pageLabel: String) -> String {
        let page = "p. \(pageLabel)"
        guard let chapter = chapter?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !chapter.isEmpty else { return page }
        return "\(chapter) · \(page)"
    }
}

extension PDFDocument {
    /// The PDF's permanent ID (the first of the trailer's /ID pair) as hex, if it has one.
    var permanentID: String? {
        guard let ids = documentRef?.fileIdentifier, CGPDFArrayGetCount(ids) > 0 else { return nil }
        var string: CGPDFStringRef?
        guard CGPDFArrayGetString(ids, 0, &string), let string, let bytes = CGPDFStringGetBytePtr(string) else { return nil }
        let hex = (0..<CGPDFStringGetLength(string)).map { String(format: "%02x", bytes[$0]) }.joined()
        return hex.isEmpty ? nil : hex
    }
}

/// Every PDF's bookmarks, in Application Support/<bundle id>/bookmarks.json (test apps have their own bundle id, so
/// their own file). Read the first time they're needed; written after every change.
@MainActor
final class BookmarkStore {
    static let shared = BookmarkStore()
    /// Posted after any change (object: nil).
    static let didChange = Notification.Name("LookupBookmarksDidChange")

    private var loaded: [BookmarkedFile]?

    let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.lookup.reader")
            .appendingPathComponent("bookmarks.json")
    }()

    private var files: [BookmarkedFile] {
        get {
            if let loaded { return loaded }
            var read: [BookmarkedFile] = []
            if let data = try? Data(contentsOf: fileURL) {
                if let decoded = try? JSONDecoder().decode([BookmarkedFile].self, from: data) {
                    read = decoded
                } else {
                    // Unreadable (damaged, or from a newer Lookup): kept aside, never written over.
                    let aside = fileURL.deletingLastPathComponent()
                        .appendingPathComponent("bookmarks-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                    try? FileManager.default.moveItem(at: fileURL, to: aside)
                }
            }
            loaded = read
            return read
        }
        set {
            loaded = newValue
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: fileURL, options: .atomic) }
        }
    }

    /// Forgets what was read, so the next use reads the file again (checks).
    func reload() { loaded = nil }

    /// Whether the file has been read since launch (or `reload`): checks that it isn't read when not needed.
    var hasRead: Bool { loaded != nil }

    /// The saved entry for this PDF; a renamed or moved one's saved path (and file number) is brought up to date.
    private func entry(for key: BookmarkKey) -> Int? {
        var all = files
        guard let index = BookmarkMatching.index(in: all, path: key.path, pdfID: key.pdfID, pageCount: key.pageCount,
                                                 fileID: key.fileID, exists: { FileManager.default.fileExists(atPath: $0) })
        else { return nil }
        if all[index].path != key.path || (key.fileID != nil && all[index].fileID != key.fileID) {
            all[index].path = key.path
            all[index].fileID = key.fileID ?? all[index].fileID
            files = all
        }
        return index
    }

    /// The PDF `key` names was kept as `path` (Save a Copy of a PDF in a temporary folder): its bookmarks go along,
    /// joining any already saved for a copy there (one at the same spot isn't added twice).
    func move(_ key: BookmarkKey, to path: String) {
        guard let index = entry(for: key) else { return }
        files = BookmarkMatching.moving(files, at: index, to: path, fileID: BookmarkKey.fileID(of: path), merge: BookmarkedFile.join)
        changed()
    }

    /// This PDF's bookmarks, as saved (`PDFDocument.inPageOrder` sorts them).
    func bookmarks(for key: BookmarkKey) -> [Bookmark] {
        guard let index = entry(for: key) else { return [] }
        return files[index].bookmarks
    }

    /// Adds `bookmark` to this PDF's, unless one is already at that spot. Returns whether it was added.
    @discardableResult
    func add(_ bookmark: Bookmark, for key: BookmarkKey) -> Bool {
        var all = files
        if let index = entry(for: key) {
            all = files   // (the entry may have just been brought up to date)
            guard !all[index].bookmarks.contains(where: { $0.isAt(bookmark.position) }) else { return false }
            all[index].bookmarks.append(bookmark)
        } else {
            all.append(BookmarkedFile(path: key.path, pdfID: key.pdfID, pageCount: key.pageCount, fileID: key.fileID,
                                      bookmarks: [bookmark]))
        }
        files = all
        changed()
        return true
    }

    /// Puts a deleted bookmark back (Undo), name and all; one made at the same spot meanwhile gives way to it.
    /// Returns those that gave way, so Redo can bring them back.
    @discardableResult
    func restore(_ bookmark: Bookmark, for key: BookmarkKey) -> [Bookmark] {
        guard let index = entry(for: key) else {
            add(bookmark, for: key)
            return []
        }
        var all = files
        let displaced = all[index].bookmarks.filter { $0.id != bookmark.id && $0.isAt(bookmark.position) }
        all[index].bookmarks.removeAll { $0.id == bookmark.id || $0.isAt(bookmark.position) }
        all[index].bookmarks.append(bookmark)
        files = all
        changed()
        return displaced
    }

    func rename(_ id: String, to name: String, for key: BookmarkKey) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = entry(for: key) else { return }
        var all = files
        guard let at = all[index].bookmarks.firstIndex(where: { $0.id == id }), all[index].bookmarks[at].name != name else { return }
        all[index].bookmarks[at].name = name
        files = all
        changed()
    }

    /// Deletes a bookmark; returns it (for Undo).
    @discardableResult
    func delete(_ id: String, for key: BookmarkKey) -> Bookmark? {
        guard let index = entry(for: key) else { return nil }
        var all = files
        guard let at = all[index].bookmarks.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = all[index].bookmarks.remove(at: at)
        files = all
        changed()
        return removed
    }

    /// Deletes all of this PDF's bookmarks; returns them (for Undo).
    @discardableResult
    func deleteAll(for key: BookmarkKey) -> [Bookmark] {
        guard let index = entry(for: key) else { return [] }
        var all = files
        let removed = all[index].bookmarks
        guard !removed.isEmpty else { return [] }
        all[index].bookmarks = []
        files = all
        changed()
        return removed
    }

    /// Puts back bookmarks deleted all at once (Undo of Clear All); one made at the same spot meanwhile gives way.
    /// Returns those that gave way, so Redo can bring them back.
    @discardableResult
    func restoreAll(_ list: [Bookmark], for key: BookmarkKey) -> [Bookmark] {
        let ids = Set(list.map(\.id))
        var displaced: [Bookmark] = []
        for bookmark in list {
            displaced += restore(bookmark, for: key).filter { !ids.contains($0.id) && !displaced.contains($0) }
        }
        return displaced
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

/// Bookmarks removed at once (Clear All, or several selected in the panel), for Undo: the bookmarks, their PDF, what
/// Edit ▸ Undo calls it, and the undo list it's on. `displaced`: bookmarks made at their spots meanwhile, which gave
/// way when Undo put them back (Redo brings those back).
final class ClearedBookmarks: NSObject {
    let bookmarks: [Bookmark]
    let key: BookmarkKey
    let name: String
    weak var undoManager: UndoManager?
    var displaced: [Bookmark] = []

    init(_ bookmarks: [Bookmark], key: BookmarkKey, name: String = "Clear All Bookmarks", undoManager: UndoManager?) {
        self.bookmarks = bookmarks
        self.key = key
        self.name = name
        self.undoManager = undoManager
    }
}

/// Undo and Redo of removing several bookmarks at once. One shared target (an undo manager doesn't keep its targets
/// alive); the record rides along as the argument, which it does keep. Redo removes those same bookmarks again.
@MainActor
final class BookmarkClearUndo: NSObject {
    static let shared = BookmarkClearUndo()

    func registerPuttingBack(_ record: ClearedBookmarks) {
        record.undoManager?.registerUndo(withTarget: self, selector: #selector(putBack(_:)), object: record)
        record.undoManager?.setActionName(record.name)
    }

    @objc private func putBack(_ record: ClearedBookmarks) {
        record.displaced = BookmarkStore.shared.restoreAll(record.bookmarks, for: record.key)
        record.undoManager?.registerUndo(withTarget: self, selector: #selector(removeAgain(_:)), object: record)
        record.undoManager?.setActionName(record.name)
    }

    @objc private func removeAgain(_ record: ClearedBookmarks) {
        for bookmark in record.bookmarks { BookmarkStore.shared.delete(bookmark.id, for: record.key) }
        for bookmark in record.displaced { BookmarkStore.shared.add(bookmark, for: record.key) }
        record.displaced = []
        registerPuttingBack(record)
    }
}

extension PDFDocument {
    /// `list` in page order: by page, then top to bottom as each page is shown (turned pages included).
    func inPageOrder(_ list: [Bookmark]) -> [Bookmark] {
        list.sorted { Bookmark.pageOrder($0, $1, rotation: page(at: $0.position.page)?.rotation ?? 0) }
    }

    /// The bookmark being read (`list` in page order) on a row of pages (`PDFView.readingLines`), as with the contents
    /// entries: on a later page, the last one on that page at or above the line, if any; else the last one at or
    /// above the line on the first page.
    func bookmark(in list: [Bookmark], at lines: [ReadingPosition]) -> Bookmark? {
        func rotation(_ index: Int) -> Int { page(at: index)?.rotation ?? 0 }
        guard let first = lines.first else { return nil }
        for line in lines.dropFirst().reversed() {
            if let found = list.last(where: { $0.position.page == line.page && !line.comesBefore($0.position, rotation: rotation(line.page)) }) {
                return found
            }
        }
        return list.last { !first.comesBefore($0.position, rotation: rotation($0.position.page)) }
    }
}

extension ReaderTab {
    var bookmarkKey: BookmarkKey { BookmarkKey(document: source, url: url) }

    /// This tab's bookmarks, in page order.
    var bookmarks: [Bookmark] { document.inPageOrder(BookmarkStore.shared.bookmarks(for: bookmarkKey)) }

    /// A new bookmark's name: the contents entry being read (at `lines`, `PDFView.readingLinesBelowTop`: the top of
    /// the window itself lands a hair above a chapter's start after jumping there) and the printed page of
    /// `position`.
    func bookmarkName(at position: ReadingPosition, lines: [ReadingPosition]) -> String {
        let entry = contents.root == nil ? nil
            : lines.isEmpty ? contents.index.entry(at: position) : contents.index.entry(lines: lines)
        let chapter = entry?.displayLabel
        return BookmarkNaming.name(chapter: chapter, pageLabel: document.pageLabel(at: position.page) ?? "\(position.page + 1)")
    }
}
