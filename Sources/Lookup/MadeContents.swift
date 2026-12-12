import AppKit
import PDFKit

// The table of contents Lookup makes from a book's printed Contents page (Plans/contents-and-equation-links.md,
// stage 1; the rules in ContentsBuilder.swift, the reading in ContentsReading.swift), or from its headings when it has
// no printed Contents page (Plans/contents-from-headings.md, HeadingFinder.swift). Only on request. A PDF without a
// table of contents gets Lookup's whole; one with its own gets it merged: its correct entries kept, wrong ones fixed,
// missing ones added (the owner's choice); one with its own and no printed Contents page is left alone (the owner's
// choice), unless its own is mostly junk titles. Kept in the book's file in links.noindex with its links, never in
// the PDF.
// Each tab's ContentsState shows it (the panel, ⌘;, bookmark names, Copy Highlights), and section links go to it.

/// A book's table of contents as Lookup made it (saved with its links).
/// Saved as JSON: a field added later must be optional.
struct SavedContents: Codable, Sendable, Equatable {
    var entries: [MergedContents.Entry]
    /// The printed Contents pages it came from ("v", "vi"…).
    var contentsLabels: [String]
    /// Entries read from the printed Contents, and how many of their headings were found.
    var made: Int
    var found: Int
    /// The PDF had none (all Lookup's), or what the merge did.
    var whole: Bool
    var added: Int
    var fixed: Int
    /// Set aside: the PDF's own is shown (Use the PDF's Own Table of Contents).
    var usesOwn: Bool?
    /// The printed Contents' rows as links to their entries' places (Lookup's links put them on the page).
    var rowLinks: [ReferenceLink]?
    /// Made from the headings (no printed Contents page).
    var fromHeadings: Bool?

    /// The line under the contents list, saying what Lookup did.
    var note: String {
        let pages = contentsLabels.count > 1 ? "pp. \(contentsLabels.first!)–\(contentsLabels.last!)"
            : "p. \(contentsLabels.first ?? "?")"
        if usesOwn == true { return "The PDF’s own table of contents (Lookup’s is set aside)" }
        if fromHeadings == true { return "Made by Lookup from the PDF’s headings" }
        if whole { return "Made by Lookup from the printed Contents, \(pages)" }
        var did: [String] = []
        if added > 0 { did.append("added \(added) entr\(added == 1 ? "y" : "ies")") }
        if fixed > 0 { did.append("fixed \(fixed)") }
        return "Lookup \(did.joined(separator: " and ")) from the printed Contents, \(pages)"
    }
}

@MainActor
final class MadeContents {
    static let shared = MadeContents()
    /// Posted when a book's table of contents was made, removed or switched (object: the file's path).
    static let didChange = Notification.Name("LookupMadeContentsChanged")

    var store: LinksStore { ReferenceLinks.shared.store }
    private var making: Set<String> = []

    enum Outcome: Equatable {
        case made(SavedContents)
        /// The PDF's own matches its printed Contents: nothing to change.
        case unchanged
        /// No printed Contents page, and the PDF's own table of contents is kept as it is.
        case keptOwn
        /// No printed Contents page and no headings.
        case noContentsPage
        case unreadable
    }

    func isMaking(_ url: URL) -> Bool { making.contains(url.standardizedFileURL.path) }

    /// What Lookup made for the PDF at `url` (nil: nothing, or no book has anything yet: nothing is read then).
    func saved(for url: URL, document: PDFDocument) -> SavedContents? {
        guard store.exists, let entry = store.entry(for: BookmarkKey(document: document, url: url.standardizedFileURL)),
              entry.contents != nil else { return nil }
        return store.file(of: entry)?.contents
    }

    /// The entries section links should go to: Lookup's when it made a table of contents in use, else nil (the PDF's).
    func outline(for url: URL, document: PDFDocument) -> [ReferenceOutlineEntry]? {
        guard let saved = saved(for: url, document: document), saved.usesOwn != true else { return nil }
        return saved.entries.compactMap { entry in
            entry.page.map { ReferenceOutlineEntry(title: entry.title, page: $0, point: entry.point) }
        }
    }

