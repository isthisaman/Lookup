import Foundation
import AppKit
import CryptoKit
import PDFKit

// Where scanned books' text copies live, how a book finds its copy again, whether the copy still belongs to the
// file, and the helper process that reads a book. Plans/ocr.md has the design.

/// One book's text, as the store's index records it. Found like bookmarks (`BookmarkMatching`): by path, then by the
/// file's number on its disk, then by the PDF's permanent ID, with the same page count.
struct OCREntry: Codable, Equatable, Sendable, SavedPDFEntry {
    var id: String
    var path: String
    var pdfID: String?
    var pageCount: Int
    var fileID: String?
    /// The file as it was when its text was read: size and modification time (seconds since 1970), and a SHA-256
    /// taken once the copy was done (nil until then).
    var size: Int64
    var modified: Double
    var sha256: String?
    /// Every page's boxes and rotation, as one fingerprint: a file saved again with the same pages keeps its text.
    var pages: String
    var complete: Bool
    /// The file changed after its text was read, but its pages are the same (e.g. saved again by Preview).
    var fileChanged: Bool = false
    var format: Int
    var layout: Int
    var engine: String

    /// Two texts for the same book kept in one place: `other` replaces `entry`, unless only `entry` is finished.
    nonisolated static func join(_ entry: inout OCREntry, _ other: OCREntry) {
        if other.complete || !entry.complete { entry = other }
    }
}

/// Whether a copy still belongs to its file. Pure, so the checks need no files.
enum OCRStaleness {
    enum Verdict: Equatable { case current, checkContents }

    /// Size and modification time as recorded: current. Otherwise the file's contents must be compared.
    nonisolated static func quick(_ entry: OCREntry, size: Int64, modified: Double) -> Verdict {
        entry.size == size && abs(entry.modified - modified) < 0.001 ? .current : .checkContents
    }

    enum Outcome: Equatable {
        case same            // the same bytes: use it (the dates are brought up to date)
        case samePages       // different bytes, same pages: use it, marked "the file changed"
        case different       // the pages differ: don't use it
    }

    /// Whether a reading that stopped can be carried on for the file as it is now: the same size and the same pages
    /// (count, boxes, rotation). Its date doesn't matter (a copied or touched file).
    nonisolated static func sameFileForReading(_ entry: OCREntry, size: Int64?, pages: String, pageCount: Int) -> Bool {
        guard entry.pageCount == pageCount, entry.pages == pages else { return false }
        return entry.size == 0 || entry.size == size
    }

    nonisolated static func compare(_ entry: OCREntry, sha256: String, pages: String) -> Outcome {
        if let recorded = entry.sha256, recorded == sha256 { return .same }
        return entry.pages == pages ? .samePages : .different
    }

    /// A fingerprint of every page's boxes and rotation (rounded to 1/100 pt), in page order.
    nonisolated static func pagesFingerprint(_ geometry: [OCRWriter.PageGeometry]) -> String {
        var text = ""
        for page in geometry {
            for rect in [page.mediaBox, page.cropBox] {
                for value in [rect.minX, rect.minY, rect.width, rect.height] { text += String(format: "%.2f,", Double(value)) }
            }
            text += "\(page.rotation);"
        }
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func geometry(of document: PDFDocument) -> [OCRWriter.PageGeometry] {
        (0..<document.pageCount).map { index in
            let page = document.page(at: index)
            return OCRWriter.PageGeometry(mediaBox: page?.bounds(for: .mediaBox) ?? .zero,
                                          cropBox: page?.bounds(for: .cropBox) ?? .zero, rotation: page?.rotation ?? 0)
        }
    }

    nonisolated static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The file's size and modification time.
    nonisolated static func stamp(of url: URL) -> (size: Int64, modified: Double)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let date = attributes[.modificationDate] as? Date else { return nil }
        return (size, date.timeIntervalSince1970)
    }
}

/// Every book's text: Application Support/<bundle id>/ocr.noindex/ (Spotlight skips it; not Caches, which macOS may
/// empty, orphaning highlights made on the text), with `index.json` and per book `<id>.pdf`, `<id>.words` and, while
/// it's being read, `<id>.journal`. Test apps have their own bundle id, so their own folder. The index is read the
/// first time it's needed, never at launch.
@MainActor
final class OCRStore {
    static let shared = OCRStore()
    /// Posted after any change (object: nil).
    static let didChange = Notification.Name("LookupOCRStoreDidChange")

    let folder: URL

