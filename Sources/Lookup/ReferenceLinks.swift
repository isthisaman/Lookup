import AppKit
import PDFKit

// Lookup's own links in a book (Plans/contents-and-equation-links.md, stage 3; the rules are in ReferenceFinder.swift,
// the reading in ReferenceReading.swift). View ▸ Contents and Links ▸ Make Links finds them; they're kept per book in
// Lookup's own folder, never in the PDF, and come back when the book opens again. On screen they're real link
// annotations on the shown document's pages, so PDFKit's own link handling (the pointing hand, a click goes there) and
// Lookup's (the link preview, ⌘[ back, a drag from a link selects text) work on them unchanged. Lookup adds none where
// the PDF has a link of its own.

/// One book's links, as the index records them. Found like bookmarks (`BookmarkMatching`): by path, then by the
/// file's number on its disk, then by the PDF's permanent ID, with the same page count.
/// Saved as JSON: a field added later must be optional (decoding refuses a file that lacks one).
struct LinksEntry: Codable, Equatable, Sendable, SavedPDFEntry {
    var id: String
    var path: String
    var pdfID: String?
    var pageCount: Int
    var fileID: String?
    /// The file when its links were made: size and modification time (seconds since 1970).
    var size: Int64
    var modified: Double
    var count: Int
    /// `LinksStore.format` when they were made.
    var format: Int

    /// Two entries for the same book in one place: the one moved there wins.
    nonisolated static func join(_ entry: inout LinksEntry, _ other: LinksEntry) { entry = other }
}

/// One book's file: its links.
struct LinksFile: Codable, Sendable {
    var format: Int
    var links: [ReferenceLink]
}

/// Every book's links: Application Support/<bundle id>/links.noindex/ (Spotlight skips it), with `index.json` and a
/// `<id>.json` per book. Test apps have their own bundle id, so their own folder. Nothing is read until some book has
/// links (the index exists), and never at launch.
@MainActor
final class LinksStore {
    static let shared = LinksStore()
    /// Bumped when the rules change enough that saved links should be made again (they are, on opening the book).
    static let format = 2   // 2: equation numbers without parentheses, two-column order, lists ("Eqs. 5 and 6")

    let folder: URL
    private let saved: SavedEntries<LinksEntry>

    /// `folder`: checks give their own, so they never touch a real store.
    init(folder: URL? = nil) {
        self.folder = folder ?? LookupFolders.support("links.noindex")
        saved = SavedEntries(url: self.folder.appendingPathComponent("index.json"), asideName: "index",
                             fileNumbers: .whenDifferent)
    }

    var indexURL: URL { saved.url }
    /// Whether any book has links (the index exists).
    var exists: Bool { FileManager.default.fileExists(atPath: indexURL.path) }
    /// Whether the index has been read since launch (or `reload`).
    var hasRead: Bool { saved.hasRead }
    /// Forgets what was read, so the next use reads the index again (checks).
    func reload() { saved.reload() }

    func fileURL(for entry: LinksEntry) -> URL { folder.appendingPathComponent(entry.id + ".json") }

    /// The entry for this book; a renamed or moved one's path (and file number) is brought up to date.
    func entry(for key: BookmarkKey) -> LinksEntry? {
        guard exists, let index = saved.index(for: key) else { return nil }
        return saved.all[index]
    }

    /// A book's links, nil if its file can't be read or is from other rules.
    func links(of entry: LinksEntry) -> [ReferenceLink]? {
        guard entry.format == Self.format, let data = try? Data(contentsOf: fileURL(for: entry)),
              let file = try? JSONDecoder().decode(LinksFile.self, from: data), file.format == Self.format else { return nil }
        return file.links
    }

    /// Saves a book's links (replacing what it had), with the file's size and date now.
    @discardableResult
    func save(_ links: [ReferenceLink], for key: BookmarkKey, url: URL) -> LinksEntry {
        let stamp = OCRStaleness.stamp(of: url)
        let old = exists ? saved.index(for: key) : nil   // may bring the index up to date: read it after
        var entries = exists ? saved.all : []
        let entry = LinksEntry(id: old.map { entries[$0].id } ?? UUID().uuidString, path: key.path, pdfID: key.pdfID,
                               pageCount: key.pageCount, fileID: key.fileID, size: stamp?.size ?? 0,
                               modified: stamp?.modified ?? 0, count: links.count, format: Self.format)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(LinksFile(format: Self.format, links: links)) {
            try? data.write(to: fileURL(for: entry), options: .atomic)
        }
        if let old { entries[old] = entry } else { entries.append(entry) }
        saved.all = entries
        return entry
    }

    /// Forgets a book's links: its entry and its file.
    func remove(_ key: BookmarkKey) {
        guard let index = exists ? saved.index(for: key) : nil else { return }
        var entries = saved.all
        let entry = entries.remove(at: index)
        try? FileManager.default.removeItem(at: fileURL(for: entry))
        saved.all = entries
    }

