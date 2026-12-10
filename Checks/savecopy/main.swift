import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for File ▸ Save a Copy…: the menu item, a plain copy of a PDF from a normal folder (the tab stays),
// and a PDF from a temporary folder (as a browser hands one over): both tabs of a split move to the kept copy at the
// same page, its bookmark and highlight go along, the session names the kept file, and a scanned book being read
// carries on and lands its text on the kept copy. The sheet itself isn't shown (a quiet window can't have one): the
// checks call what it calls. Launched with a.pdf; TOC_PDF and SCANNED_PDF are copied into a temporary folder here.
launchStart = CFAbsoluteTimeGetCurrent()
OCRHelper.runIfRequested()

@MainActor
final class SaveCopyHarness {
    var failures = 0, passes = 0, skips = 0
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
    func page(of view: ReaderView?) -> Int { view?.currentPage.flatMap { view?.document?.index(for: $0) } ?? -1 }
    func mode(_ url: URL) -> Int { (try? manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1 }

    func run() async {
        await pause(900)
        guard let reader, let plain = reader.tabs.first(where: { $0.title == "a" }), let out = env["HARNESS_OUT"],
              let tocPDF = env["TOC_PDF"], let scannedPDF = env["SCANNED_PDF"] else {
            print("ABORT  expected a window with a.pdf, HARNESS_OUT, TOC_PDF and SCANNED_PDF"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        // This test app's own stores (its own bundle id), emptied: a run before this one used the same paths.
        try? manager.removeItem(at: BookmarkStore.shared.fileURL); BookmarkStore.shared.reload()
        try? manager.removeItem(at: HighlightStore.shared.fileURL); HighlightStore.shared.reload()
        try? manager.removeItem(at: OCRStore.shared.folder); OCRStore.shared.reload()
        // PDFs as a browser hands them over: in a temporary folder, read-only, one with WebKit's prefix.
        let temporary = manager.temporaryDirectory.appendingPathComponent("WebKitPDFs-lookupcheck")
        try? manager.removeItem(at: temporary)
        try? manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        let paperURL = temporary.appendingPathComponent("Ab12Cd-paper.pdf"), bookURL = temporary.appendingPathComponent("book.pdf")
        try? manager.copyItem(at: URL(fileURLWithPath: tocPDF), to: paperURL)
        try? manager.copyItem(at: URL(fileURLWithPath: scannedPDF), to: bookURL)
        for url in [paperURL, bookURL] { try? manager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path) }
        let kept = URL(fileURLWithPath: out).appendingPathComponent("Kept")
        try? manager.removeItem(at: kept)
        try? manager.createDirectory(at: kept, withIntermediateDirectories: true)
        (NSApp.delegate as? AppDelegate)?.open([paperURL, bookURL], in: reader)
        guard await wait(5, { reader.tabs.count == 3 }), let paper = reader.tabs.first(where: { $0.url.lastPathComponent == "Ab12Cd-paper.pdf" }),
              let book = reader.tabs.first(where: { $0.title == "book" }) else {
            print("ABORT  the temporary PDFs didn't open: \(reader.tabs.map(\.title))"); failures += 1; finish(); return
        }

        // The menu item.
        let menuItems = items(#selector(ReaderWindowController.saveCopy(_:)))
        check("File ▸ Save a Copy…, ⇧⌘S", menuItems.count == 1 && menuItems[0].menu?.title == "File" && menuItems[0].title == "Save a Copy…"
              && menuItems[0].keyEquivalent == "S" && menuItems[0].keyEquivalentModifierMask == [.command, .shift],
              menuItems.map { "\($0.menu?.title ?? "?") \($0.title) \($0.keyEquivalent)" }.joined(separator: ", "))
        check("the sheet suggests the name without WebKit's prefix", SaveCopy.suggestedName(for: paper.url) == "paper.pdf")
        check("PDFs in the temporary folder count as temporary; a.pdf doesn't",
              SaveCopy.isTemporary(paper.url) && SaveCopy.isTemporary(book.url) && !SaveCopy.isTemporary(plain.url))

        // A PDF from a normal folder: a copy, and the tab stays on the original.
        let plainCopy = kept.appendingPathComponent("a copy.pdf")
        let plainBefore = plain.url
        reader.saveCopy(of: plain, to: plainCopy)
        check("a normal PDF: copied", manager.contentsEqual(atPath: plainCopy.path, andPath: plainBefore.path))
        check("…and its tab still reads the original", plain.url == plainBefore)
        check("the sheet refuses the PDF itself, and a PDF open in Lookup",
              SaveCopy.problem(saving: plain.url, to: plain.url) == .original
              && SaveCopy.problem(saving: paper.url, to: plainCopy) == nil
              && SaveCopy.problem(saving: paper.url, to: plain.url) == .openInLookup)

        // A PDF from the temporary folder, in both halves of a split, with a bookmark and a highlight.
        reader.selectTab(at: reader.tabs.firstIndex { $0 === paper }!)
        await pause(300)
        paper.pdfView?.go(to: paper.document.page(at: 6)!)
        await pause(200)
        let bookmarked = reader.addBookmarkHere()
        let oldKey = paper.bookmarkKey
        let line = PageRect(page: 4, CGRect(x: 72, y: 600, width: 200, height: 14))
        HighlightStore.shared.apply(HighlightChange(highlights: [Highlight(color: "yellow", pieces: [TextPiece(page: 4, location: 0, length: 5)],
                                                                           rects: [line], text: "words", note: "a note")]), for: oldKey)
        reader.openInSplit(paper)
        await pause(400)
        let halves = reader.tabs.filter { $0.url == paper.url }
        check("set up: a bookmark, a highlight, the PDF in both halves", bookmarked && halves.count == 2 && reader.splitPartner != nil
              && HighlightStore.shared.file(for: oldKey)?.highlights.count == 1)
        reader.selectTab(at: reader.tabs.firstIndex { $0 === paper }!)
        await pause(300)
        let spot = page(of: paper.pdfView)
        let keptPaper = kept.appendingPathComponent("paper.pdf")
        reader.saveCopy(of: paper, to: keptPaper)
        await pause(600)
        check("copied, as a file you can change", manager.contentsEqual(atPath: keptPaper.path, andPath: paperURL.path)
              && mode(keptPaper) == 0o644, String(mode(keptPaper), radix: 8))
        check("both halves read the kept copy, sharing one document", halves.allSatisfy { $0.url.path == keptPaper.path }
              && halves[0].document === halves[1].document && halves[0].source.documentURL?.path == keptPaper.path)
        check("…the tab is named after it", paper.title == "paper" && reader.window?.representedURL?.path == keptPaper.path,
              "\(paper.title), \(reader.window?.representedURL?.path ?? "-")")
        check("…at the same page", page(of: paper.pdfView) == spot && spot == 6, "page \(page(of: paper.pdfView) + 1), was \(spot + 1)")
        check("…still split", reader.splitPartner != nil && reader.tabs.count == 4)
        check("its bookmark went along", paper.bookmarks.count == 1 && BookmarkStore.shared.bookmarks(for: oldKey).isEmpty,
              "\(paper.bookmarks.count) here, \(BookmarkStore.shared.bookmarks(for: oldKey).count) left behind")
        check("its highlight went along", HighlightStore.shared.file(for: paper.bookmarkKey)?.highlights.first?.note == "a note"
              && HighlightStore.shared.file(for: oldKey) == nil)
        let marked = await wait(3) { paper.document.page(at: 4)?.marks?.highlights.isEmpty == false }
        check("…and shows on the kept copy's page", marked)
        check("Undo has nothing that would act on the old file", reader.window?.undoManager?.canUndo != true)
        check("the temporary file is left as it was", manager.contentsEqual(atPath: paperURL.path, andPath: tocPDF) && mode(paperURL) == 0o400)
        check("the session names the kept copy", reader.saved.tabs.filter { $0.path == keptPaper.path }.count == 2
              && !reader.saved.tabs.contains { $0.path == paperURL.path })
        check("it's a recent PDF", NSDocumentController.shared.recentDocumentURLs.contains { $0.path == keptPaper.path })
        check("saving onto the kept copy now: refused (it's open)", SaveCopy.problem(saving: plain.url, to: keptPaper) == .openInLookup)

        // A scanned book being read: the reading carries on and its text lands on the kept copy.
        reader.selectTab(at: reader.tabs.firstIndex { $0 === book }!)
        await pause(300)
        reader.toggleReading(book)
        // Saved as soon as the reading has started (its first page can take a while: the first use loads the
        // recognition model), so it's saved in the middle of reading.
        let started = OCRReader.shared.isReading(book.url)
        check("reading started", started)
        await pause(500)
        let keptBook = kept.appendingPathComponent("book.pdf")
        let midway = !book.isRecognized
        reader.saveCopy(of: book, to: keptBook)
        print("(saved \(midway ? "while reading, \(OCRReader.shared.progress(for: book.url)?.done ?? 0) pages read" : "after the reading had finished"))")
        check("the scanned book's tab reads the kept copy", book.url.path == keptBook.path, book.url.path)
        if midway {
            check("…and the reading goes on for it", OCRReader.shared.isReading(book.url) || book.isRecognized)
        }
        let done = await wait(90) { book.isRecognized }
        check("its text lands on the kept copy", done && book.document.isTextCopy && book.source.documentURL?.path == keptBook.path)
        let entry = OCRStore.shared.entry(for: book.bookmarkKey)
        check("…saved under the kept copy, finished", entry?.complete == true && entry?.path == keptBook.path, entry?.path ?? "none")
        reader.openFind(focus: false)
        reader.find?.setQuery("quick")
        let found = await wait(10) { reader.find?.bar.countLabel.stringValue == "1 of 1" }
        check("Find finds its words", found, reader.find?.bar.countLabel.stringValue ?? "-")
        reader.find?.close(restoreFocus: false)
        check("no reading helper left running", OCRReader.shared.current == nil)

        try? manager.removeItem(at: temporary)
        finish()
    }

    func finish() {
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = SaveCopyHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