    /// Makes the table of contents of the PDF at `url` in the background (`firstPage`: the page in view, looked at
    /// first for the Contents), saves it, and tells every tab of it. `remakeLinks`: then its links too (their
    /// section references go to it).
    func make(url: URL, source: PDFDocument, firstPage: Int? = nil, remakeLinks: Bool = false,
              done: ((Outcome) -> Void)? = nil) {
        let url = url.standardizedFileURL
        guard !making.contains(url.path) else { return }
        making.insert(url.path)
        let key = BookmarkKey(document: source, url: url)
        let callback = Callback(call: done)
        DispatchQueue.global(qos: .userInitiated).async {
            // In a helper process: PDFKit stops the program reading some pages (ContentsHelper.swift).
            let result: ContentsReading.Result?, readable: Bool
            switch ContentsHelper.read(url, firstPage: firstPage) {
            case .read(let read, _):
                result = read
                readable = read != nil || PDFDocument(url: url) != nil
            case .failed:
                result = nil
                readable = false
            }
            // Nothing made, though readable: because the PDF has its own table of contents (kept), or found nothing.
            let keptOwn = result == nil && readable
                && PDFDocument(url: url).map { ContentsBuilder.isUsableOwn(ContentsReading.ownContents(of: $0)) } == true
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let outcome = MadeContents.shared.finish(url: url, key: key, result: result, readable: readable, keptOwn: keptOwn)
                    if remakeLinks, case .made = outcome, let document = MadeContents.shared.document(at: url) {
                        ReferenceLinks.shared.make(url: url, source: document)
                    }
                    callback.call?(outcome)
                }
            }
        }
    }

    private struct Callback: @unchecked Sendable {   // a main-actor callback carried through the background queue
        let call: ((Outcome) -> Void)?
    }

    /// An open document of the file (its original), for remaking its links.
    private func document(at url: URL) -> PDFDocument? {
        (NSApp.delegate as? AppDelegate)?.readerControllers.flatMap(\.tabs)
            .first { FileRename.samePlace($0.url.path, url.path) }?.source
    }

    private func finish(url: URL, key: BookmarkKey, result: ContentsReading.Result?, readable: Bool, keptOwn: Bool) -> Outcome {
        making.remove(url.path)
        guard let result else { return !readable ? .unreadable : keptOwn ? .keptOwn : .noContentsPage }
        let contents: SavedContents
        if let merged = result.merged {
            if merged.unchanged {
                store.update(for: key, url: url) { $0.contents = nil }   // nothing of Lookup's is needed
                NotificationCenter.default.post(name: Self.didChange, object: url.path)
                return .unchanged
            }
            contents = SavedContents(entries: merged.entries, contentsLabels: result.contentsLabels, made: result.made.count,
                                     found: result.found, whole: false, added: merged.added, fixed: merged.fixed, usesOwn: nil,
                                     rowLinks: result.rowLinks.isEmpty ? nil : result.rowLinks)
        } else {
            let top = result.made.map(\.level).min() ?? 0
            let entries = result.made.map { MergedContents.Entry(title: $0.title, depth: $0.level - top, page: $0.page,
                                                                 point: $0.found ? $0.point : nil, origin: .added) }
            contents = SavedContents(entries: entries, contentsLabels: result.contentsLabels, made: result.made.count,
                                     found: result.found, whole: true, added: entries.count, fixed: 0, usesOwn: nil,
                                     rowLinks: result.rowLinks.isEmpty ? nil : result.rowLinks,
                                     fromHeadings: result.fromHeadings == true ? true : nil)
        }
        store.update(for: key, url: url) { $0.contents = contents }
        NotificationCenter.default.post(name: Self.didChange, object: url.path)
        return .made(contents)
    }

    /// Shows the PDF's own table of contents (`own`) or Lookup's again.
    func useOwn(_ own: Bool, url: URL, source: PDFDocument) {
        let url = url.standardizedFileURL
        let key = BookmarkKey(document: source, url: url)
        guard saved(for: url, document: source) != nil else { return }
        store.update(for: key, url: url) { $0.contents?.usesOwn = own ? true : nil }
        NotificationCenter.default.post(name: Self.didChange, object: url.path)
        if ReferenceLinks.shared.hasLinks(url, source: source) { ReferenceLinks.shared.make(url: url, source: source) }
    }

    /// Forgets Lookup's table of contents for the PDF at `url`.
    func remove(url: URL, source: PDFDocument) {
        let url = url.standardizedFileURL
        guard saved(for: url, document: source) != nil else { return }
        store.update(for: BookmarkKey(document: source, url: url), url: url) { $0.contents = nil }
        NotificationCenter.default.post(name: Self.didChange, object: url.path)
        if ReferenceLinks.shared.hasLinks(url, source: source) { ReferenceLinks.shared.make(url: url, source: source) }
    }

    /// The entries as an outline tree of `document`'s pages (in memory; the PDF's own outline is untouched). An entry
    /// without a page is left out.
    static func tree(_ entries: [MergedContents.Entry], in document: PDFDocument) -> PDFOutline {
        let root = PDFOutline()
        var stack: [(depth: Int, node: PDFOutline)] = [(-1, root)]
        for entry in entries {
            guard let index = entry.page, let page = document.page(at: index) else { continue }
            let node = PDFOutline()
            node.label = entry.title
            let box = page.bounds(for: .cropBox)
            node.destination = PDFDestination(page: page, at: entry.point ?? CGPoint(x: box.minX, y: box.maxY))
            while let last = stack.last, last.depth >= entry.depth { stack.removeLast() }
            let parent = stack.last?.node ?? root
            parent.insertChild(node, at: parent.numberOfChildren)
            stack.append((entry.depth, node))
        }
        return root
    }
}