    /// `folder`: checks give their own, so they never touch a real store.
    init(folder: URL? = nil) {
        self.folder = folder ?? {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.lookup.reader")
                .appendingPathComponent("ocr.noindex")
        }()
    }
    var indexURL: URL { folder.appendingPathComponent("index.json") }

    private var loaded: [OCREntry]?

    private var entries: [OCREntry] {
        get {
            if let loaded { return loaded }
            var read: [OCREntry] = []
            if let data = try? Data(contentsOf: indexURL) {
                if let decoded = try? JSONDecoder().decode([OCREntry].self, from: data) {
                    read = decoded
                } else {
                    // Unreadable (damaged, or from a newer Lookup): kept aside, never written over.
                    let aside = folder.appendingPathComponent("index-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                    try? FileManager.default.moveItem(at: indexURL, to: aside)
                }
            }
            loaded = read
            return read
        }
        set {
            loaded = newValue
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: indexURL, options: .atomic) }
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    /// Forgets what was read, so the next use reads the index again (checks).
    func reload() { loaded = nil }
    var hasRead: Bool { loaded != nil }

    func files(for entry: OCREntry) -> OCRFiles { OCRFiles(folder: folder, id: entry.id) }

    /// The entry for this book; a renamed or moved one's path (and file number) is brought up to date.
    func entry(for key: BookmarkKey) -> OCREntry? {
        var all = entries
        guard let index = BookmarkMatching.index(in: all, path: key.path, pdfID: key.pdfID, pageCount: key.pageCount,
                                                 fileID: key.fileID, exists: { FileManager.default.fileExists(atPath: $0) })
        else { return nil }
        if all[index].path != key.path || (key.fileID != nil && all[index].fileID != key.fileID) {
            all[index].path = key.path
            all[index].fileID = key.fileID ?? all[index].fileID
            entries = all
        }
        return all[index]
    }

    /// The entry for a book about to be read: its own if reading had started (to carry on), else a new one.
    /// A reading stopped before the file changed is not carried on: its pages may not be this file's (another
    /// version, pages added or taken out), so it's forgotten and the book read afresh.
    func entryForReading(_ key: BookmarkKey, url: URL, document: PDFDocument) -> OCREntry {
        let stamp = OCRStaleness.stamp(of: url)
        let pages = OCRStaleness.pagesFingerprint(OCRStaleness.geometry(of: document))
        if let existing = entry(for: key), !existing.complete {
            if OCRStaleness.sameFileForReading(existing, size: stamp?.size, pages: pages, pageCount: document.pageCount) {
                return existing
            }
            forget(existing)
        }
        let entry = OCREntry(id: UUID().uuidString, path: key.path, pdfID: key.pdfID, pageCount: key.pageCount,
                             fileID: key.fileID, size: stamp?.size ?? 0, modified: stamp?.modified ?? 0, sha256: nil,
                             pages: pages, complete: false,
                             format: OCREngine.formatVersion, layout: OCREngine.layoutVersion, engine: OCREngine.engineDescription)
        update(entry)
        return entry
    }

    /// Adds or replaces (by id) an entry. Another entry for the same file (an older copy) is dropped from the
    /// index; its files stay until `removeUnusedFiles` finds no tab using them.
    func update(_ entry: OCREntry) {
        var all = entries.filter { $0.id == entry.id || $0.path != entry.path }
        if let index = all.firstIndex(where: { $0.id == entry.id }) { all[index] = entry } else { all.append(entry) }
        entries = all
    }

    /// The book `key` names was kept as `path` (Save a Copy of a PDF in a temporary folder): its text goes along. A
    /// finished text already saved for a copy there is kept over an unfinished one.
    func move(_ key: BookmarkKey, to path: String) {
        guard let moving = entry(for: key) else { return }
        var all = entries
        guard let index = all.firstIndex(where: { $0.id == moving.id }) else { return }
        all = BookmarkMatching.moving(all, at: index, to: path, fileID: BookmarkKey.fileID(of: path), merge: OCREntry.join)
        entries = all
    }

    /// Deletes a book's text: its entry and its files.
    func forget(_ entry: OCREntry) {
        entries = entries.filter { $0.id != entry.id }
        for url in files(for: entry).all { try? FileManager.default.removeItem(at: url) }
    }

    /// Removes copies no entry refers to any more and that no open document uses (`inUse`: ids of copies open now).
    /// Nothing is removed while an index that couldn't be read is kept aside: its books' copies are still its own.
    func removeUnusedFiles(inUse: Set<String>) {
        let known = Set(entries.map(\.id)).union(inUse)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              !names.contains(where: { $0.hasPrefix("index-unreadable-") }) else { return }
        for name in names where name.hasSuffix(".pdf") || name.hasSuffix(".words") || name.hasSuffix(".journal") {
            let id = (name as NSString).deletingPathExtension
            if !known.contains(id) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }
    }

    /// The copy to show for this book, if its text is complete and still belongs to the file. Quick (size and date)
    /// here; when those changed, `verify` compares the contents off the main thread and calls back.
    func usableCopy(for key: BookmarkKey, url: URL) -> (entry: OCREntry, verdict: OCRStaleness.Verdict)? {
        guard let entry = entry(for: key), entry.complete, FileManager.default.fileExists(atPath: files(for: entry).copy.path),
              let stamp = OCRStaleness.stamp(of: url) else { return nil }
        return (entry, OCRStaleness.quick(entry, size: stamp.size, modified: stamp.modified))
    }

    /// Compares the file with what its text was read from (SHA-256, then the pages), off the main thread; updates
    /// the entry and calls back on the main thread with whether the copy can be used.
    func verify(_ entry: OCREntry, url: URL, document: PDFDocument, then done: @escaping @Sendable @MainActor (Bool) -> Void) {
        let pages = OCRStaleness.pagesFingerprint(OCRStaleness.geometry(of: document))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sha = OCRStaleness.sha256(of: url)
            let stamp = OCRStaleness.stamp(of: url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let sha, let stamp else { done(false); return }
                    var updated = entry
                    switch OCRStaleness.compare(entry, sha256: sha, pages: pages) {
                    case .same: break
                    case .samePages: updated.fileChanged = true
                    case .different: done(false); return
                    }
                    updated.size = stamp.size
                    updated.modified = stamp.modified
                    if updated != entry { self.update(updated) }
                    done(true)
                }
            }
        }
    }

    /// A book's reading finished: the entry is complete, with the file's SHA-256 (taken off the main thread).
    func markComplete(_ entry: OCREntry, url: URL) {
        var done = entries.first { $0.id == entry.id } ?? entry   // as saved now: its file may have been kept elsewhere
        done.complete = true
        update(done)
        let id = done.id
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sha = OCRStaleness.sha256(of: url)
            let stamp = OCRStaleness.stamp(of: url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, var current = self.entries.first(where: { $0.id == id }) else { return }
                    current.sha256 = sha
                    if let stamp { current.size = stamp.size; current.modified = stamp.modified }
                    self.update(current)
                }
            }
        }
    }
}