    /// The book `key` names is now at `path` (renamed, moved, or kept by Save a Copy): its links go along.
    func move(_ key: BookmarkKey, to path: String) {
        guard exists, let index = saved.index(for: key) else { return }
        let before = saved.all
        let after = BookmarkMatching.moving(before, at: index, to: path, fileID: BookmarkKey.fileID(of: path),
                                            merge: LinksEntry.join)
        for gone in before where !after.contains(where: { $0.id == gone.id }) {
            try? FileManager.default.removeItem(at: fileURL(for: gone))
        }
        saved.all = after
    }
}

/// Puts each book's links on its open documents' pages, and makes them on request.
@MainActor
final class ReferenceLinks {
    static let shared = ReferenceLinks()
    /// Posted when a book's links were put on or taken off its pages (object: the file's path).
    static let didChange = Notification.Name("LookupReferenceLinksChanged")

    var store = LinksStore.shared

    /// A document with its book's links: all of them by page, and the link annotations now on its pages. An
    /// annotation on a page costs ~12 KB (2,500 links: +30 MB), so only the pages in view, and one either side, carry
    /// them (`refresh`), moving along as the reader scrolls: PDFKit only looks for links on pages in view anyway.
    @MainActor private final class Attached {
        weak var document: PDFDocument?
        let url: URL
        var byPage: [Int: [ReferenceLink]] = [:]
        var count = 0
        var placed: [Int: [PDFAnnotation]] = [:]
        init(_ document: PDFDocument, url: URL) {
            self.document = document
            self.url = url
        }
    }
    private var attached: [Attached] = []
    private var making: Set<String> = []

    /// A PDF that just opened (called after the window's first draw): its links, if it has any. A file that changed
    /// since they were made (another version) gets them made again in the background: they were asked for once.
    func attach(_ document: PDFDocument, url: URL) {
        let url = url.standardizedFileURL
        attached.removeAll { $0.document == nil }
        guard !attached.contains(where: { $0.document === document }) else { return }
        let record = Attached(document, url: url)
        attached.append(record)
        guard store.exists, let entry = store.entry(for: BookmarkKey(document: document.structure, url: url)) else { return }
        if let stamp = OCRStaleness.stamp(of: url), entry.size == stamp.size, abs(entry.modified - stamp.modified) < 0.001,
           let links = store.links(of: entry) {
            put(links, on: record)
            NotificationCenter.default.post(name: Self.didChange, object: url.path)
        } else {
            make(url: url, source: document.structure)
        }
    }

    func isMaking(_ url: URL) -> Bool { making.contains(url.standardizedFileURL.path) }

    /// Whether the book has links of Lookup's.
    func hasLinks(_ url: URL, source: PDFDocument) -> Bool {
        store.exists && store.entry(for: BookmarkKey(document: source, url: url.standardizedFileURL)) != nil
    }

    /// How many links of Lookup's `document` has (on its pages or waiting for them to come into view).
    func linkCount(on document: PDFDocument) -> Int {
        attached.first { $0.document === document }?.count ?? 0
    }

    /// Lookup's link annotations on `document`'s pages now (checks).
    func annotations(on document: PDFDocument) -> [PDFAnnotation] {
        attached.first { $0.document === document }?.placed.values.flatMap { $0 } ?? []
    }

