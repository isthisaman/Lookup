import Foundation

// What the bookmarks, highlights and read-text stores share: Lookup's own folders, and a JSON file of one entry per
// PDF, read the first time it's needed and written whole after each change, with a PDF's entry found the bookmarks'
// way (`BookmarkMatching`) and brought up to date when the PDF was renamed or moved.

/// Lookup's own folders: <Application Support or Caches>/<bundle id>/`name` (test apps have their own bundle id).
enum LookupFolders {
    static func support(_ name: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.lookup.reader").appendingPathComponent(name)
    }

    static func caches(_ name: String) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.lookup.reader").appendingPathComponent(name)
    }
}

/// A store's entries, one per PDF, saved as JSON at `url`. An unreadable file (damaged, or from a newer Lookup) is
/// moved aside as `<asideName>-unreadable-<time>.json`, never written over.
@MainActor
final class SavedEntries<Entry: SavedPDFEntry & Codable> {
    /// When a PDF's saved file number is brought up to date (besides a rename or move, which always is).
    enum FileNumberUpdate {
        /// Whenever the PDF's number differs from the saved one.
        case whenDifferent
        /// Only when none was saved: callers may know a file by different numbers after it was replaced on disk
        /// (Undo's records keep old keys), and the file mustn't be rewritten for that.
        case whenMissing
    }

    let url: URL
    private let asideName: String
    private let fileNumbers: FileNumberUpdate
    private var loaded: [Entry]?

    init(url: URL, asideName: String, fileNumbers: FileNumberUpdate) {
        self.url = url
        self.asideName = asideName
        self.fileNumbers = fileNumbers
    }

    /// Every entry: read the first time, written whole (folder made if needed) when set.
    var all: [Entry] {
        get {
            if let loaded { return loaded }
            var read: [Entry] = []
            if let data = try? Data(contentsOf: url) {
                if let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
                    read = decoded
                } else {
                    let aside = url.deletingLastPathComponent()
                        .appendingPathComponent("\(asideName)-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                    try? FileManager.default.moveItem(at: url, to: aside)
                }
            }
            loaded = read
            return read
        }
        set {
            loaded = newValue
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Forgets what was read, so the next use reads the file again (checks).
    func reload() { loaded = nil }

    /// Whether the file has been read since launch (or `reload`): checks that it isn't read when not needed.
    var hasRead: Bool { loaded != nil }

    /// The index of the entry for `key`'s PDF; a renamed or moved one's saved path (and file number) is brought up
    /// to date and saved first, so read `all` after this. Only to a path that exists: something still holding a PDF's
    /// old path after it was renamed (an Undo step, a timer) must not move its entry back there.
    func index(for key: BookmarkKey) -> Int? {
        var entries = all
        guard let index = BookmarkMatching.index(in: entries, path: key.path, pdfID: key.pdfID, pageCount: key.pageCount,
                                                 fileID: key.fileID, exists: { FileManager.default.fileExists(atPath: $0) })
        else { return nil }
        let newNumber: Bool
        switch fileNumbers {
        case .whenDifferent: newNumber = key.fileID != nil && entries[index].fileID != key.fileID
        case .whenMissing: newNumber = key.fileID != nil && entries[index].fileID == nil
        }
        let moved = entries[index].path != key.path && FileManager.default.fileExists(atPath: key.path)
        if moved || (newNumber && entries[index].path == key.path) {
            entries[index].path = key.path
            entries[index].fileID = key.fileID ?? entries[index].fileID
            all = entries
        }
        return index
    }
}