/// Whether a PDF is mostly scanned (most sampled pages have almost no text), so Read Text is offered. ~12 pages
/// spread through the book; a few milliseconds.
enum ScannedPDF {
    nonisolated static func isMostlyScanned(_ document: PDFDocument, samples: Int = 12) -> Bool {
        let count = document.pageCount
        guard count > 0 else { return false }
        let picks = count <= samples ? Array(0..<count) : (0..<samples).map { $0 * (count - 1) / (samples - 1) }
        let empty = picks.filter { OCRLayout.letterCount(document.page(at: $0)?.string ?? "") < OCRLayout.minimumLetters }.count
        return empty * 5 >= picks.count * 3   // 60% or more
    }
}

// MARK: - Reading a book (the helper process)

/// Starts and watches the helper that reads a book (Lookup's own executable with `--ocr-helper`), one book at a
/// time; a second request waits its turn. Progress and the end are posted as notifications (object: the original's
/// standardized path).
@MainActor
final class OCRReader {
    static let shared = OCRReader()
    static let progressChanged = Notification.Name("LookupOCRProgress")
    /// userInfo "ok": Bool, "message": String? (nil when stopped by the user).
    static let finished = Notification.Name("LookupOCRFinished")

    struct Job {
        var url: URL
        let key: BookmarkKey
        let entry: OCREntry
        var done = 0
        var total = 0
    }

    private(set) var current: Job?
    private var waiting: [Job] = []
    private var process: Process?
    private var stoppedByUser = false
    private var sawFinished = false
    private var lastError: String?
    private var buffer = Data()

    /// The executable to start; checks may point it elsewhere.
    var executable: URL? = Bundle.main.executableURL

