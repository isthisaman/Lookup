import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for Lookup's own links (ReferenceLinks.swift): View ▸ Contents and Links; Make Links on the test
// book (LINKS_PDF, from tools/make_links_pdf.py, copied into a folder here): the links are on its pages as link
// annotations going to the right pages, none over the PDF's own link (which goes to the wrong place, so Lookup sends it
// to the equation, and back with Settings' fix off), the page view finds them as it finds any link
// (the preview, a click's jump), they're saved and come back when the book opens again, after a rename, and made again
// for a file that changed; Remove Links; a scan gets none. Nothing of the store is read until a book has links.
launchStart = CFAbsoluteTimeGetCurrent()
OCRHelper.runIfRequested()

@MainActor
final class LinksHarness {
    var failures = 0, passes = 0
    let manager = FileManager.default
    let env = ProcessInfo.processInfo.environment

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64 = 120) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while !condition() { if Date() > until { return false }; await pause(50) }
        return true
    }
    func items(_ action: Selector, in menu: NSMenu? = NSApp.mainMenu) -> [NSMenuItem] {
        (menu?.items ?? []).flatMap { item in (item.action == action ? [item] : []) + items(action, in: item.submenu) }
    }

    /// Makes `tab`'s links and waits for them.
    func make(_ tab: ReaderTab, in reader: ReaderWindowController) async -> ReferenceReading.Result? {
        var result: ReferenceReading.Result?
        var finished = false
        reader.makeLinks(for: tab) { result = $0; finished = true }
        _ = await wait(10) { finished }
        return result
    }

    func run() async {
        await pause(900)
        guard let reader, let out = env["HARNESS_OUT"], let linksPDF = env["LINKS_PDF"] else {
            print("ABORT  expected a window, HARNESS_OUT and LINKS_PDF"); failures += 1; finish(); return
        }
        Preferences.tabBarAnimationDuration = 0
        let store = LinksStore.shared
        try? manager.removeItem(at: store.folder); store.reload()
        let folder = URL(fileURLWithPath: out).appendingPathComponent("files")
        try? manager.removeItem(at: folder)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookURL = folder.appendingPathComponent("book.pdf")
        try? manager.copyItem(at: URL(fileURLWithPath: linksPDF), to: bookURL)

        // The menu items.
        let makeItems = items(#selector(ReaderWindowController.makeLinks(_:)))
        let removeItems = items(#selector(ReaderWindowController.removeLinks(_:)))
        check("View ▸ Contents and Links ▸ Make Links and Remove Links, no default shortcuts",
              makeItems.count == 1 && removeItems.count == 1 && makeItems[0].menu?.title == "Contents and Links"
              && makeItems[0].menu?.supermenu?.title == "View" && makeItems[0].keyEquivalent.isEmpty
              && removeItems[0].keyEquivalent.isEmpty,
              "\(makeItems.map { $0.menu?.title ?? "-" }) \(removeItems.map(\.title))")

        (NSApp.delegate as? AppDelegate)?.open([bookURL], in: reader)
        guard await wait(5, { reader.tabs.contains { $0.title == "book" } }),
              let book = reader.tabs.first(where: { $0.title == "book" }) else {
            print("ABORT  the book didn't open: \(reader.tabs.map(\.title))"); failures += 1; finish(); return
        }
        reader.selectTab(at: reader.tabs.firstIndex { $0 === book } ?? 0)
        await pause(300)
        check("opening a book reads nothing of the links store while no book has links", !store.hasRead && !store.exists)
        check("no links before asking", ReferenceLinks.shared.linkCount(on: book.document) == 0
              && !ReferenceLinks.shared.hasLinks(book.url, source: book.source))

        // Make Links, with page 3 (index 2) in view: the links go on the pages in view and one either side.
        // + 1: the PDF's own link on page 3 goes to the title page, not to (1.1): Lookup's replacement for it.
        let total = 7 + 2 * 12 + 1
        if let page = book.document.page(at: 2) {
            book.pdfView?.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: page.bounds(for: .cropBox).maxY)))
        }
        await pause(300)
        let inView = book.pdfView?.pagesInView
        let started = Date()
        let result = await make(book, in: reader)
        check("Make Links finds them", result?.links.count == total && ReferenceLinks.shared.linkCount(on: book.document) == total,
              "\(result?.links.count ?? -1) links in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        let page2 = book.document.page(at: 2)
        let annotations = ReferenceLinks.shared.annotations(on: book.document).filter { $0.page === page2 }
        check("…and puts them on the pages as links", annotations.count == 7 && annotations.allSatisfy {
            $0.type == "Link" && $0.destination?.page != nil }, "\(annotations.count)")
        let carrying = Set(ReferenceLinks.shared.annotations(on: book.document).compactMap { $0.page.map { book.document.index(for: $0) } })
        check("only the pages in view and one either side carry them", inView.map { range in
            carrying.allSatisfy { $0 >= range.lowerBound - 1 && $0 <= range.upperBound + 1 } } == true && !carrying.contains(16),
              "in view \(inView.map { "\($0)" } ?? "-"), carrying \(carrying.sorted())")
        let targets = annotations.compactMap { $0.destination?.page.map { book.document.index(for: $0) } }.sorted()
        check("each goes to its equation, section, figure or bibliography page", targets == [1, 1, 1, 3, 4, 4, 4], "\(targets)")
        let own = page2?.annotations.filter { $0.type == "Link" && !annotations.contains($0) } ?? []
        check("the PDF's own link stays, with none of Lookup's over it", own.count == 1
              && !annotations.contains { ReferenceFinder.overlaps($0.bounds, own[0].bounds) })
        func ownTarget() -> Int? {
            guard let link = own.first, let page = (link.destination ?? (link.action as? PDFActionGoTo)?.destination)?.page
            else { return nil }
            return book.document.index(for: page)
        }
        check("the PDF's own link, going to the wrong place, is sent to the equation instead", ownTarget() == 1
              && ReferenceLinks.shared.redirectedLinks(on: book.document).count == 1
              && result?.counts.wrongPDFLinks == 1 && result?.links.filter { $0.replaces != nil }.count == 1,
              "goes to \(ownTarget().map(String.init) ?? "-")")
        Preferences.fixesWrongPDFLinks = false
        await pause()
        check("Settings' fix off: it goes where the PDF says again", ownTarget() == 0
              && ReferenceLinks.shared.redirectedLinks(on: book.document).isEmpty
              && ReferenceLinks.shared.annotations(on: book.document).filter { $0.page === page2 }.count == 7,
              "goes to \(ownTarget().map(String.init) ?? "-")")
        Preferences.fixesWrongPDFLinks = true
        await pause()
        check("…and on: fixed again", ownTarget() == 1, "goes to \(ownTarget().map(String.init) ?? "-")")
        check("nothing drawn: no border", annotations.allSatisfy { ($0.border?.lineWidth ?? 0) == 0 })
        check("saved for the book", store.exists && ReferenceLinks.shared.hasLinks(book.url, source: book.source)
              && store.entry(for: BookmarkKey(document: book.source, url: book.url))?.count == total)

        // The page view finds them as it finds any link: the preview's and a click's jump.
        // (Looked up again: turning the fix off and on put the links on afresh.)
        let current = ReferenceLinks.shared.annotations(on: book.document).filter { $0.page === page2 }
        if let view = book.pdfView, let page = page2, let first = current.first(where: {
            $0.destination?.page.map { book.document.index(for: $0) } == 1 }) {
            view.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: page.bounds(for: .cropBox).maxY)))
            await pause(300)
            let point = view.convert(NSPoint(x: first.bounds.midX, y: first.bounds.midY), from: page)
            let found = view.internalLink(at: point)
            check("the page view finds a link of Lookup's under the pointer", found?.annotation === first
                  && found?.destination.page === book.document.page(at: 1))
            if let destination = found?.destination {
                let before = book.history.canGoBack
                view.recordingJump { view.go(to: destination) }
                await pause(300)
                let now = view.currentPage.map { book.document.index(for: $0) }
                check("following it goes there, as a jump ⌘[ can undo", now == 1 && book.history.canGoBack && !before,
                      "page \(now ?? -1)")
            }
        } else {
            check("the page view finds a link of Lookup's under the pointer", false, "no view or link")
        }

        // Scrolled to the end: the links move along to the pages now in view.
        if let view = book.pdfView, let last = book.document.page(at: book.document.pageCount - 1) {
            view.go(to: PDFDestination(page: last, at: NSPoint(x: 0, y: last.bounds(for: .cropBox).maxY)))
            await pause(300)
            let now = ReferenceLinks.shared.annotations(on: book.document)
            check("scrolled to the end, the links move along with the pages in view",
                  now.contains { $0.page === last } && !now.contains { $0.page === page2 }
                  && (page2?.annotations.count ?? -1) == 1,
                  "\(Set(now.compactMap { $0.page.map { book.document.index(for: $0) } }).sorted())")
        }

        // Opened again: the links come back (after the first draw).
        if let index = reader.tabs.firstIndex(where: { $0 === book }) { reader.closeTab(at: index) }
        await pause(300)
        store.reload()
        (NSApp.delegate as? AppDelegate)?.open([bookURL], in: reader)
        var again = reader.tabs.first { $0.title == "book" }
        check("opened again, the book has its links back", await wait(3) {
            again.map { ReferenceLinks.shared.linkCount(on: $0.document) == total } ?? false },
              "\(again.map { ReferenceLinks.shared.linkCount(on: $0.document) } ?? -1)")

        // Renamed: they go along.
        if let tab = again {
            let renamed = reader.rename(tab, to: "renamed")
            let kept = await wait(3) { ReferenceLinks.shared.linkCount(on: tab.document) == total }
            check("renamed, the book keeps its links", renamed && kept
                  && store.entry(for: BookmarkKey(document: tab.source, url: tab.url))?.path == tab.url.path,
                  "\(tab.url.lastPathComponent): \(ReferenceLinks.shared.linkCount(on: tab.document))")
            again = tab
        }

        // A file that changed since: its links are made again by themselves.
        if let tab = again, let index = reader.tabs.firstIndex(where: { $0 === tab }) {
            let url = tab.url
            reader.closeTab(at: index)
            await pause(300)
            try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)
            (NSApp.delegate as? AppDelegate)?.open([url], in: reader)
            let reopened = reader.tabs.first { $0.url.lastPathComponent == url.lastPathComponent }
            let remade = await wait(5) { reopened.map { ReferenceLinks.shared.linkCount(on: $0.document) == total } ?? false }
            let entry = reopened.flatMap { store.entry(for: BookmarkKey(document: $0.source, url: $0.url)) }
            check("a file that changed gets its links made again", remade && entry.map {
                abs($0.modified - (OCRStaleness.stamp(of: url)?.modified ?? 0)) < 0.001 } == true)
            again = reopened
        }

        // Remove Links.
        if let tab = again {
            let entry = store.entry(for: BookmarkKey(document: tab.source, url: tab.url))
            ReferenceLinks.shared.remove(url: tab.url, source: tab.source)
            let ownLink = tab.document.page(at: 2)?.annotations.first { $0.type == "Link" }
            check("Remove Links takes them off the pages and forgets them, and the PDF's own link goes where it says again",
                  ReferenceLinks.shared.linkCount(on: tab.document) == 0
                  && (tab.document.page(at: 2)?.annotations.count ?? -1) == 1
                  && ownLink?.destination?.page.map { tab.document.index(for: $0) } == 0
                  && !ReferenceLinks.shared.hasLinks(tab.url, source: tab.source)
                  && entry.map { !manager.fileExists(atPath: store.fileURL(for: $0).path) } == true)
        }

        // A scan without text: no links.
        if let scanned = env["SCANNED_PDF"] {
            (NSApp.delegate as? AppDelegate)?.open([URL(fileURLWithPath: scanned)], in: reader)
            if await wait(5, { reader.tabs.contains { $0.title == "scanned" } }), let tab = reader.tabs.first(where: { $0.title == "scanned" }) {
                reader.makeLinks(for: tab)
                await pause(200)
                if let sheet = reader.window?.attachedSheet { reader.window?.endSheet(sheet) }
                check("a scan without text gets no links", !ReferenceLinks.shared.isMaking(tab.url)
                      && ReferenceLinks.shared.linkCount(on: tab.document) == 0)
            }
        }

        // The PDF's own links whose spot PDFKit loses (FitH places): filled in once their page is in view, so the
        // preview and a click land on the line, not the page's top.
        if let spots = env["SPOTS_PDF"] {
            (NSApp.delegate as? AppDelegate)?.open([URL(fileURLWithPath: spots)], in: reader)
            if await wait(5, { reader.tabs.contains { $0.title == "spots" } }), let tab = reader.tabs.first(where: { $0.title == "spots" }) {
                reader.selectTab(at: reader.tabs.firstIndex { $0 === tab } ?? 0)
                await pause(300)
                let view = tab.pdfView
                if let page = tab.document.page(at: 0) { view?.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: 792))) }
                await pause(300)
                let link = tab.document.page(at: 0)?.annotations.filter { $0.type == "Link" }.max { $0.bounds.maxY < $1.bounds.maxY }
                let destination = link.flatMap { $0.destination ?? ($0.action as? PDFActionGoTo)?.destination }
                check("a FitH link on a page in view gets its spot", destination.map { abs($0.point.y - 500) < 0.01 } == true,
                      "\(destination.map { "\($0.point)" } ?? "none")")
                if let view, let link, let page = link.page {
                    let point = view.convert(NSPoint(x: link.bounds.midX, y: link.bounds.midY), from: page)
                    let found = view.internalLink(at: point)
                    check("…which the preview and a click use", found.map { abs($0.destination.point.y - 500) < 0.01 } == true)
                    if let found {
                        view.recordingJump { view.go(to: found.destination) }
                        await pause(300)
                        let top = view.currentDestination
                        let landed = top.map { abs($0.point.y - 500) < 30 && $0.page === tab.document.page(at: 2) } ?? false
                        check("following it lands on the line, not the page's top", landed,
                              "\(top.map { "page \(tab.document.index(for: $0.page!)) y \(Int($0.point.y))" } ?? "none")")
                    }
                }
            }
        }

        try? manager.removeItem(at: store.folder)
        finish()
    }

    func finish() {
        print("RESULT \(passes) passed, \(failures) failed"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = LinksHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
