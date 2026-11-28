import AppKit
import PDFKit

// Bookmarks: ⌘D marks the spot at the top of the window, named after the contents entry being read there and the
// printed page. A PDF's bookmarks are listed in the contents panel (Contents | Bookmarks) and in Go ▸ Bookmarks, and
// ⌘; searches them along with the contents. They're kept in Lookup's own file, never in the PDF, read the first time
// they're needed. A renamed or moved PDF finds its bookmarks by the permanent ID PDFs carry; copies keep their own.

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

    /// Page order: by page, then top to bottom.
    nonisolated static func pageOrder(_ a: Bookmark, _ b: Bookmark) -> Bool {
        a.position.page != b.position.page ? a.position.page < b.position.page : a.position.y > b.position.y
    }
}

/// One PDF's bookmarks as saved: its path, and its permanent ID and page count (to find it after a rename or move).
struct BookmarkedFile: Codable, Equatable, Sendable {
    var path: String
    var pdfID: String?
    var pageCount: Int
    var bookmarks: [Bookmark]
}

/// Which saved entry belongs to a PDF. Pure, so the checks need no files.
enum BookmarkMatching {
    /// The entry for the PDF at `path`: the one saved with that path; else (a renamed or moved file) one with the same
    /// permanent ID and page count whose saved path no longer exists. Copies of a PDF share its ID but each still has
    /// its own path, so each keeps its own bookmarks; a PDF without an ID is matched by path only.
    nonisolated static func index(in files: [BookmarkedFile], path: String, pdfID: String?, pageCount: Int,
                                  exists: (String) -> Bool) -> Int? {
        if let same = files.firstIndex(where: { $0.path == path }) { return same }
        guard let pdfID else { return nil }
        return files.firstIndex { $0.pdfID == pdfID && $0.pageCount == pageCount && !exists($0.path) }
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
            let read = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([BookmarkedFile].self, from: $0) } ?? []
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

    /// The saved entry for this PDF; a renamed or moved one's saved path is brought up to date.
    private func entry(for document: PDFDocument, at url: URL) -> Int? {
        let path = url.standardizedFileURL.path
        var all = files
        guard let index = BookmarkMatching.index(in: all, path: path, pdfID: document.permanentID, pageCount: document.pageCount,
                                                 exists: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
        if all[index].path != path {
            all[index].path = path
            files = all
        }
        return index
    }

    /// This PDF's bookmarks, in page order.
    func bookmarks(for document: PDFDocument, at url: URL) -> [Bookmark] {
        guard let index = entry(for: document, at: url) else { return [] }
        return files[index].bookmarks.sorted(by: Bookmark.pageOrder)
    }

    /// Adds `bookmark` to this PDF's, unless one is already at that spot. Returns whether it was added.
    @discardableResult
    func add(_ bookmark: Bookmark, for document: PDFDocument, at url: URL) -> Bool {
        var all = files
        if let index = entry(for: document, at: url) {
            guard !all[index].bookmarks.contains(where: { $0.isAt(bookmark.position) }) else { return false }
            all[index].bookmarks.append(bookmark)
        } else {
            all.append(BookmarkedFile(path: url.standardizedFileURL.path, pdfID: document.permanentID,
                                      pageCount: document.pageCount, bookmarks: [bookmark]))
        }
        files = all
        changed()
        return true
    }

    func rename(_ id: String, to name: String, for document: PDFDocument, at url: URL) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = entry(for: document, at: url) else { return }
        var all = files
        guard let at = all[index].bookmarks.firstIndex(where: { $0.id == id }), all[index].bookmarks[at].name != name else { return }
        all[index].bookmarks[at].name = name
        files = all
        changed()
    }

    /// Deletes a bookmark; returns it (for Undo).
    @discardableResult
    func delete(_ id: String, for document: PDFDocument, at url: URL) -> Bookmark? {
        guard let index = entry(for: document, at: url) else { return nil }
        var all = files
        guard let at = all[index].bookmarks.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = all[index].bookmarks.remove(at: at)
        files = all
        changed()
        return removed
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

extension ReaderTab {
    /// This tab's bookmarks, in page order.
    var bookmarks: [Bookmark] { BookmarkStore.shared.bookmarks(for: document, at: url) }

    /// The contents entry being read at `position` and the printed page there: a new bookmark's name.
    func bookmarkName(at position: ReadingPosition) -> String {
        let page = document.page(at: position.page)
        let chapter = contents.root == nil ? nil : contents.index.entry(page: position.page, y: CGFloat(position.y))?.displayLabel
        return BookmarkNaming.name(chapter: chapter, pageLabel: page?.label ?? "\(position.page + 1)")
    }
}