// MARK: - The commands

extension ReaderWindowController {
    /// View ▸ Contents and Links ▸ Make Links and Contents…: a sheet asking which (the owner's design).
    @objc func makeLinks(_ sender: Any?) {
        guard isKey, let tab = selectedTab, let window, window.attachedSheet == nil else { return }
        guard !tab.isMostlyScanned else { sayNoLinks(for: tab); return }
        let contents = tab.contents
        contents.loadMade()
        let links = NSButton(checkboxWithTitle: "Links to equations, figures, sections and citations", target: nil, action: nil)
        links.state = .on
        let hasOwn = contents.ownRoot != nil
        let toc = NSButton(checkboxWithTitle: hasOwn ? "Fill in and fix its table of contents from the printed Contents page"
                                                     : "A table of contents from the printed Contents page or the headings",
                           target: nil, action: nil)
        toc.state = !hasOwn || contents.made != nil ? .on : .off
        let stack = NSStackView(views: [links, toc])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 420, height: stack.fittingSize.height)
        let alert = NSAlert()
        alert.messageText = "Make links and a table of contents for “\(tab.title)”"
        alert.informativeText = "Lookup keeps them for this PDF; the file isn’t changed."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Make")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.makeLinksAndContents(for: tab, links: links.state == .on, contents: toc.state == .on)
        }
    }

    /// Makes what was chosen: the table of contents first (section links go to it), then the links.
    func makeLinksAndContents(for tab: ReaderTab, links: Bool, contents: Bool, done: (() -> Void)? = nil) {
        if contents {
            makeContents(for: tab) { [weak self] _ in
                if links, let self { self.makeLinks(for: tab) { _ in done?() } } else { done?() }
            }
        } else if links {
            makeLinks(for: tab) { _ in done?() }
        } else {
            done?()
        }
    }

    /// View ▸ Contents and Links ▸ Make Table of Contents (and the contents panel's button): from the page in view
    /// first, if it's a Contents page.
    @objc func makeContents(_ sender: Any?) {
        guard isKey || sender is ContentsPanelView, let tab = selectedTab else { return }
        makeContents(for: tab)
    }

    /// Makes `tab`'s table of contents (checks call this: a quiet window is never key).
    func makeContents(for tab: ReaderTab, done: ((MadeContents.Outcome) -> Void)? = nil) {
        guard !MadeContents.shared.isMaking(tab.url) else { done?(.unreadable); return }
        guard !tab.isMostlyScanned else { sayNoLinks(for: tab); done?(.unreadable); return }
        let title = tab.title
        readerView.flashTitle("Making a table of contents for “\(title)”…", stays: true)
        let inView = tab.pdfView?.currentPage.map { tab.document.index(for: $0) }
        let hadLinks = ReferenceLinks.shared.hasLinks(tab.url, source: tab.source)
        MadeContents.shared.make(url: tab.url, source: tab.source, firstPage: inView, remakeLinks: hadLinks) { [weak self] outcome in
            self?.readerView.flashTitle(Self.message(for: outcome, title: title))
            done?(outcome)
        }
    }

    static func message(for outcome: MadeContents.Outcome, title: String) -> String {
        switch outcome {
        case .made(let made) where made.fromHeadings == true:
            return "Made a table of contents for “\(title)” from its headings (no printed Contents page found): \(made.made) entries"
        case .made(let made) where made.whole:
            return "Made a table of contents for “\(title)”: \(made.made) entries, \(made.found) found on their pages"
        case .made(let made):
            var did: [String] = []
            if made.added > 0 { did.append("added \(made.added) entr\(made.added == 1 ? "y" : "ies")") }
            if made.fixed > 0 { did.append("fixed \(made.fixed)") }
            return "Table of contents of “\(title)”: \(did.joined(separator: " and ")) from its printed Contents"
        case .unchanged:
            return "“\(title)”’s own table of contents already matches its printed Contents"
        case .keptOwn:
            return "“\(title)” has its own table of contents and no printed Contents page Lookup can read: nothing changed. If it has one, go to it and choose Make Table of Contents again"
        case .noContentsPage:
            return "Found no printed Contents page or headings in “\(title)”. If it has a Contents page, go to it and choose Make Table of Contents again"
        case .unreadable:
            return "Couldn’t read “\(title)”"
        }
    }

    /// View ▸ Contents and Links ▸ Use the PDF's Own / Lookup's Table of Contents.
    @objc func toggleOwnContents(_ sender: Any?) {
        guard isKey || sender is ContentsPanelView, let tab = selectedTab else { return }
        let contents = tab.contents
        contents.loadMade()
        guard let made = contents.made else { return }
        MadeContents.shared.useOwn(made.usesOwn != true, url: tab.url, source: tab.source)
    }

    /// View ▸ Contents and Links ▸ Remove Table of Contents: forgets Lookup's.
    @objc func removeContents(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        MadeContents.shared.remove(url: tab.url, source: tab.source)
        readerView.flashTitle("Removed Lookup’s table of contents from “\(tab.title)”")
    }

    /// Menu state for the table of contents items: nil for other actions.
    func validateContentsItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(makeContents(_:)):
            guard isKey, let tab = selectedTab else { return false }
            let busy = MadeContents.shared.isMaking(tab.url)
            item.title = busy ? "Making Table of Contents…" : Commands.makeContents.title
            return !busy
        case #selector(toggleOwnContents(_:)):
            guard isKey, let tab = selectedTab else { item.title = Commands.useOwnContents.title; return false }
            tab.contents.loadMade()
            let made = tab.contents.made
            item.title = made?.usesOwn == true ? "Use Lookup’s Table of Contents" : Commands.useOwnContents.title
            return made != nil && tab.contents.ownRoot != nil
        case #selector(removeContents(_:)):
            guard isKey, let tab = selectedTab else { return false }
            tab.contents.loadMade()
            return tab.contents.made != nil
        default:
            return nil
        }
    }
}
