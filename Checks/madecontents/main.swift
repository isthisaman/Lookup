import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for the table of contents Lookup makes from a printed Contents page (MadeContents.swift): on a book
// without one (CONTENTS_PDF), Make Table of Contents fills the panel (and its note), bookmark names and section links
// use it, it's saved and comes back, both tabs of the file follow; on a book with its own partial, partly wrong one
// (CONTENTS_OWN_PDF) the merge keeps, fixes and adds, Use the PDF's Own switches back and forth, Remove forgets it; a
// scan gets none; a book without page labels whose titles' words ran together (CONTENTS_PLAIN_PDF) is read right; the
// reading runs in a helper process, started again without a page it stopped on; a paper with no printed Contents page
// (HEADINGS_PDF) gets one from its headings, one with its own (HEADINGS_OWN_PDF) is left alone. The PDFs from
// tools/make_contents_pdf.py, copied into a folder here.
launchStart = CFAbsoluteTimeGetCurrent()
OCRHelper.runIfRequested()
ContentsHelper.runIfRequested()   // started as the contents helper (Make Table of Contents): read, print, exit

@MainActor
final class MadeContentsHarness {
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
    /// Every entry of an outline tree, depth-first, as "··title@page".
    func shape(_ root: PDFOutline?, in document: PDFDocument) -> [String] {
        var lines: [String] = []
        func walk(_ node: PDFOutline, _ depth: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                let page = child.target?.page.map { document.index(for: $0) + 1 } ?? 0
                lines.append(String(repeating: "·", count: depth) + (child.label ?? "") + "@\(page)")
                walk(child, depth + 1)
            }
        }
        if let root { walk(root, 0) }
        return lines
    }
    func open(_ url: URL, in reader: ReaderWindowController, title: String) async -> ReaderTab? {
        (NSApp.delegate as? AppDelegate)?.open([url], in: reader)
        guard await wait(5, { reader.tabs.contains { $0.title == title } }), let tab = reader.tabs.first(where: { $0.title == title })
        else { return nil }
        reader.selectTab(at: reader.tabs.firstIndex { $0 === tab } ?? 0)
        await pause(300)
        return tab
    }
    func makeContents(_ tab: ReaderTab, in reader: ReaderWindowController) async -> MadeContents.Outcome? {
        var outcome: MadeContents.Outcome?
        reader.makeContents(for: tab) { outcome = $0 }
        _ = await wait(10) { outcome != nil }
        await pause(200)
        return outcome
    }

    func run() async {
        await pause(900)
        guard let reader, let out = env["HARNESS_OUT"], let plainPDF = env["CONTENTS_PDF"], let ownPDF = env["CONTENTS_OWN_PDF"] else {
            print("ABORT  expected a window, HARNESS_OUT, CONTENTS_PDF and CONTENTS_OWN_PDF"); failures += 1; finish(); return
        }
        Preferences.tabBarAnimationDuration = 0
        Preferences.contentsShown = true
        Preferences.contentsShowsBookmarks = false
        Preferences.contentsShowsHighlights = false
        let store = LinksStore.shared
        try? manager.removeItem(at: store.folder); store.reload()
        try? manager.removeItem(at: BookmarkStore.shared.fileURL); BookmarkStore.shared.reload()
        let folder = URL(fileURLWithPath: out).appendingPathComponent("files")
        try? manager.removeItem(at: folder)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookURL = folder.appendingPathComponent("book.pdf"), ownURL = folder.appendingPathComponent("owned.pdf")
        try? manager.copyItem(at: URL(fileURLWithPath: plainPDF), to: bookURL)
        try? manager.copyItem(at: URL(fileURLWithPath: ownPDF), to: ownURL)

        // The menu.
        let make = items(#selector(ReaderWindowController.makeContents(_:)))
        let sheet = items(#selector(ReaderWindowController.makeLinks(_:)))
        check("View ▸ Contents and Links: Make Links and Contents…, Make Table of Contents, Use the PDF's Own, Remove",
              make.first?.menu?.title == "Contents and Links" && sheet.first?.title == "Make Links and Contents…"
              && items(#selector(ReaderWindowController.toggleOwnContents(_:))).count == 1
              && items(#selector(ReaderWindowController.removeContents(_:))).count == 1,
              "\(sheet.map(\.title)) \(make.map(\.title))")

        // A book without a table of contents.
        guard let book = await open(bookURL, in: reader, title: "book") else {
            print("ABORT  the book didn't open"); failures += 1; finish(); return
        }
        let panel = reader.readerView.contentsPanel
        check("no table of contents: the panel offers to make one", book.contents.root == nil && !panel.makeButton.isHidden)
        let outcome = await makeContents(book, in: reader)
        guard case .made(let made)? = outcome else {
            check("Make Table of Contents makes one", false, "\(String(describing: outcome))"); finish(); return
        }
        let tree = shape(book.contents.root, in: book.document)
        check("Make Table of Contents makes one from the printed Contents (not the List of Figures)", made.whole && tree == [
            "Preface@5", "Part I Basics@6", "·1 Introduction@6", "··1.1 Motivation@7",
            "··1.2 A rather long section title that wraps onto the next line@8", "·2 Methods@10", "··2.1 Tools@11", "··Problems@12",
            "·3 Results@13", "··3.1 Numbers@14", "·Bibliography@15"], "\(tree)")
        check("each entry goes to its heading's line", book.contents.root.flatMap { root in
            (0..<root.numberOfChildren).compactMap { root.child(at: $0) }.first { $0.label == "Part I Basics" }?.child(at: 0)?.child(at: 0) }
            .map { abs(($0.target?.point.y ?? 0) - 518) < 6 } == true)
        check("the panel shows it, its button gone, the note under the list says where it came from",
              panel.makeButton.isHidden && !panel.madeNote.isHidden
              && panel.madeNote.stringValue == "Made by Lookup from the printed Contents, pp. ii–iii", panel.madeNote.stringValue)
        if let view = book.pdfView, let page = book.document.page(at: 6) {
            view.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: 400)))
            await pause(300)
            guard let position = view.readingPosition else { check("bookmark names use it", false, "no position"); return }
            let name = book.bookmarkName(at: position, lines: view.readingLinesBelowTop)
            check("bookmark names use it", name.hasPrefix("1.1 Motivation"), name)
        }
        check("saved for the book", store.entry(for: book.bookmarkKey)?.contents == 11)

        // The printed Contents' rows become links to their entries' places, put on the page like Lookup's links.
        func rowLinks(on tab: ReaderTab, page index: Int) async -> [PDFAnnotation] {
            guard let view = tab.pdfView, let page = tab.document.page(at: index) else { return [] }
            view.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: 792)))
            await pause(400)
            ReferenceLinks.shared.viewMoved(view)
            return ReferenceLinks.shared.annotations(on: tab.document).filter { $0.page === page }
        }
        func target(_ annotation: PDFAnnotation?, in tab: ReaderTab) -> Int? {
            annotation?.destination?.page.map { tab.document.index(for: $0) }
        }
        let rows = await rowLinks(on: book, page: 1)
        let methods = rows.first { $0.bounds.contains(NSPoint(x: 100, y: 564)) }   // the "2 Methods . . . 5" row
        let saved = store.entry(for: book.bookmarkKey).flatMap { store.file(of: $0) }?.contents?.rowLinks?.count
        check("the printed Contents' rows link to their entries (8 rows on its first page, 11 in all)",
              rows.count == 8 && saved == 11 && target(methods, in: book) == 9 && methods?.bounds.maxX ?? 0 > 500,
              "\(rows.count) on the page, \(saved ?? -1) saved, 2 Methods → \(target(methods, in: book) ?? -1)")

        // Section links go to it.
        var linked = false
        reader.makeLinks(for: book) { _ in linked = true }
        _ = await wait(10) { linked }
        let stored = store.entry(for: book.bookmarkKey).flatMap { store.links(of: $0) } ?? []
        let sections = stored.filter { $0.kind == .section }.map { $0.targetPage + 1 }
        check("section links go to Lookup's table of contents", sections == [11, 13], "\(sections)")
        let withLinks = await rowLinks(on: book, page: 1).count
        check("…and the Contents rows' links stay with them", withLinks == 8 + stored.filter { $0.page == 1 }.count, "\(withLinks)")
        ReferenceLinks.shared.remove(url: book.url, source: book.source)
        let afterRemove = await rowLinks(on: book, page: 1).count
        check("Remove Links leaves the Contents rows' links (they're the table of contents')", afterRemove == 8, "\(afterRemove)")

        // Two tabs of the file, and opening it again.
        let copy = reader.duplicate(book)
        check("another tab of the file shows it too", { copy.contents.loadMade(); return copy.contents.showsMade }())
        for tab in [copy, book] { if let index = reader.tabs.firstIndex(where: { $0 === tab }) { reader.closeTab(at: index) } }
        await pause(300)
        if let again = await open(bookURL, in: reader, title: "book") {
            again.contents.loadMade()
            check("opened again, it's back", shape(again.contents.root, in: again.document).count == 11)
            if let index = reader.tabs.firstIndex(where: { $0 === again }) { reader.closeTab(at: index) }
        }

        // A book with its own: chapters only, chapter 2 a page early, chapter 3 titled with junk.
        guard let owned = await open(ownURL, in: reader, title: "owned") else {
            print("ABORT  the second book didn't open"); failures += 1; finish(); return
        }
        let before = shape(owned.contents.root, in: owned.document)
        let merged = await makeContents(owned, in: reader)
        let after = shape(owned.contents.root, in: owned.document)
        check("merged: the correct entry kept, the wrong page and the junk title fixed, the rest added", {
            if case .made(let m)? = merged { return !m.whole && m.fixed == 2 && m.added == 8 } else { return false } }()
              && after.contains("1 Introduction@6") && after.contains("2 Methods@10") && after.contains("3 Results@13")
              && after.contains("·1.1 Motivation@7"), "\(after)")
        check("…and the note says what was done", panel.madeNote.stringValue == "Lookup added 8 entries and fixed 2 from the printed Contents, pp. ii–iii",
              panel.madeNote.stringValue)
        let ownedRows = await rowLinks(on: owned, page: 1)
        check("a Contents row the PDF links itself keeps its own link; the others get Lookup's", ownedRows.count == 7
              && !ownedRows.contains { $0.bounds.contains(NSPoint(x: 100, y: 644)) }, "\(ownedRows.count) of Lookup's on the page")
        MadeContents.shared.useOwn(true, url: owned.url, source: owned.source)
        await pause(200)
        check("Use the PDF's Own Table of Contents shows its own, untouched", shape(owned.contents.root, in: owned.document) == before
              && owned.contents.root === owned.contents.ownRoot, "\(shape(owned.contents.root, in: owned.document))")
        MadeContents.shared.useOwn(false, url: owned.url, source: owned.source)
        await pause(200)
        check("…and Lookup's again", shape(owned.contents.root, in: owned.document) == after)
        MadeContents.shared.remove(url: owned.url, source: owned.source)
        await pause(200)
        let leftRows = await rowLinks(on: owned, page: 1)
        check("Remove Table of Contents forgets Lookup's, its Contents rows' links too", owned.contents.root === owned.contents.ownRoot
              && owned.contents.made == nil && store.entry(for: owned.bookmarkKey) == nil && leftRows.isEmpty, "\(leftRows.count) left")

        // Without page labels, the words of some rows run together (as PDFKit reads a condensed font's titles).
        if let plain = env["CONTENTS_PLAIN_PDF"], let result = ContentsReading.read(URL(fileURLWithPath: plain)) {
            let titles = result.made.map(\.title)
            check("words run together are split by the book's own words", titles.contains("3 Results of the book")
                  && titles.contains("Part I Basics"), "\(titles)")
            let part = result.made.first { $0.title == "Part I Basics" }, intro = result.made.first { $0.title == "1 Introduction" }
            check("…so \"PartI\" is a Part again, its chapters under it", part?.level == 0 && intro?.level == 1,
                  "\(String(describing: part?.level)), \(String(describing: intro?.level))")
            let preface = result.made.first
            check("\"Preface page v\" without page labels: titled Preface, found on its page between the Contents and chapter 1",
                  preface?.title == "Preface" && preface?.page == 4 && preface?.found == true, "\(String(describing: preface))")
            check("every entry has a page", result.made.allSatisfy { $0.page != nil })
        } else {
            check("the plain book has a table of contents", false)
        }

        // The reading runs in a helper process (PDFKit stops the program on some pages): one made to stop when it comes
        // to page 6 (1.1 Motivation's) is started again without it, and the rest is made.
        if let plain = env["CONTENTS_PLAIN_PDF"] {
            ContentsHelper.stopsAtForChecks = 6
            let stopped = await Task.detached { ContentsHelper.read(URL(fileURLWithPath: plain), firstPage: nil) }.value
            ContentsHelper.stopsAtForChecks = nil
            if case .read(let result?, let skipped) = stopped {
                let motivation = result.made.first { $0.title == "1.1 Motivation" }
                check("a helper that stops on a page is started again without it, and the rest is made",
                      skipped == [6] && result.made.count == 11 && motivation?.page == 6 && motivation?.found == false
                      && result.made.first { $0.title == "2 Methods" }?.found == true,
                      "skipped \(skipped), \(result.made.map { "\($0.title)@\($0.page ?? -1)\($0.found ? "" : "?")" })")
            } else {
                check("a helper that stops on a page is started again without it, and the rest is made", false, "\(stopped)")
            }
            let failed = await Task.detached {
                ContentsHelper.read(URL(fileURLWithPath: plain), firstPage: nil, executable: URL(fileURLWithPath: "/nonexistent/helper"))
            }.value
            if case .failed = failed { check("a helper that can't start: the reading fails, Lookup goes on", true) }
            else { check("a helper that can't start: the reading fails, Lookup goes on", false, "\(failed)") }
        }

        // A document wider than most of its pages (a wide plate): going to an entry doesn't move sideways while its
        // spot is in view across (PDFKit put the heading's left edge at the view's left, the page under the panel).
        if let plain = env["CONTENTS_PLAIN_PDF"] {
            let wideURL = folder.appendingPathComponent("wide.pdf")
            try? manager.copyItem(at: URL(fileURLWithPath: plain), to: wideURL)
            if let tab = await open(wideURL, in: reader, title: "wide"), let view = tab.pdfView, let clip = view.clipView,
               let page = view.document?.page(at: 9) {
                view.autoScales = false
                view.scaleFactor = 0.5   // the usual pages fit across the window, the plate doesn't
                await pause(300)
                let wider = (view.documentView?.frame.width ?? 0) > clip.bounds.width + 50
                // Scroll across so page 10 is in the middle, then go to 2 Methods' heading on it (x 68).
                let pageFrame = view.convert(page.bounds(for: .cropBox), from: page)
                let middle = view.convert(NSPoint(x: pageFrame.midX, y: 0), to: view.documentView!).x
                clip.scroll(to: NSPoint(x: max(0, middle - clip.bounds.width / 2), y: clip.bounds.origin.y))
                await pause(200)
                let before = clip.bounds.origin.x
                view.goKeepingSideways(to: PDFDestination(page: page, at: NSPoint(x: 68, y: 670)))
                await pause(300)
                let kept = clip.bounds.origin.x
                view.go(to: PDFDestination(page: page, at: NSPoint(x: 68, y: 670)))
                await pause(300)
                let moved = clip.bounds.origin.x
                check("a table of contents entry doesn't move the page sideways (PDFKit's go would)",
                      wider && abs(kept - before) < 1 && abs(moved - before) > 20 && view.currentPage == page,
                      "document wider \(wider), x \(before) → \(kept) (PDFKit's own: \(moved))")
                // Zoomed in so the heading is off to the left, it's still scrolled to.
                view.scaleFactor = 1.5
                await pause(300)
                let pageNow = view.convert(page.bounds(for: .cropBox), from: page)
                let right = view.convert(NSPoint(x: pageNow.maxX, y: 0), to: view.documentView!).x
                clip.scroll(to: NSPoint(x: max(0, right - clip.bounds.width), y: clip.bounds.origin.y))
                await pause(200)
                view.goKeepingSideways(to: PDFDestination(page: page, at: NSPoint(x: 68, y: 670)))
                await pause(300)
                let spot = view.convert(NSPoint(x: 68, y: 670), from: page)
                check("…but zoomed in, a heading off to the side is scrolled to", spot.x >= view.bounds.minX - 1 && spot.x < view.bounds.midX,
                      "heading at x \(spot.x) in a view \(view.bounds.width) wide")
            } else {
                check("a table of contents entry doesn't move the page sideways (PDFKit's go would)", false, "no wide tab")
            }
        }

        // A paper with no printed Contents page: a table of contents from its headings; one with a table of contents of
        // its own is left alone.
        if let headingsPDF = env["HEADINGS_PDF"], let headingsOwnPDF = env["HEADINGS_OWN_PDF"] {
            let paperURL = folder.appendingPathComponent("paper.pdf"), paperOwnURL = folder.appendingPathComponent("paper-own.pdf")
            try? manager.copyItem(at: URL(fileURLWithPath: headingsPDF), to: paperURL)
            try? manager.copyItem(at: URL(fileURLWithPath: headingsOwnPDF), to: paperOwnURL)
            if let paper = await open(paperURL, in: reader, title: "paper") {
                let outcome = await makeContents(paper, in: reader)
                let tree = shape(paper.contents.root, in: paper.document)
                check("no printed Contents page: a table of contents from the headings (not the paper's title, nor its running heads)", {
                    if case .made(let made)? = outcome { return made.whole && made.fromHeadings == true } else { return false } }()
                      && tree == ["1 Introduction@1", "·1.1 Background@2", "2 Methods@3", "·2.1 Setup@3", "References@4"], "\(tree)")
                let setup = paper.contents.root?.child(at: 1)?.child(at: 0)
                check("…each entry going to its heading's line, the note and the message saying where it came from",
                      setup.flatMap { $0.target?.point.y }.map { $0 > 545 && $0 < 565 } == true
                      && panel.madeNote.stringValue == "Made by Lookup from the PDF’s headings"
                      && outcome.map { ReaderWindowController.message(for: $0, title: "paper").contains("from its headings") } == true,
                      "\(String(describing: setup?.target?.point)) · \(panel.madeNote.stringValue)")
                var linkedPaper = false
                reader.makeLinks(for: paper) { _ in linkedPaper = true }
                _ = await wait(10) { linkedPaper }
                let paperSections = (store.entry(for: paper.bookmarkKey).flatMap { store.links(of: $0) } ?? [])
                    .filter { $0.kind == .section }.map { $0.targetPage + 1 }
                check("…and \"Section 1.1\" links to its entry", paperSections == [2], "\(paperSections)")
                ReferenceLinks.shared.remove(url: paper.url, source: paper.source)
                MadeContents.shared.remove(url: paper.url, source: paper.source)
            } else {
                check("no printed Contents page: a table of contents from the headings", false, "the paper didn't open")
            }
            if let paperOwn = await open(paperOwnURL, in: reader, title: "paper-own") {
                let before = shape(paperOwn.contents.root, in: paperOwn.document)
                let outcome = await makeContents(paperOwn, in: reader)
                check("a PDF with a table of contents of its own and no printed Contents page is left alone (the owner's choice)",
                      outcome == .keptOwn && paperOwn.contents.made == nil && shape(paperOwn.contents.root, in: paperOwn.document) == before
                      && before == ["1 Introduction@1", "2 Methods@3"], "\(String(describing: outcome)) \(before)")
            }
        }

        // A scan without text.
        if let scanned = env["SCANNED_PDF"], let tab = await open(URL(fileURLWithPath: scanned), in: reader, title: "scanned") {
            var result: MadeContents.Outcome?
            reader.makeContents(for: tab) { result = $0 }
            await pause(200)
            if let sheet = reader.window?.attachedSheet { reader.window?.endSheet(sheet) }
            check("a scan without text gets none", result == .unreadable && tab.contents.made == nil)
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
let harness = MadeContentsHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
