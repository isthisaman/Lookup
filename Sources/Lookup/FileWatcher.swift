import Foundation

// Following a PDF renamed or moved elsewhere (Finder, Terminal, a sync tool) while it's open: one watch per open file,
// kept in step with the open tabs. macOS tells a watch on the file itself (kqueue) the moment it's renamed or moved,
// and the watch can always say where the file is now (`F_GETPATH`). A folder holding it renamed or moved tells
// nothing, so every watch is asked again when Lookup comes to the front (`recheck`). Measured in Plans/rename.md.
// Foundation and Dispatch only, no AppKit; a Linux version would watch with inotify behind the same calls.

@MainActor
final class FileWatcher {
    static let shared = FileWatcher()

    /// The paths of the files open in tabs, as the tabs know them (the app sets it).
    var openPaths: () -> [String] = { [] }
    /// A watched file is now somewhere else: (where the tabs have it, where it is). Not called for a move into a
    /// Trash: its tabs stay as they are, so Put Back leaves everything as it was (the owner's choice).
    var onMove: (URL, URL) -> Void = { _, _ in }

    /// One watched file: a handle that only listens (`O_EVTONLY`: it never keeps a disk from being ejected), and the
    /// path its tabs know it by.
    @MainActor private final class Watch {
        var path: String
        let descriptor: Int32
        let source: DispatchSourceFileSystemObject

        init?(path: String, onEvent: @escaping @MainActor (Watch, DispatchSource.FileSystemEvent) -> Void) {
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { return nil }
            self.path = path
            self.descriptor = descriptor
            source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.rename, .delete, .revoke],
                                                               queue: .main)
            source.setCancelHandler { close(descriptor) }
            source.setEventHandler { [weak self, source] in
                MainActor.assumeIsolated {
                    if let self { onEvent(self, source.data) }
                }
            }
            source.resume()
        }

        /// Where the file is now (nil: it can't be told, e.g. its disk was ejected).
        var currentPath: String? {
            var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
            return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }

        /// Whether the file this handle is on is gone: deleted, or replaced by another file at its path (no name left).
        /// A change of case only also reports "deleted", but the file is still there.
        var isGone: Bool {
            var info = stat()
            return fstat(descriptor, &info) != 0 || info.st_nlink == 0
        }

        func stop() { source.cancel() }
    }

    private var watches: [String: Watch] = [:]
    private var updatePending = false

    /// How many files are watched (checks).
    var watchedPaths: [String] { watches.keys.sorted() }

    /// The open tabs changed: the watches are made to match them, after this turn (a zero-delay timer, so never
    /// before a new window has drawn) and once however many changes come together.
    func update() {
        guard !updatePending else { return }
        updatePending = true
        let timer = Timer(timeInterval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { FileWatcher.shared.updateNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// The same, at once (checks).
    func updateNow() {
        updatePending = false
        let open = Set(openPaths())
        for (path, watch) in watches where !open.contains(path) {
            watch.stop()
            watches[path] = nil
        }
        for path in open where watches[path] == nil {
            watches[path] = Watch(path: path) { [weak self] watch, events in self?.handle(events, of: watch) }
        }
    }

    /// The tabs of the file at `old` now have it at `new` (Lookup renamed it, or followed it): its watch, still on the
    /// same file, goes by the new path at once. Waiting for `update` would leave a moment in which a second rename
    /// (Finder right after Lookup) reaches a watch that no tab's path matches, and the file would be lost track of.
    func moved(from old: String, to new: String) {
        guard let (key, watch) = watches.first(where: { FileRename.samePlace($0.key, old) }), watches[new] == nil else { return }
        watches[key] = nil
        watch.path = new
        watches[new] = watch
    }

    /// Every watched file: is it where its tabs have it? (A renamed or moved folder sends nothing.) Lookup coming to
    /// the front asks.
    func recheck() {
        for watch in Array(watches.values) { follow(watch) }
    }

    private func handle(_ events: DispatchSource.FileSystemEvent, of watch: Watch) {
        follow(watch)
        // Replaced (a sync tool's save, Preview saving over it), deleted or its disk ejected: this handle is on a file
        // that's gone. Watch whatever is at the path from now on.
        if events.contains(.revoke) || (events.contains(.delete) && watch.isGone), watches[watch.path] === watch {
            watch.stop()
            watches[watch.path] = nil
            update()
        }
    }

    /// The tabs follow the file if it's somewhere else now (and not in a Trash).
    private func follow(_ watch: Watch) {
        guard let now = watch.currentPath, !FileRename.samePlace(now, watch.path), !FileRename.isInTrash(now) else { return }
        onMove(URL(fileURLWithPath: watch.path), URL(fileURLWithPath: FileRename.shownPath(now)))
    }
}
