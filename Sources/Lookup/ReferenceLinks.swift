import AppKit
import PDFKit

// Lookup's own links in a book (Plans/contents-and-equation-links.md, stage 3; the rules are in ReferenceFinder.swift,
// the reading in ReferenceReading.swift). View ▸ Contents and Links ▸ Make Links finds them; they're kept per book in
// Lookup's own folder, never in the PDF, and come back when the book opens again. On screen they're real link
// annotations on the shown document's pages, so PDFKit's own link handling (the pointing hand, a click goes there) and
// Lookup's (the link preview, ⌘[ back, a drag from a link selects text) work on them unchanged. Lookup adds none where
// the PDF has a link of its own; where that link goes to the wrong place (Tong's Fluid Mechanics: a third of its equation
// links, a page or two early), Lookup sends it to the right one instead, in memory only, unless Settings says to keep
// the PDF's (`Preferences.fixesWrongPDFLinks`).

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
    /// How many entries the table of contents Lookup made has (MadeContents.swift); nil: none made.
    var contents: Int?

    /// Two entries for the same book in one place: the one moved there wins.
    nonisolated static func join(_ entry: inout LinksEntry, _ other: LinksEntry) { entry = other }
}

/// One book's file: its links, and the table of contents Lookup made from its printed Contents (optional: older files
/// have none).
struct LinksFile: Codable, Sendable {
    var format: Int
    var links: [ReferenceLink]
    var contents: SavedContents?
}

/// Every book's links: Application Support/<bundle id>/links.noindex/ (Spotlight skips it), with `index.json` and a
/// `<id>.json` per book. Test apps have their own bundle id, so their own folder. Nothing is read until some book has
/// links (the index exists), and never at launch.
@MainActor
final class LinksStore {
    static let shared = LinksStore()
    /// Bumped when the rules change enough that saved links should be made again (they are, on opening the book).
    static let format = 3   // 2: equation numbers without parentheses, two-column order, lists ("Eqs. 5 and 6");
                            // 3: the PDF's own links that go to the wrong place get replacements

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

    /// A book's file, nil if it can't be read.
    func file(of entry: LinksEntry) -> LinksFile? {
        guard let data = try? Data(contentsOf: fileURL(for: entry)) else { return nil }
        return try? JSONDecoder().decode(LinksFile.self, from: data)
    }

    /// A book's links, nil if its file can't be read or they're from other rules.
    func links(of entry: LinksEntry) -> [ReferenceLink]? {
        guard entry.format == Self.format, let file = file(of: entry), file.format == Self.format else { return nil }
        return file.links
    }

    /// Changes a book's file (made if needed) and saves it with the file's size and date now; an entry left with
    /// neither links nor a table of contents goes, with its file.
    @discardableResult
    func update(for key: BookmarkKey, url: URL, _ change: (inout LinksFile) -> Void) -> LinksEntry? {
        let stamp = OCRStaleness.stamp(of: url)
        let old = exists ? saved.index(for: key) : nil   // may bring the index up to date: read it after
        var entries = exists ? saved.all : []
        let id = old.map { entries[$0].id } ?? UUID().uuidString
        var file = old.flatMap { self.file(of: entries[$0]) } ?? LinksFile(format: Self.format, links: [], contents: nil)
        if file.format != Self.format { file.links = []; file.format = Self.format }   // links from other rules
        change(&file)
        let entry = LinksEntry(id: id, path: key.path, pdfID: key.pdfID, pageCount: key.pageCount, fileID: key.fileID,
                               size: stamp?.size ?? 0, modified: stamp?.modified ?? 0, count: file.links.count,
                               format: Self.format, contents: file.contents.map { $0.entries.count })
        if file.links.isEmpty && file.contents == nil {
            if let old {
                entries.remove(at: old)
                try? FileManager.default.removeItem(at: fileURL(for: entry))
                saved.all = entries
            }
            return nil
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(file) { try? data.write(to: fileURL(for: entry), options: .atomic) }
        if let old { entries[old] = entry } else { entries.append(entry) }
        saved.all = entries
        return entry
    }

    /// Saves a book's links (replacing what it had; its table of contents stays).
    @discardableResult
    func save(_ links: [ReferenceLink], for key: BookmarkKey, url: URL) -> LinksEntry? {
        update(for: key, url: url) { $0.links = links }
    }

    /// Forgets a book's links (its table of contents stays).
    func remove(_ key: BookmarkKey) {
        guard exists, let entry = entry(for: key) else { return }
        update(for: key, url: URL(fileURLWithPath: entry.path)) { $0.links = [] }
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
        /// The PDF's own links sent elsewhere, with where they went before (put back by `takeOff`).
        var redirected: [ObjectIdentifier: (annotation: PDFAnnotation, destination: PDFDestination?, action: PDFAction?)] = [:]
        init(_ document: PDFDocument, url: URL) {
            self.document = document
            self.url = url
        }
    }
    private var attached: [Attached] = []
    private var making: Set<String> = []
    /// `Preferences.fixesWrongPDFLinks` as the links on the pages now follow it.
    private var fixes = Preferences.fixesWrongPDFLinks

    private init() {
        // The setting changed: every book's links are put on again, the PDF's wrong ones sent elsewhere or put back.
        NotificationCenter.default.addObserver(forName: Preferences.didChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ReferenceLinks.shared.settingsChanged() }
        }
        // A table of contents made, remade or removed: its Contents rows' links come and go with it.
        NotificationCenter.default.addObserver(forName: MadeContents.didChange, object: nil, queue: .main) { note in
            guard let path = note.object as? String else { return }
            MainActor.assumeIsolated { ReferenceLinks.shared.contentsChanged(path) }
        }
    }

