import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for renaming a PDF: File ▸ Rename… and a tab's Rename… (the sheet isn't shown: a quiet window
// can't have one; the checks call what it calls), then everything following the file: both tabs of a split, the
// window's title, its bookmark, a highlight made afterwards, a change of case only; renamed elsewhere (as Finder
// would), moved to a folder and the folder renamed (asked when Lookup comes to the front), moved to the Trash (the tabs
// stay), a PDF under /var/folders not taken for moved, the watches matching the open files, and ⇧⌘T finding a PDF
// renamed after its tab was closed. Launched with a.pdf; TOC_PDF is copied into a folder of its own here.
launchStart = CFAbsoluteTimeGetCurrent()
OCRHelper.runIfRequested()

@MainActor
final class RenameHarness {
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
    func names(in folder: URL) -> [String] { ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    func run() async {
        await pause(900)
        guard let reader, let out = env["HARNESS_OUT"], let tocPDF = env["TOC_PDF"] else {
            print("ABORT  expected a window, HARNESS_OUT and TOC_PDF"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        try? manager.removeItem(at: BookmarkStore.shared.fileURL); BookmarkStore.shared.reload()
        try? manager.removeItem(at: HighlightStore.shared.fileURL); HighlightStore.shared.reload()
        let folder = URL(fileURLWithPath: out).appendingPathComponent("files")
        try? manager.removeItem(at: folder)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookURL = folder.appendingPathComponent("book.pdf"), otherURL = folder.appendingPathComponent("other.pdf")
        try? manager.copyItem(at: URL(fileURLWithPath: tocPDF), to: bookURL)
        if let a = reader.tabs.first?.url { try? manager.copyItem(at: a, to: otherURL) }
        (NSApp.delegate as? AppDelegate)?.open([bookURL, otherURL], in: reader)
        guard await wait(5, { reader.tabs.count == 3 }), let book = reader.tabs.first(where: { $0.title == "book" }) else {
            print("ABORT  the PDFs didn't open: \(reader.tabs.map(\.title))"); failures += 1; finish(); return
        }

        // The menu items.
        let menuItems = items(#selector(ReaderWindowController.renameFile(_:)))
        check("File ▸ Rename…, no default shortcut", menuItems.count == 1 && menuItems[0].menu?.title == "File"
              && menuItems[0].title == "Rename…" && menuItems[0].keyEquivalent.isEmpty)
        let index = reader.tabs.firstIndex { $0 === book } ?? 0
        let tabMenu = reader.tabStrip(reader.readerView.tabStrip, menuForTabAt: index)
        check("a tab's right-click menu has Rename…", tabMenu?.items.contains {
            $0.title == "Rename…" && $0.action == #selector(ReaderWindowController.renameTabFromMenu(_:)) && $0.tag == index } == true,
              tabMenu?.items.map(\.title).joined(separator: ", ") ?? "none")

        // A bookmark before, and the same PDF in both halves of a split.
        reader.selectTab(at: index)
        await pause()
        if let document = book.document.page(at: 2) { book.pdfView?.go(to: document) }
        await pause(200)
        let marked = reader.addBookmarkHere()
        let copy = reader.duplicate(book)
        reader.restoreSplit(focused: book, partner: copy, focusedFirst: true)
        await pause(200)
        check("(a bookmark, and the PDF in both halves of a split)", marked && reader.splitPartner === copy && reader.selectedTab === book)

        // Names that can't be used: nothing happens.
        check("a name taken by another file is refused", !reader.rename(book, to: "other") && manager.fileExists(atPath: bookURL.path))
        check("an empty name is refused", !reader.rename(book, to: " "))

        // Renaming.
        weak var oldDocument = book.document
        let renamed = reader.rename(book, to: "Kinetic Theory")
        await pause(300)
        let newURL = folder.appendingPathComponent("Kinetic Theory.pdf")
        check("renamed on the disk", renamed && manager.fileExists(atPath: newURL.path) && !manager.fileExists(atPath: bookURL.path),
              names(in: folder).joined(separator: ", "))
        check("both halves' tabs follow", book.url.lastPathComponent == "Kinetic Theory.pdf" && copy.url.lastPathComponent == "Kinetic Theory.pdf"
              && book.title == "Kinetic Theory", "\(book.url.lastPathComponent) | \(copy.url.lastPathComponent)")
        check("…still split, at the same page", reader.splitPartner === copy && reader.selectedTab === book
              && (book.pdfView?.currentPage.flatMap { book.document.index(for: $0) } ?? -1) == 2)
        check("the window is called after the new name", reader.window?.title == "Kinetic Theory.pdf", reader.window?.title ?? "-")
        check("its bookmark went with it", book.bookmarks.count == 1, "\(book.bookmarks.map(\.name))")
        // A highlight made afterwards is saved under the new name (the PDF was opened again from there).
        if let page = book.document.page(at: 0), let view = book.pdfView,
           let selection = page.selection(for: NSRange(location: 0, length: min(12, (page.string ?? "").utf16.count))) {
            view.setCurrentSelection(selection, animate: false)
            let made = view.highlightSelection()
            let file = HighlightStore.shared.file(for: book.bookmarkKey)
            check("a highlight made afterwards is saved under the new name", made && file?.highlights.count == 1
                  && file?.path == newURL.path, file?.path ?? "none")
        } else {
            check("a highlight made afterwards is saved under the new name", false, "no text on page 1")
        }
        await pause(500)
        check("the PDF as opened before is let go (no second copy kept)", oldDocument == nil)
        check("the file's watch moved with it", FileWatcher.shared.watchedPaths.contains { FileRename.samePlace($0, newURL.path) },
              FileWatcher.shared.watchedPaths.joined(separator: ", "))

        // A change of case only.
        check("a change of case only", reader.rename(book, to: "KINETIC THEORY") && names(in: folder).contains("KINETIC THEORY.pdf")
              && book.url.lastPathComponent == "KINETIC THEORY.pdf", names(in: folder).joined(separator: ", "))

        // Renamed elsewhere, as Finder would: at once, before Lookup's own rename has settled (a second rename must
        // still find the file's watch).
        let finderURL = folder.appendingPathComponent("Finder Name.pdf")
        try? manager.moveItem(at: book.url, to: finderURL)
        let followed = await wait(3) { book.url.lastPathComponent == "Finder Name.pdf" && copy.url.lastPathComponent == "Finder Name.pdf" }
        check("renamed in Finder: the tabs follow", followed, book.url.lastPathComponent)
        check("…with the bookmark and the highlight", book.bookmarks.count == 1
              && HighlightStore.shared.file(for: book.bookmarkKey)?.highlights.count == 1)
        // Moved into a folder, then the folder renamed (which says nothing until Lookup comes to the front).
        let sub = folder.appendingPathComponent("sub")
        try? manager.createDirectory(at: sub, withIntermediateDirectories: true)
        try? manager.moveItem(at: book.url, to: sub.appendingPathComponent("Finder Name.pdf"))
        check("moved to another folder: followed", await wait(3) { book.url.deletingLastPathComponent().lastPathComponent == "sub" },
              book.url.path)
        let sub2 = folder.appendingPathComponent("sub renamed")
        try? manager.moveItem(at: sub, to: sub2)
        await pause(300)
        FileWatcher.shared.recheck()   // what Lookup coming to the front does
        check("its folder renamed: followed when Lookup comes to the front",
              await wait(3) { book.url.deletingLastPathComponent().lastPathComponent == "sub renamed" }, book.url.path)
        // Into the Trash and back: the tabs stay as they are.
        let before = book.url
        let trash = folder.appendingPathComponent(".Trash")
        try? manager.createDirectory(at: trash, withIntermediateDirectories: true)
        try? manager.moveItem(at: before, to: trash.appendingPathComponent(before.lastPathComponent))
        await pause(400)
        FileWatcher.shared.recheck()
        await pause(200)
        check("moved to the Trash: the tabs stay as they are", book.url == before, book.url.path)
        try? manager.moveItem(at: trash.appendingPathComponent(before.lastPathComponent), to: before)
        await pause(400)
        check("…and after Put Back too", book.url == before && manager.fileExists(atPath: before.path))

        // A PDF under /var/folders (as a browser's): never taken for moved ("/private/var" is the same place).
        let temporary = manager.temporaryDirectory.appendingPathComponent("lookup-rename-check")
        try? manager.removeItem(at: temporary)
        try? manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        let tempPDF = temporary.appendingPathComponent("browser.pdf")
        try? manager.copyItem(at: otherURL, to: tempPDF)
        (NSApp.delegate as? AppDelegate)?.open([tempPDF], in: reader)
        _ = await wait(3) { reader.tabs.contains { $0.title == "browser" } }
        FileWatcher.shared.updateNow()
        FileWatcher.shared.recheck()
        await pause(300)
        let browser = reader.tabs.first { $0.title == "browser" }
        check("a PDF under /var/folders isn't taken for moved", browser?.url.path.hasPrefix("/var/") == true
              || browser?.url.path == tempPDF.standardizedFileURL.path, browser?.url.path ?? "none")

        // One watch per open file, no more.
        FileWatcher.shared.updateNow()
        let open = Set(reader.tabs.map { $0.url.standardizedFileURL.path })
        check("the watches match the open files", Set(FileWatcher.shared.watchedPaths) == open,
              "\(FileWatcher.shared.watchedPaths) vs \(open.sorted())")

        // ⇧⌘T: a tab closed, its file renamed meanwhile (nothing watched it), then reopened.
        if let other = reader.tabs.firstIndex(where: { $0.title == "other" }) {
            reader.closeTab(at: other)
            await pause(200)
            FileWatcher.shared.updateNow()
            check("a closed tab's file is no longer watched", !FileWatcher.shared.watchedPaths.contains { $0.hasSuffix("/other.pdf") })
            try? manager.moveItem(at: otherURL, to: folder.appendingPathComponent("other renamed.pdf"))
            (NSApp.delegate as? AppDelegate)?.reopenClosedTab(nil)
            check("⇧⌘T finds it under its new name", await wait(3) { reader.tabs.contains { $0.title == "other renamed" } },
                  reader.tabs.map(\.title).joined(separator: ", "))
        } else {
            check("⇧⌘T finds it under its new name", false, "no tab named other")
        }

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
let harness = RenameHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