    func isReading(_ url: URL) -> Bool { current?.url.path == url.standardizedFileURL.path }
    func isWaiting(_ url: URL) -> Bool { waiting.contains { $0.url.path == url.standardizedFileURL.path } }
    func progress(for url: URL) -> (done: Int, total: Int)? {
        guard let current, current.url.path == url.standardizedFileURL.path else { return nil }
        return (current.done, current.total)
    }

    /// Reads `url`'s text (or carries on where it stopped). Nothing happens if it's already being read or waiting.
    func read(_ url: URL, document: PDFDocument) {
        let url = url.standardizedFileURL
        guard !isReading(url), !isWaiting(url) else { return }
        let key = BookmarkKey(document: document, url: url)
        let entry = OCRStore.shared.entryForReading(key, url: url, document: document)
        let job = Job(url: url, key: key, entry: entry, total: document.pageCount)
        if current == nil { start(job) } else { waiting.append(job) }
    }

    /// Stops reading `url` (what was read is kept; reading it again carries on), or takes it off the waiting list.
    func stop(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let index = waiting.firstIndex(where: { $0.url.path == path }) {
            let job = waiting.remove(at: index)
            post(Self.finished, job, ["ok": false])
            return
        }
        guard current?.url.path == path, let process else { return }
        stoppedByUser = true
        process.terminate()
    }

    /// The file at `old` was kept as `new` (Save a Copy of a PDF in a temporary folder): reading it carries on (the
    /// helper still reads `old`, which stays until macOS empties its folder), and its progress and end are posted
    /// for `new`.
    func fileMoved(from old: URL, to new: URL) {
        let oldPath = old.standardizedFileURL.path, new = new.standardizedFileURL
        if var job = current, job.url.path == oldPath {
            job.url = new
            current = job
            post(Self.progressChanged, job, [:])
        }
        for index in waiting.indices where waiting[index].url.path == oldPath { waiting[index].url = new }
    }

    /// Ends any reading now (Lookup is quitting): nothing keeps running after Lookup.
    func stopAll() {
        waiting.removeAll()
        if let process, process.isRunning { stoppedByUser = true; process.terminate() }
    }

    private func start(_ job: Job) {
        guard let executable else { return }
        current = job
        stoppedByUser = false
        sawFinished = false
        lastError = nil
        buffer = Data()
        let helperJob = OCRHelper.Job(source: job.url.path, folder: OCRStore.shared.folder.path, id: job.entry.id,
                                      languages: [NSSpellChecker.shared.language()])
        guard let json = try? JSONEncoder().encode(helperJob), let argument = String(data: json, encoding: .utf8) else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = [OCRHelper.flag, argument]
        process.qualityOfService = .utility
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // Output and the exit arrive on two queues of their own: the exit waits for the end of the output, so the
        // helper's last lines ("finished") reach the main thread before its exit does.
        let outputEnded = DispatchSemaphore(value: 0)
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                outputEnded.signal()
                return
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { OCRReader.shared.received(data) } }
        }
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            _ = outputEnded.wait(timeout: .now() + 2)
            DispatchQueue.main.async { MainActor.assumeIsolated { OCRReader.shared.ended(status: status) } }
        }
        self.process = process
        do { try process.run() } catch {
            self.process = nil
            lastError = error.localizedDescription
            ended(status: -1)
            return
        }
        post(Self.progressChanged, job, [:])
    }

    private func received(_ data: Data) {
        guard !data.isEmpty else { return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line)
        }
    }

    private func handle(_ line: String) {
        let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
        switch parts.first {
        case "progress" where parts.count == 3:
            guard var job = current, let done = Int(parts[1]), let total = Int(parts[2]) else { return }
            job.done = done
            job.total = total
            current = job
            post(Self.progressChanged, job, [:])
        case "finished":
            sawFinished = true
        case "error":
            lastError = parts.dropFirst().joined(separator: " ")
        default:
            break
        }
    }

    private func ended(status: Int32) {
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process = nil
        guard let job = current else { return }
        current = nil
        let ok = status == 0 && sawFinished
        if ok { OCRStore.shared.markComplete(job.entry, url: job.url) }
        var info: [String: Any] = ["ok": ok]
        if !ok, !stoppedByUser { info["message"] = lastError ?? "Reading stopped unexpectedly." }
        post(Self.finished, job, info)
        if !waiting.isEmpty { start(waiting.removeFirst()) }
    }

    private func post(_ name: Notification.Name, _ job: Job, _ info: [String: Any]) {
        NotificationCenter.default.post(name: name, object: job.url.path, userInfo: info)
    }
}