    private func settingsChanged() {
        guard fixes != Preferences.fixesWrongPDFLinks else { return }
        fixes = Preferences.fixesWrongPDFLinks
        attached.removeAll { $0.document == nil }
        for record in attached where record.count > 0 { reload(record) }
    }

    private func contentsChanged(_ path: String) {
        attached.removeAll { $0.document == nil }
        for record in attached where FileRename.samePlace(record.url.path, path) { reload(record) }
    }

    /// Puts what the store has for the record's book on its pages again: its links and its Contents rows' links.
    private func reload(_ record: Attached) {
        guard let document = record.document else { return }
        let key = BookmarkKey(document: document.structure, url: record.url)
        guard store.exists, let entry = store.entry(for: key) else { takeOff(record); return }
        put(linksToPut(entry), on: record)
    }

    /// A book's links (if they're from the current rules) and its table of contents' Contents rows.
    private func linksToPut(_ entry: LinksEntry) -> [ReferenceLink] {
        guard let file = store.file(of: entry) else { return [] }
        let links = entry.format == LinksStore.format && file.format == LinksStore.format ? file.links : []
        return links + (file.contents?.rowLinks ?? [])
    }

    /// A PDF that just opened (called after the window's first draw): its links, if it has any. A file that changed
    /// since they were made (another version) gets them made again in the background: they were asked for once.
    func attach(_ document: PDFDocument, url: URL) {
        let url = url.standardizedFileURL
        attached.removeAll { $0.document == nil }
        guard !attached.contains(where: { $0.document === document }) else { return }
        let record = Attached(document, url: url)
        attached.append(record)
        guard store.exists, let entry = store.entry(for: BookmarkKey(document: document.structure, url: url)) else { return }
        let current = OCRStaleness.stamp(of: url).map { entry.size == $0.size && abs(entry.modified - $0.modified) < 0.001 } ?? false
        if current, store.links(of: entry) != nil {
            let links = linksToPut(entry)
            if !links.isEmpty {
                put(links, on: record)
                NotificationCenter.default.post(name: Self.didChange, object: url.path)
            }
        } else if entry.contents != nil && !current {
            // Another version of the file: its table of contents first (section links use it), then its links.
            MadeContents.shared.make(url: url, source: document.structure, remakeLinks: entry.count > 0)
        } else if entry.count > 0 {
            // Links from other rules, or a changed file: made again. (Not a book with none: its entry may be there only
            // for its table of contents, and links weren't asked for.)
            make(url: url, source: document.structure)
        }
    }

    func isMaking(_ url: URL) -> Bool { making.contains(url.standardizedFileURL.path) }

    /// Whether the book has links of Lookup's.
    func hasLinks(_ url: URL, source: PDFDocument) -> Bool {
        guard store.exists, let entry = store.entry(for: BookmarkKey(document: source, url: url.standardizedFileURL)) else { return false }
        return entry.count > 0
    }

    /// How many links of Lookup's `document` has (on its pages or waiting for them to come into view).
    func linkCount(on document: PDFDocument) -> Int {
        attached.first { $0.document === document }?.count ?? 0
    }

    /// The PDF's own links on `document`'s pages that Lookup sends elsewhere now (checks).
    func redirectedLinks(on document: PDFDocument) -> [PDFAnnotation] {
        attached.first { $0.document === document }?.redirected.values.map(\.annotation) ?? []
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
        // Section references go to Lookup's table of contents when it made one (and it's in use).
        let outline = MadeContents.shared.outline(for: url, document: source)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ReferenceReading.read(url, outline: outline)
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
        for record in attached where FileRename.samePlace(record.url.path, url.path) { reload(record) }
        NotificationCenter.default.post(name: Self.didChange, object: url.path)
    }

