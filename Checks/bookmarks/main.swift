import AppKit
import PDFKit

// UI checks for bookmarks and ⌘; (quiet): ⌘D names and saves the spot (never twice), Go ▸ Bookmarks, next / previous,
// the contents panel's Bookmarks side (list, highlight, rename, delete, undo, the empty text), ⌘; over the contents
// and bookmarks (order, the entry being read picked first, matching, jumping, a PDF with neither), and bookmarks read
// back from the file. A quiet window is never key, so menu actions guarded by `isKey` are called through what they call.
let launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class BookmarksHarness {
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var panel: ContentsPanelView? { root?.contentsPanel }
    var overlay: TabSearchView? { root?.overlay }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var here: ReadingPosition? { view?.readingPosition }
    var page: Int { here?.page ?? -1 }
    var names: [String] { tab?.bookmarks.map(\.name) ?? [] }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func select(_ title: String) async {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
        await pause(250)
    }
    /// Scrolls so that (page, y) is at the top of the window.
    func scroll(to page: Int, y: Double) async {
        view?.go(to: ReadingPosition(page: page, x: 0, y: y, scale: nil), applyingScale: false)
        await pause(250)
    }
    func key(_ code: UInt16, _ character: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: reader?.window?.windowNumber ?? 0,
                         context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    }
    /// The bookmark list's rows as shown: name and page.
    var rows: [String] {
        guard let table = panel?.bookmarkTable else { return [] }
        return (0..<table.numberOfRows).map { row in
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ContentsCellView
            return "\(cell?.textField?.stringValue ?? "?") | \(cell?.pageLabel ?? "?")"
        }
    }
    /// ⌘;'s results as shown, as titles.
    var results: [String] {
        guard let overlay else { return [] }
        return overlay.results.map { overlay.listed[$0.index].title }
    }
    func search(_ text: String) {
        guard let overlay else { return }
        overlay.field.stringValue = text
        overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: overlay.field))
    }
    func goMenuTitles() -> [String] {
        NSApp.mainMenu?.items.first { $0.title == "Go" }?.submenu?.items.map(\.title) ?? []
    }

    func run() async {
        await pause(900)
        guard let reader, let window = reader.window, reader.tabs.count == 3 else {
            print("ABORT  expected one window with 3 tabs"); failures += 1; return
        }
        // Start with no bookmarks (this test app has its own file, under its own bundle id).
        let store = BookmarkStore.shared
        try? FileManager.default.removeItem(at: store.fileURL)
        store.reload()
        Preferences.tabBarAnimationDuration = 0
        window.setContentSize(NSSize(width: 1200, height: 800))
        await select("toc")
        guard let view else { check("a page view", false); return }

        // ⌘D: the spot at the top of the window, named after the contents entry there and the page.
        await scroll(to: 26, y: 780)
        check("⌘D adds a bookmark", reader.addBookmarkHere())
        check("…named after the contents entry and the page", names == ["Chapter 5 · p. 27"], "\(names)")
        check("…saved to Lookup's own file", FileManager.default.fileExists(atPath: store.fileURL.path)
              && store.fileURL.path.contains("local.lookup.test.bookmarks"), store.fileURL.path)
        check("⌘D at the same spot adds nothing", !reader.addBookmarkHere() && names.count == 1)
        await scroll(to: 28, y: 390)
        reader.addBookmarkHere()
        await scroll(to: 4, y: 700)
        reader.addBookmarkHere()
        check("listed in page order, each named after its entry", names == ["Chapter 1 · p. 5", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
        check("a bookmark doesn't keep the zoom", tab?.bookmarks.allSatisfy { $0.position.scale == nil } == true)

        // The Go menu.
        let go = goMenuTitles()
        check("Go menu: Search Contents and Bookmarks…, Add Bookmark, Bookmarks, Next / Previous Bookmark",
              ["Search Contents and Bookmarks…", "Add Bookmark", "Bookmarks", "Next Bookmark", "Previous Bookmark"].allSatisfy(go.contains), "\(go)")
        check("⌘D and ⌘; by default; next / previous have none", ShortcutStore.shared.shortcut(for: Commands.addBookmark)?.displayString == "⌘D"
              && ShortcutStore.shared.shortcut(for: Commands.searchContents)?.displayString == "⌘;"
              && ShortcutStore.shared.shortcut(for: Commands.nextBookmark) == nil && ShortcutStore.shared.shortcut(for: Commands.previousBookmark) == nil)
        if let submenu = NSApp.mainMenu?.items.first(where: { $0.title == "Go" })?.submenu?.items.first(where: { $0.title == "Bookmarks" })?.submenu {
            BookmarksMenu.shared.menuNeedsUpdate(submenu)
            check("Go ▸ Bookmarks lists them", submenu.items.map(\.title) == names
                  && submenu.items.allSatisfy { $0.action == #selector(ReaderWindowController.goToBookmark(_:)) }
                  && submenu.items.map(\.tag) == [0, 1, 2], "\(submenu.items.map(\.title))")
        } else { check("Go ▸ Bookmarks", false) }

        // Going to one is a jump ⌘[ undoes.
        await scroll(to: 50, y: 700)
        if let second = tab?.bookmarks[1] { reader.go(to: second) }
        await pause(250)
        check("going to a bookmark", page == 26 && abs((here?.y ?? 0) - 780) < 3, "\(String(describing: here))")
        reader.navigate(back: true)
        await pause(250)
        check("…⌘[ comes back", page == 50, "page \(page + 1)")

        // Next / previous, from the top of the PDF; a beep (no move) past the last.
        await scroll(to: 0, y: 792)
        var visited: [Int] = []
        for _ in 0..<4 { reader.stepBookmark(forward: true); await pause(200); visited.append(page) }
        check("Next Bookmark: each in turn, and stays at the last", visited == [4, 26, 28, 28], "\(visited)")
        reader.stepBookmark(forward: false)
        await pause(200)
        check("Previous Bookmark", page == 26, "page \(page + 1)")

        // The contents panel: Contents | Bookmarks.
        Preferences.contentsShown = true
        await pause(400)
        guard let panel else { check("the contents panel", false); return }
        check("the panel starts on Contents", panel.sideSwitch.selectedSegment == 0 && panel.bookmarkScroll.isHidden)
        panel.sideSwitch.selectedSegment = 1
        panel.sideSwitch.sendAction(panel.sideSwitch.action, to: panel.sideSwitch.target)
        await pause(200)
        check("switching to Bookmarks (remembered)", Preferences.contentsShowsBookmarks
              && UserDefaults.standard.bool(forKey: "contentsShowsBookmarks") && !panel.bookmarkScroll.isHidden, "\(panel.bookmarkScroll.isHidden)")
        check("…lists name and page, in page order", rows == ["Chapter 1 · p. 5 | 5", "Chapter 5 · p. 27 | 27", "Section C · p. 29 | 29"], "\(rows)")
        check("…the bookmark being read is highlighted", panel.bookmarkTable.selectedRow == 1, "row \(panel.bookmarkTable.selectedRow)")
        await scroll(to: 31, y: 500)
        check("…scrolling on moves the highlight", panel.bookmarkTable.selectedRow == 2, "row \(panel.bookmarkTable.selectedRow)")
        await scroll(to: 1, y: 500)
        check("…none above the first bookmark: nothing highlighted", panel.bookmarkTable.selectedRow == -1, "row \(panel.bookmarkTable.selectedRow)")

        // Renaming: Return saves, Esc leaves it, blank keeps the old name.
        func rename(_ row: Int, to text: String, with command: Selector) async {
            panel.beginRenaming(row)
            await pause(100)
            guard let cell = panel.bookmarkTable.view(atColumn: 0, row: row, makeIfNecessary: false) as? ContentsCellView,
                  let field = cell.textField, let editor = field.currentEditor() as? NSTextView else { check("renaming row \(row) starts editing", false); return }
            editor.string = text
            _ = panel.control(field, textView: editor, doCommandBy: command)
            await pause(150)
        }
        await rename(0, to: "My note", with: #selector(NSResponder.insertNewline(_:)))
        check("Return renames", names.first == "My note" && rows.first == "My note | 5", "\(names) \(rows)")
        await rename(0, to: "Junk", with: #selector(NSResponder.cancelOperation(_:)))
        check("Esc leaves the name as it was", names.first == "My note" && rows.first == "My note | 5", "\(rows)")
        await rename(0, to: "   ", with: #selector(NSResponder.insertNewline(_:)))
        check("a blank name keeps the old one", names.first == "My note" && rows.first == "My note | 5", "\(rows)")
        panel.bookmarkTable.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        panel.bookmarkTable.keyDown(with: key(36, "\r"))
        await pause(100)
        let editing = (panel.bookmarkTable.view(atColumn: 0, row: 1, makeIfNecessary: false) as? ContentsCellView)?.textField?.currentEditor()
        check("Return in the list starts renaming", editing != nil)
        if let field = (panel.bookmarkTable.view(atColumn: 0, row: 1, makeIfNecessary: false) as? ContentsCellView)?.textField,
           let editor = editing as? NSTextView {
            _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        }

        // Deleting (⌫) and Undo.
        panel.bookmarkTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        panel.bookmarkTable.keyDown(with: key(51, "\u{7f}"))
        await pause(200)
        check("⌫ deletes the selected bookmark", names == ["My note", "Chapter 5 · p. 27"] && rows.count == 2, "\(names)")
        window.undoManager?.undo()
        await pause(200)
        check("Undo puts it back", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"] && rows.count == 3, "\(names)")

        // A PDF without bookmarks: how to make one.
        await select("test-500")
        check("no bookmarks: says how to make one", !panel.bookmarkEmpty.isHidden && panel.bookmarkScroll.isHidden
              && panel.bookmarkEmpty.stringValue == "No bookmarks yet. Press ⌘D to mark this spot.", panel.bookmarkEmpty.stringValue)
        await scroll(to: 9, y: 700)
        reader.addBookmarkHere()
        await pause(150)
        check("no contents: named after the page", names == ["p. 10"] && rows == ["p. 10 | 10"] && panel.bookmarkEmpty.isHidden, "\(names)")
        panel.sideSwitch.selectedSegment = 0
        panel.sideSwitch.sendAction(panel.sideSwitch.action, to: panel.sideSwitch.target)
        await pause(150)
        check("back to Contents", !Preferences.contentsShowsBookmarks && panel.bookmarkScroll.isHidden && panel.bookmarkEmpty.isHidden)
        Preferences.contentsShown = false
        await pause(300)

        // ⌘; (with the panel closed): the bookmarks, then every contents entry in book order.
        await select("toc")
        await scroll(to: 27, y: 500)
        reader.openContentsSearch()
        await pause(200)
        guard let overlay else { check("⌘; opens the bar", false); return }
        let listed = overlay.listed
        check("⌘; lists the bookmarks, then the 23 contents entries", listed.prefix(3).allSatisfy { $0.kind == .bookmark }
              && listed.dropFirst(3).allSatisfy { $0.kind == .chapter } && listed.count == 26, "\(listed.count)")
        check("…in book order when nothing is typed", results.prefix(9) == ["My note", "Chapter 5 · p. 27", "Section C · p. 29", "Preface",
              "Part 1: A rather long part title that will need truncating in the panel", "Chapter 1", "Chapter 2",
              "Section A (heading low on the page)", "Section B"] && results.last == "Index with extra whitespace", "\(results.prefix(9))")
        let picked = overlay.highlightedRow >= 0 && overlay.highlightedRow < overlay.results.count
            ? listed[overlay.results[overlay.highlightedRow].index] : nil
        check("…the entry being read is picked", picked?.title == "Section A (heading low on the page)" && picked?.trailing == "27"
              && picked?.detail == "in Part 2: A rather long part title that will need truncating in the panel",
              "\(picked?.title ?? "none") \(picked?.trailing ?? "") \(picked?.detail ?? "")")
        check("…pages on the right; a chapter says nothing about where it is",
              listed[0].trailing == "5" && listed.first { $0.title == "Preface" }?.detail == "" && listed.first { $0.title == "Chapter 9" }?.trailing == "51")
        check("placeholder names the PDF", overlay.field.placeholderAttributedString?.string == "Search contents and bookmarks of “toc”"
              || overlay.field.placeholderString == "Search contents and bookmarks of “toc”", overlay.field.placeholderAttributedString?.string ?? "")

        search("ch 8")
        check("“ch 8” finds Chapter 8", results.first == "Chapter 8", "\(results.prefix(3))")
        search("note")
        check("a bookmark by its name", results.first == "My note", "\(results.prefix(3))")
        search("part 3 sec b")
        let partThree = overlay.results.first.map { listed[$0.index] }
        check("“part 3 sec b”: the Section B in Part 3", partThree?.title == "Section B" && partThree?.trailing == "47", "\(partThree?.trailing ?? "none")")

        // Choosing one jumps there (⌘[ comes back) and closes the bar.
        if let first = overlay.results.first { reader.chooseSearchResult(first.index) }
        await pause(300)
        check("choosing an entry goes there and closes the bar", page == 46 && root?.overlay == nil, "page \(page + 1)")
        reader.navigate(back: true)
        await pause(250)
        check("…⌘[ comes back", page == 27, "page \(page + 1)")
        reader.openContentsSearch()
        search("my note")
        if let first = overlay.results.first { reader.chooseSearchResult(first.index) }
        await pause(300)
        check("choosing a bookmark goes to it", page == 4 && abs((here?.y ?? 0) - 700) < 3, "\(String(describing: here))")
        reader.openContentsSearch()
        check("reopened with nothing typed", overlay.field.stringValue == "" && results.count == 26)
        overlay.onDismiss?()
        check("Esc closes it", root?.overlay == nil)

        // A PDF with neither.
        await select("a")
        reader.openContentsSearch()
        check("a PDF with neither says so", overlay.listed.isEmpty && overlay.emptyText == "This PDF has no table of contents or bookmarks.",
              overlay.emptyText)
        overlay.onDismiss?()

        // Read back from the file.
        store.reload()
        await select("toc")
        check("bookmarks are read back from the file", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
        await select("test-500")
        check("…each PDF its own", names == ["p. 10"], "\(names)")
        _ = view
        print("RESULT \(passes) passed, \(failures) failed, 0 skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = BookmarksHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