    /// Finds the links of the PDF at `url` in the background, saves them and puts them on its open documents' pages;
    /// `done` gets what was found (nil: the file couldn't be read). Once per book at a time.
    func make(url: URL, source: PDFDocument, done: ((ReferenceReading.Result?) -> Void)? = nil) {
        let url = url.standardizedFileURL
        guard !making.contains(url.path) else { return }
        making.insert(url.path)
        let key = BookmarkKey(document: source, url: url)
        let callback = Callback(call: done)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ReferenceReading.read(url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    ReferenceLinks.shared.finish(url: url, key: key, result: result)
                    callback.call?(result)
                }
            }
        }
    }

    /// Carries a main-actor callback through the background queue untouched (it's only called on the main thread).
    private struct Callback: @unchecked Sendable {
        let call: ((ReferenceReading.Result?) -> Void)?
    }

    private func finish(url: URL, key: BookmarkKey, result: ReferenceReading.Result?) {
        making.remove(url.path)
        guard let result else { return }
        store.save(result.links, for: key, url: url)
        attached.removeAll { $0.document == nil }
        for record in attached where FileRename.samePlace(record.url.path, url.path) { put(result.links, on: record) }
        NotificationCenter.default.post(name: Self.didChange, object: url.path)
    }

    /// Takes Lookup's links off the book's pages and forgets them.
    func remove(url: URL, source: PDFDocument) {
        let url = url.standardizedFileURL
        store.remove(BookmarkKey(document: source, url: url))
        attached.removeAll { $0.document == nil }
        for record in attached where FileRename.samePlace(record.url.path, url.path) { takeOff(record) }
        NotificationCenter.default.post(name: Self.didChange, object: url.path)
    }

    /// Puts a book's links on the document (what it had of Lookup's before is taken off first).
    private func put(_ links: [ReferenceLink], on record: Attached) {
        takeOff(record)
        record.byPage = Dictionary(grouping: links, by: \.page)
        record.count = links.count
        refresh(record)
    }

    private func takeOff(_ record: Attached) {
        for annotations in record.placed.values {
            for annotation in annotations { annotation.page?.removeAnnotation(annotation) }
        }
        record.placed = [:]
        record.byPage = [:]
        record.count = 0
    }

    /// A page view showing `view.document` moved (scrolled, jumped, shown, given another PDF): the PDF's own links on
    /// the pages now in view get the spots PDFKit lost (LinkSpots.swift), and Lookup's links follow the view. Quick when
    /// the pages were seen before and the PDF has none of Lookup's.
    func viewMoved(_ view: ReaderView) {
        LinkSpots.fill(pagesIn: view)
        guard let document = view.document, !attached.isEmpty,
              let record = attached.first(where: { $0.document === document }), record.count > 0 else { return }
        refresh(record)
    }

    /// The pages that should carry links: those in view in any page view showing the document (both halves of a
    /// split, other windows), and one either side. Link annotations go on those and come off the others.
    private func refresh(_ record: Attached) {
        guard let document = record.document else { return }
        var wanted = Set<Int>()
        let views = (NSApp.delegate as? AppDelegate)?.readerControllers.flatMap(\.tabs).compactMap(\.pdfView) ?? []
        for view in views where view.document === document && view.window != nil {
            guard let range = view.pagesInView else { continue }
            wanted.formUnion(max(0, range.lowerBound - Self.pagesAround)...(range.upperBound + Self.pagesAround))
        }
        for (index, annotations) in record.placed where !wanted.contains(index) {
            for annotation in annotations { annotation.page?.removeAnnotation(annotation) }
            record.placed[index] = nil
        }
        let border = PDFBorder()
        border.lineWidth = 0
        for index in wanted where record.placed[index] == nil {
            guard let links = record.byPage[index], let page = document.page(at: index) else { continue }
            record.placed[index] = links.compactMap { link in
                guard let target = document.page(at: link.targetPage) else { return nil }
                let annotation = PDFAnnotation(bounds: link.rect, forType: .link, withProperties: nil)
                annotation.destination = PDFDestination(page: target, at: link.targetPoint)
                annotation.border = border
                page.addAnnotation(annotation)
                return annotation
            }
        }
    }

    /// Pages either side of those in view that carry their links too (so a link is there as soon as it scrolls in).
    static let pagesAround = 1
}

// MARK: - The commands

extension ReaderWindowController {
    /// View ▸ Contents and Links ▸ Make Links: for the PDF in the half you're in.
    @objc func makeLinks(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        makeLinks(for: tab)
    }

    /// Makes `tab`'s links (checks call this: a quiet window is never key). A scan without text can't have any.
    func makeLinks(for tab: ReaderTab, done: ((ReferenceReading.Result?) -> Void)? = nil) {
        let links = ReferenceLinks.shared
        guard !links.isMaking(tab.url) else { done?(nil); return }
        guard !tab.isMostlyScanned else { sayNoLinks(for: tab); done?(nil); return }
        let title = tab.title
        readerView.flashTitle("Making links in “\(title)”…", stays: true)
        links.make(url: tab.url, source: tab.source) { [weak self] result in
            guard let self else { done?(result); return }
            let made = result?.links.count ?? 0, kept = result?.counts.keptPDFLinks ?? 0
            let message = result == nil ? "Couldn’t read “\(title)”"
                : made == 0 && kept > 0 ? "“\(title)” already has its own links for those references"
                : made == 0 ? "Found nothing to link in “\(title)”"
                : "Made \(made.formatted()) link\(made == 1 ? "" : "s") in “\(title)”"
            self.readerView.flashTitle(message)
            done?(result)
        }
    }

    /// View ▸ Contents and Links ▸ Remove Links.
    @objc func removeLinks(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        ReferenceLinks.shared.remove(url: tab.url, source: tab.source)
        readerView.flashTitle("Removed Lookup’s links from “\(tab.title)”")
    }

    /// A scanned book: a sheet says why there are no links (the owner's choice: such PDFs aren't compatible).
    private func sayNoLinks(for tab: ReaderTab) {
        guard let window, window.attachedSheet == nil else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = "“\(tab.title)” is a scan without text, so Lookup can’t make links in it."
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }

    /// Menu state for the two items: nil for other actions.
    func validateLinksItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(makeLinks(_:)):
            guard isKey, let tab = selectedTab else { return false }
            let busy = ReferenceLinks.shared.isMaking(tab.url)
            item.title = busy ? "Making Links…" : Commands.makeLinks.title
            return !busy
        case #selector(removeLinks(_:)):
            guard isKey, let tab = selectedTab else { return false }
            return ReferenceLinks.shared.hasLinks(tab.url, source: tab.source)
        default:
            return nil
        }
    }
}