    /// Takes Lookup's links off the book's pages and forgets them (its Contents rows' links stay with its table of
    /// contents).
    func remove(url: URL, source: PDFDocument) {
        let url = url.standardizedFileURL
        store.remove(BookmarkKey(document: source, url: url))
        attached.removeAll { $0.document == nil }
        for record in attached where FileRename.samePlace(record.url.path, url.path) { reload(record) }   // Contents rows stay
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
        for (annotation, destination, action) in record.redirected.values {
            if let destination { annotation.destination = destination } else { annotation.action = action }
        }
        record.redirected = [:]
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
            // The PDF's links get the spots PDFKit lost first, so what's kept to put back has them.
            if fixes, links.contains(where: { $0.replaces != nil }) { LinkSpots.fill(page, in: document) }
            record.placed[index] = links.compactMap { link in
                guard let target = document.page(at: link.targetPage) else { return nil }
                // Up or down to the target, never sideways: a page narrower than the view stays where it is.
                let destination = PDFDestination(page: target, at: CGPoint(x: kPDFDestinationUnspecifiedValue, y: link.targetPoint.y))
                if let wrong = link.replaces {
                    if fixes { redirect(wrong, on: page, to: destination, in: record) }
                    return nil
                }
                let annotation = PDFAnnotation(bounds: link.rect, forType: .link, withProperties: nil)
                annotation.destination = destination
                annotation.border = border
                page.addAnnotation(annotation)
                return annotation
            }
        }
    }

    /// Sends the PDF's own link at `rect` to `destination`, remembering where it went before (the first time). Its look
    /// (a box some PDFs draw round their links) stays.
    private func redirect(_ rect: CGRect, on page: PDFPage, to destination: PDFDestination, in record: Attached) {
        guard let annotation = page.annotations.first(where: { $0.type == "Link" && LinkSpots.close($0.bounds, rect) })
        else { return }
        let id = ObjectIdentifier(annotation)
        if record.redirected[id] == nil {
            record.redirected[id] = (annotation, annotation.destination, annotation.action)
        }
        if annotation.destination != nil { annotation.destination = destination } else { annotation.action = PDFActionGoTo(destination: destination) }
    }

    /// Pages either side of those in view that carry their links too (so a link is there as soon as it scrolls in).
    static let pagesAround = 1
}

// MARK: - The commands

extension ReaderWindowController {
    /// Makes `tab`'s links (checks call this: a quiet window is never key). A scan without text can't have any.
    func makeLinks(for tab: ReaderTab, done: ((ReferenceReading.Result?) -> Void)? = nil) {
        let links = ReferenceLinks.shared
        guard !links.isMaking(tab.url) else { done?(nil); return }
        guard !tab.isMostlyScanned else { sayNoLinks(for: tab); done?(nil); return }
        let title = tab.title
        readerView.flashTitle("Making links in “\(title)”…", stays: true)
        links.make(url: tab.url, source: tab.source) { [weak self] result in
            guard let self else { done?(result); return }
            let made = result?.links.filter { $0.replaces == nil }.count ?? 0
            let kept = result?.counts.keptPDFLinks ?? 0, wrong = result?.counts.wrongPDFLinks ?? 0
            var message = result == nil ? "Couldn’t read “\(title)”"
                : made == 0 && wrong > 0 ? "“\(title)” has its own links for those references"
                : made == 0 && kept > 0 ? "“\(title)” already has its own links for those references"
                : made == 0 ? "Found nothing to link in “\(title)”"
                : "Made \(made.formatted()) link\(made == 1 ? "" : "s") in “\(title)”"
            if wrong > 0 {
                let them = "\(wrong.formatted()) of its own link\(wrong == 1 ? "" : "s")"
                message += Preferences.fixesWrongPDFLinks
                    ? (made == 0 ? "; fixed \(them), which went to the wrong place" : " and fixed \(them), which went to the wrong place")
                    : "; \(them) go\(wrong == 1 ? "es" : "") to the wrong place (kept, as Settings says)"
            }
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

    /// A scanned book: a sheet says why there are no links or table of contents (the owner's choice: such PDFs aren't
    /// compatible).
    func sayNoLinks(for tab: ReaderTab) {
        guard let window, window.attachedSheet == nil else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.messageText = "“\(tab.title)” is a scan without text, so Lookup can’t make links or a table of contents for it."
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }

    /// Menu state for the two items: nil for other actions.
    func validateLinksItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(makeLinks(_:)):
            guard isKey, let tab = selectedTab else { return false }
            let busy = ReferenceLinks.shared.isMaking(tab.url) || MadeContents.shared.isMaking(tab.url)
            item.title = busy ? "Making Links and Contents…" : Commands.makeLinks.title
            return !busy
        case #selector(removeLinks(_:)):
            guard isKey, let tab = selectedTab else { return false }
            return ReferenceLinks.shared.hasLinks(tab.url, source: tab.source)
        default:
            return nil
        }
    }
}
