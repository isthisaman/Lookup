import Foundation

// Renaming a PDF (File ▸ Rename…, a tab's Rename…), and knowing a file by its path: the rule for a new name, where it
// leads, and whether two paths are the same place or the same file. Foundation only (no AppKit), so the planned Linux
// app can use it too. Pure apart from asking the disk whether a path is taken.

enum FileRename {
    /// Why `name` can't be the new name of the file at `url` (nil: it can). Typed without the file's extension, which
    /// stays (typed with it, it isn't added twice). `exists`: whether a path is taken (checks pass their own).
    nonisolated static func problem(_ name: String, for url: URL,
                                    exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Type a name." }
        if name.contains("/") || name.contains(":") { return "A name can’t contain “/” or “:”." }
        if name.hasPrefix(".") { return "A name starting with “.” would hide the file." }
        let target = Self.url(name, for: url)
        // Counted decomposed (é as e + accent), as some disks store names: their limit is 255 bytes.
        if target.lastPathComponent.decomposedStringWithCanonicalMapping.utf8.count > 255 { return "That name is too long." }
        if target.lastPathComponent == url.lastPathComponent { return nil }   // unchanged
        // Taken by another file. A change of case only ("kinetic" → "Kinetic") is the same file on most Mac disks.
        if exists(target.path), !isSameFile(target, url) { return "Another file here is already called “\(target.lastPathComponent)”." }
        return nil
    }

    /// The file's new place: `name` (trimmed) plus the file's extension, in the same folder.
    nonisolated static func url(_ name: String, for url: URL) -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = url.pathExtension
        let typedExtension = !ext.isEmpty && name.lowercased().hasSuffix("." + ext.lowercased())
        let file = ext.isEmpty || typedExtension ? name : name + "." + ext
        return url.deletingLastPathComponent().appendingPathComponent(file)
    }

    /// The name shown for editing: without the extension.
    nonisolated static func editableName(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    /// The path as the disk knows it: standardized, links followed, and without "/private" (macOS keeps /var, /tmp and
    /// /etc there, and reports a file's real path with it).
    nonisolated static func plainPath(_ path: String) -> String {
        let path = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    /// A real path (as macOS reports one: "/private/var/…") the way it's usually written ("/var/…"), when that's the
    /// same place; else as it is.
    nonisolated static func shownPath(_ path: String) -> String {
        for folder in ["/private/var/", "/private/tmp/"] where path.hasPrefix(folder) { return String(path.dropFirst("/private".count)) }
        return path
    }

    /// The path of the file at `path` as the disk spells it: links followed, its own capitals ("/users/ME/a.PDF" on a
    /// disk that ignores case), in the form `shownPath` gives. The file is asked (`F_GETPATH`), as `FileWatcher` asks
    /// it where it is, so a tab opened at this path never looks renamed to the watcher. Nil if it can't be opened.
    nonisolated static func realPath(_ path: String) -> String? {
        let descriptor = open(path, O_RDONLY | O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
        return shownPath(String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self))
    }

    /// Whether two paths name the same place: the same folder (links followed, "/private" dropped) and exactly the
    /// same name, so a change of case only is another place (the file was renamed). Following links in the name itself
    /// would spell it as the disk does, case and all.
    nonisolated static func samePlace(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let one = URL(fileURLWithPath: a).standardizedFileURL, other = URL(fileURLWithPath: b).standardizedFileURL
        return one.lastPathComponent == other.lastPathComponent
            && plainPath(one.deletingLastPathComponent().path) == plainPath(other.deletingLastPathComponent().path)
    }

    /// Whether two URLs are the same file: the same path, else the same file on the disk (its resource identifier).
    nonisolated static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if plainPath(a.path) == plainPath(b.path) { return true }
        guard let one = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let other = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier else { return false }
        return one.isEqual(other)
    }

    /// Whether `path` is inside a Trash: ~/.Trash on the Mac's own disk, .Trashes on others.
    nonisolated static func isInTrash(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// Renames the file at `url` to `newURL` (same folder), never over another file, even one made a moment ago
    /// (`RENAME_EXCL`); a change of case only works too. Throws what the disk said.
    nonisolated static func rename(_ url: URL, to newURL: URL) throws {
        if renamex_np(url.path, newURL.path, UInt32(RENAME_EXCL)) != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
