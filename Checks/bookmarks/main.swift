import AppKit
import PDFKit
@testable import Lookup

// UI checks for bookmarks and ⌘; (quiet): ⌘D names and saves the spot (never twice), Go ▸ Bookmarks, next / previous,
// the contents panel's Bookmarks side (list, highlight, rename, delete, undo, the empty text), ⌘; over the contents
// and bookmarks (order, the entry being read picked first, matching, jumping, a PDF with neither), and bookmarks read
// back from the file. A quiet window is never key, so menu actions guarded by `isKey` are called through what they call.
launchStart = CFAbsoluteTimeGetCurrent()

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
    /// The contents entry titled `title`.
    func outline(_ title: String) -> PDFOutline? {
        func find(_ parent: PDFOutline) -> PDFOutline? {
            for i in 0..<parent.numberOfChildren {
                guard let child = parent.child(at: i) else { continue }
                if child.label == title { return child }
                if let found = find(child) { return found }
            }
            return nil
        }
        return tab?.contents.root.flatMap(find)
    }
    var firstResponderIsPage: Bool { reader?.window?.firstResponder === view }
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
        let folder = store.fileURL.deletingLastPathComponent()
        func setAside() -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix("bookmarks-unreadable-") }
        }
        setAside().forEach { try? FileManager.default.removeItem(at: $0) }
        store.reload()
        Preferences.tabBarAnimationDuration = 0
        window.setContentSize(NSSize(width: 1200, height: 800))
        await select("toc")
        guard let view else { check("a page view", false); return }

        // Right after jumping to a chapter's start (PDFKit stops a hair above it): named after that chapter.
        if let chapter = outline("Chapter 2")?.target {
            view.go(to: chapter)
            await pause(250)
            reader.addBookmarkHere()
            check("right after jumping to a chapter: named after it", names == ["Chapter 2 · p. 9"], "\(names) at \(String(describing: here))")
            tab?.bookmarks.forEach { store.delete($0.id, for: tab!.bookmarkKey) }
        } else { check("Chapter 2 in the contents", false) }

        // Two pages side by side, at any width: right after jumping to Chapter 2, the contents entry being read (the
        // panel's highlight, ⌘;'s pick, a bookmark's name) is Chapter 2, whether it starts on the left page (a heading
        // lower on that page doesn't count yet) or, with Cover Alone, on the right one.
        if let chapter = outline("Chapter 2")?.target, let tab {
            view.setPageLayout(.twoPagesContinuous)
            var wrong: [String] = []
            for coverAlone in [false, true] {
                view.setCoverAlone(coverAlone)
                for width in [1000.0, 1100, 1200, 1300, 1450] {
                    window.setContentSize(NSSize(width: width, height: 800))
                    await pause(200)
                    view.go(to: chapter)
                    await pause(200)
                    let read = tab.contents.index.entry(lines: view.readingLines)?.label ?? "none"
                    let name = here.map { tab.bookmarkName(at: $0, lines: view.readingLinesBelowTop) } ?? "none"
                    let spotPage = (here?.page ?? -1) + 1   // a name gives the page the bookmark opens at (the spread's left page)
                    if read != "Chapter 2" || name != "Chapter 2 · p. \(spotPage)" {
                        wrong.append("\(coverAlone ? "cover alone " : "")\(Int(width)): \(read) / \(name)")
                    }
                }
            }
            check("two pages, any width, with or without Cover Alone: the chapter just jumped to is the one being read",
                  wrong.isEmpty, wrong.joined(separator: "; "))
            view.setCoverAlone(false)
            window.setContentSize(NSSize(width: 1000, height: 800))
            await pause(200)
            view.go(to: chapter)
            await pause(200)
            reader.addBookmarkHere()
            check("…so a bookmark made there is named after its chapter", names == ["Chapter 2 · p. 9"], "\(names)")
            tab.bookmarks.forEach { store.delete($0.id, for: tab.bookmarkKey) }
            view.setPageLayout(.singlePageContinuous)
            window.setContentSize(NSSize(width: 1200, height: 800))
            await pause(250)
        }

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
        check("Go menu: Search Contents, Bookmarks and Highlights…, Add Bookmark, Bookmarks, Next / Previous Bookmark",
              ["Search Contents, Bookmarks and Highlights…", "Add Bookmark", "Bookmarks", "Next Bookmark", "Previous Bookmark"].allSatisfy(go.contains), "\(go)")
        check("⌘D and ⌘; by default; next / previous have none", ShortcutStore.shared.shortcut(for: Commands.addBookmark)?.displayString == "⌘D"
              && ShortcutStore.shared.shortcut(for: Commands.searchContents)?.displayString == "⌘;"
              && ShortcutStore.shared.shortcut(for: Commands.nextBookmark) == nil && ShortcutStore.shared.shortcut(for: Commands.previousBookmark) == nil)
        if let submenu = NSApp.mainMenu?.items.first(where: { $0.title == "Go" })?.submenu?.items.first(where: { $0.title == "Bookmarks" })?.submenu {
            BookmarksMenu.shared.menuNeedsUpdate(submenu)
            check("Go ▸ Bookmarks lists only the key window's (none here: it isn't key)", window.isKeyWindow
                  || submenu.items.map(\.title) == ["No Bookmarks"], "\(submenu.items.map(\.title))")
            BookmarksMenu.shared.reader = { [weak reader] in reader }
            BookmarksMenu.shared.menuNeedsUpdate(submenu)
            if let item = submenu.items.first {
                check("…its items are enabled only in the key window", reader.validateMenuItem(item) == window.isKeyWindow)
            }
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
        func side(_ segment: Int) async {
            panel.sideSwitch.selectedSegment = segment
            panel.sideSwitch.sendAction(panel.sideSwitch.action, to: panel.sideSwitch.target)
            await pause(150)
        }
        await side(0)
        await scroll(to: 31, y: 500)
        await side(1)
        check("…back on the Bookmarks side, the highlight is where you are now", panel.bookmarkTable.selectedRow == 2,
              "row \(panel.bookmarkTable.selectedRow)")
        await scroll(to: 1, y: 500)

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
        await rename(0, to: "  My note  ", with: #selector(NSResponder.insertNewline(_:)))
        check("spaces around the same name: the row shows it as saved", names.first == "My note" && rows.first == "My note | 5", "\(rows)")
        await rename(0, to: "\n", with: #selector(NSResponder.insertNewline(_:)))
        check("only a line break: the old name, shown as saved", names.first == "My note" && rows.first == "My note | 5", "\(rows)")
        panel.bookmarkTable.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        panel.bookmarkTable.keyDown(with: key(36, "\r"))
        await pause(100)
        let editing = (panel.bookmarkTable.view(atColumn: 0, row: 1, makeIfNecessary: false) as? ContentsCellView)?.textField?.currentEditor()
        check("Return in the list starts renaming", editing != nil)
        if let field = (panel.bookmarkTable.view(atColumn: 0, row: 1, makeIfNecessary: false) as? ContentsCellView)?.textField,
           let editor = editing as? NSTextView {
            _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        }

        // Tab ends a rename too: it saves, and the keys stay in the list.
        panel.beginRenaming(2)
        await pause(100)
        if let field = (panel.bookmarkTable.view(atColumn: 0, row: 2, makeIfNecessary: false) as? ContentsCellView)?.textField,
           let editor = field.currentEditor() as? NSTextView {
            editor.string = "Tabbed"
            editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
            await pause(200)
            check("Tab ends a rename: saved, and the keys stay in the list", names.last == "Tabbed"
                  && window.firstResponder === panel.bookmarkTable, "\(names) \(String(describing: window.firstResponder))")
            if let key = tab?.bookmarkKey, let tabbed = tab?.bookmarks.last { store.rename(tabbed.id, to: "Section C · p. 29", for: key) }
            await pause(150)
        } else { check("renaming row 2 starts editing", false) }

        // Deleting (⌫) and Undo.
        panel.bookmarkTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        panel.bookmarkTable.keyDown(with: key(51, "\u{7f}"))
        await pause(200)
        check("⌫ deletes the selected bookmark", names == ["My note", "Chapter 5 · p. 27"] && rows.count == 2, "\(names)")
        window.undoManager?.undo()
        await pause(200)
        check("Undo puts it back", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"] && rows.count == 3, "\(names)")
        window.undoManager?.redo()
        await pause(200)
        check("…Redo deletes it again", names == ["My note", "Chapter 5 · p. 27"], "\(names)")
        window.undoManager?.undo()
        await pause(200)

        // Undo after the same spot was marked again: the deleted one comes back, its name too, in place of the new one.
        if let note = tab?.bookmarks.first {
            panel.bookmarkTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            panel.bookmarkTable.keyDown(with: key(51, "\u{7f}"))
            await pause(150)
            reader.go(to: note)
            await pause(250)
            let marked = reader.addBookmarkHere()
            await pause(150)
            check("(the spot was marked again)", marked && names.first == "Chapter 1 · p. 5", "\(names)")
            window.undoManager?.undo()
            await pause(200)
            check("Undo after marking the spot again brings back the deleted one, name and all",
                  names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
            window.undoManager?.redo()
            await pause(200)
            check("…Redo then brings back the one that gave way", names == ["Chapter 1 · p. 5", "Chapter 5 · p. 27", "Section C · p. 29"],
                  "\(names)")
            window.undoManager?.undo()
            await pause(200)
            check("…and Undo again the deleted one", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
        }

        // The same with several deleted at once.
        if let note = tab?.bookmarks.first {
            panel.deleteBookmarks(IndexSet([0, 1]))
            await pause(150)
            reader.go(to: note)
            await pause(250)
            let marked = reader.addBookmarkHere()
            await pause(150)
            check("(the spot was marked again after deleting two)", marked && names.first == "Chapter 1 · p. 5", "\(names)")
            window.undoManager?.undo()
            await pause(200)
            check("Undo of deleting two brings them back, in place of the new one",
                  names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
            window.undoManager?.redo()
            await pause(200)
            check("…Redo then brings back the one that gave way", names == ["Chapter 1 · p. 5", "Section C · p. 29"], "\(names)")
            window.undoManager?.undo()
            await pause(200)
            check("…and Undo again the deleted two", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
        }

        // A rename carries on while bookmarks change (here ⌘D somewhere else), keeping what's typed.
        panel.beginRenaming(1)
        await pause(100)
        if let field = (panel.bookmarkTable.view(atColumn: 0, row: 1, makeIfNecessary: false) as? ContentsCellView)?.textField,
           let editor = field.currentEditor() as? NSTextView {
            editor.string = "Kept"
            await scroll(to: 50, y: 600)
            reader.addBookmarkHere()
            await pause(200)
            check("a rename carries on when a bookmark is added", field.currentEditor() === editor && editor.string == "Kept"
                  && names.count == 4)
            _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
            await pause(200)
            check("…and saves what was typed; the list then shows the new one too", names.contains("Kept") && rows.count == 4, "\(names) \(rows)")
            if let key = tab?.bookmarkKey, let kept = tab?.bookmarks.first(where: { $0.name == "Kept" }) {
                store.rename(kept.id, to: "Chapter 5 · p. 27", for: key)
                tab?.bookmarks.filter { $0.position.page == 50 }.forEach { store.delete($0.id, for: key) }
            }
            await pause(150)
        } else { check("renaming row 1 starts editing", false) }

        // Several rows chosen stay on the same bookmarks when the list reloads (here ⌘D adds one above them); deleting
        // them leaves none of the others chosen.
        func chosen() -> [String] {
            panel.bookmarkTable.selectedRowIndexes.compactMap { panel.bookmarks.indices.contains($0) ? panel.bookmarks[$0].name : nil }
        }
        let three = Set(tab?.bookmarks.map(\.id) ?? [])
        panel.bookmarkTable.selectRowIndexes(IndexSet([1, 2]), byExtendingSelection: false)
        await scroll(to: 2, y: 400)
        reader.addBookmarkHere()
        await pause(200)
        check("several chosen rows stay on their bookmarks when one is added above", names.count == 4
              && chosen() == ["Chapter 5 · p. 27", "Section C · p. 29"], "\(chosen()) of \(names)")
        panel.deleteBookmarks(panel.bookmarkTable.selectedRowIndexes)
        await pause(200)
        check("…deleting them leaves none of the others chosen", names.count == 2 && panel.bookmarkTable.selectedRowIndexes.count <= 1,
              "\(chosen()) of \(names)")
        window.undoManager?.undo()
        await pause(200)
        if let key = tab?.bookmarkKey { tab?.bookmarks.filter { !three.contains($0.id) }.forEach { store.delete($0.id, for: key) } }
        await pause(200)
        check("(back to the three bookmarks)", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")

        // ⌘; during a rename lists the bookmark as typed: the rename is saved before the list is made.
        await scroll(to: 1, y: 500)
        panel.beginRenaming(0)
        await pause(100)
        if let field = (panel.bookmarkTable.view(atColumn: 0, row: 0, makeIfNecessary: false) as? ContentsCellView)?.textField,
           let editor = field.currentEditor() as? NSTextView {
            editor.string = "Key estimate"
            reader.openContentsSearch()
            await pause(150)
            check("⌘; during a rename lists the new name", names.first == "Key estimate"
                  && overlay?.listed.contains { $0.title == "Key estimate" } == true, "\(names), \(overlay?.listed.prefix(3).map(\.title) ?? [])")
            overlay?.onDismiss?()
            await pause(150)
            if let key = tab?.bookmarkKey, let first = tab?.bookmarks.first { store.rename(first.id, to: "My note", for: key) }
            await pause(150)
        } else { check("renaming row 0 starts editing", false) }

        // Return on a chosen bookmark scrolled out of view: the list scrolls to it and the rename starts there.
        for page in 10..<58 where ![26, 28].contains(page) {
            view.go(to: ReadingPosition(page: page, x: 0, y: 300, scale: nil), applyingScale: false)
            await pause(40)
            reader.addBookmarkHere()
        }
        await pause(300)
        let last = panel.bookmarks.count - 1
        panel.bookmarkTable.scrollRowToVisible(0)
        await pause(100)
        let visibleRows = { panel.bookmarkTable.rows(in: panel.bookmarkTable.visibleRect) }
        let outOfViewAtFirst = !(visibleRows().location...(visibleRows().location + max(0, visibleRows().length - 1))).contains(last)
        panel.beginRenaming(last)
        await pause(150)
        let lastCell = panel.bookmarkTable.view(atColumn: 0, row: last, makeIfNecessary: false) as? ContentsCellView
        check("renaming a row scrolled out of view scrolls to it and starts typing there", outOfViewAtFirst
              && lastCell?.textField?.currentEditor() != nil && NSLocationInRange(last, visibleRows()),
              "\(panel.bookmarks.count) rows, out of view at first \(outOfViewAtFirst), visible \(visibleRows())")
        if let field = lastCell?.textField, let editor = field.currentEditor() as? NSTextView {
            _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        }
        if let key = tab?.bookmarkKey { tab?.bookmarks.filter { !three.contains($0.id) }.forEach { store.delete($0.id, for: key) } }
        await scroll(to: 1, y: 500)
        check("(back to the three bookmarks again)", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"] && rows.count == 3,
              "\(names)")

        // A click on the list while the panel slides away (it has stopped following the page by then): once it's
        // hidden, the keys still go back to the page.
        panel.stopTracking()
        window.makeFirstResponder(panel.bookmarkTable)
        panel.isHidden = true
        check("keys the list took while the panel slid away go back to the page", firstResponderIsPage,
              "\(String(describing: window.firstResponder))")
        panel.isHidden = false
        Preferences.contentsShown = false
        await pause(300)
        Preferences.contentsShown = true
        await pause(400)

        // A PDF without bookmarks: how to make one.
        await select("test-500")
        check("no bookmarks: says how to make one", !panel.bookmarkEmpty.isHidden && panel.bookmarkScroll.isHidden
              && panel.bookmarkEmpty.stringValue == "No bookmarks yet. Press ⌘D to mark this spot.", panel.bookmarkEmpty.stringValue)
        ShortcutStore.shared.set(Shortcut("b", [.command, .option]), for: Commands.addBookmark)
        await pause(100)
        check("…with the shortcut as it is now", panel.bookmarkEmpty.stringValue == "No bookmarks yet. Press ⌥⌘B to mark this spot.",
              panel.bookmarkEmpty.stringValue)
        ShortcutStore.shared.set(Shortcut("d", .command), for: Commands.addBookmark)
        await scroll(to: 9, y: 700)
        reader.addBookmarkHere()
        await pause(150)
        check("no contents: named after the page", names == ["p. 10"] && rows == ["p. 10 | 10"] && panel.bookmarkEmpty.isHidden, "\(names)")
        window.makeFirstResponder(panel.bookmarkTable)
        panel.sideSwitch.selectedSegment = 0
        panel.sideSwitch.sendAction(panel.sideSwitch.action, to: panel.sideSwitch.target)
        await pause(150)
        check("back to Contents", !Preferences.contentsShowsBookmarks && panel.bookmarkScroll.isHidden && panel.bookmarkEmpty.isHidden)
        check("…the keys the list had go back to the page", firstResponderIsPage, "\(String(describing: window.firstResponder))")

        // The Contents side never reads the bookmarks file; the Bookmarks side reads it when it shows.
        store.reload()
        await select("a")
        await select("test-500")
        check("the Contents side doesn't read the bookmarks file", !store.hasRead)
        panel.sideSwitch.selectedSegment = 1
        panel.sideSwitch.sendAction(panel.sideSwitch.action, to: panel.sideSwitch.target)
        await pause(150)
        check("…the Bookmarks side does", store.hasRead && rows == ["p. 10 | 10"], "\(rows)")

        // Closing the panel while the list has the keys: they go back to the page.
        window.makeFirstResponder(panel.bookmarkTable)
        Preferences.contentsShown = false
        await pause(300)
        check("closing the panel gives the list's keys back to the page", firstResponderIsPage, "\(String(describing: window.firstResponder))")
        Preferences.contentsShowsBookmarks = false

        // Next / Previous where going to a bookmark can't put it at the top: Single Page, the whole page shown.
        if let view = self.view, let document = view.document, let key = tab?.bookmarkKey {
            let extra = [(19, 600.0), (19, 300.0), (29, 500.0)].map {
                Bookmark(name: "x", position: ReadingPosition(page: $0.0, x: 0, y: $0.1, scale: nil))
            }
            extra.forEach { store.add($0, for: key) }
            view.setPageLayout(.singlePage)
            view.fitPage()
            await pause(250)
            view.go(to: document.page(at: 14)!)
            await pause(250)
            var walk: [Int] = []
            for _ in 0..<3 { reader.stepBookmark(forward: true); await pause(200); walk.append(page) }
            check("Single Page, whole page: Next doesn't get stuck on a bookmark it can't put at the top", walk == [19, 29, 29], "\(walk)")
            walk = []
            for _ in 0..<3 { reader.stepBookmark(forward: false); await pause(200); walk.append(page) }
            check("…nor does Previous", walk == [19, 9, 9], "\(walk)")
            view.setPageLayout(.singlePageContinuous)
            view.autoScales = true
            extra.forEach { store.delete($0.id, for: key) }
            await pause(250)

            // A page turned a quarter: its bookmarks in order as shown, and Next walks them.
            document.page(at: 40)?.rotation = 90
            view.layoutDocumentView()
            let lower = Bookmark(name: "lower", position: ReadingPosition(page: 40, x: 300, y: 0, scale: nil))
            let upper = Bookmark(name: "upper", position: ReadingPosition(page: 40, x: 100, y: 0, scale: nil))
            store.add(lower, for: key)
            store.add(upper, for: key)
            check("a turned page: its bookmarks top to bottom as shown", names == ["p. 10", "upper", "lower"], "\(names)")
            await scroll(to: 39, y: 700)
            var xs: [Double] = []
            for _ in 0..<2 { reader.stepBookmark(forward: true); await pause(200); xs.append(here?.page == 40 ? (here?.x ?? -1) : -1) }
            check("…Next goes down it", xs.count == 2 && abs(xs[0] - 100) < 3 && abs(xs[1] - 300) < 3, "\(xs)")
            [lower, upper].forEach { store.delete($0.id, for: key) }
            document.page(at: 40)?.rotation = 0
            view.layoutDocumentView()
            await pause(200)
        }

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
        check("placeholder names the PDF", overlay.field.placeholderAttributedString?.string == "Search contents, bookmarks and highlights of “toc”"
              || overlay.field.placeholderString == "Search contents, bookmarks and highlights of “toc”", overlay.field.placeholderAttributedString?.string ?? "")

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

        // Right after jumping to a chapter's start, ⌘; picks that chapter.
        if let chapter = outline("Chapter 8")?.target, let view = self.view {
            view.go(to: chapter)
            await pause(250)
            reader.openContentsSearch()
            let at = overlay.highlightedRow >= 0 && overlay.highlightedRow < overlay.results.count
                ? overlay.listed[overlay.results[overlay.highlightedRow].index].title : "none"
            check("right after jumping to a chapter, ⌘; picks it", at == "Chapter 8", at)
            overlay.onDismiss?()
        }

        // A PDF with neither.
        await select("a")
        reader.openContentsSearch()
        check("a PDF with neither says so", overlay.listed.isEmpty && overlay.emptyText == "This PDF has no table of contents, bookmarks or highlights.",
              overlay.emptyText)
        overlay.onDismiss?()

        // Read back from the file.
        store.reload()
        await select("toc")
        check("bookmarks are read back from the file", names == ["My note", "Chapter 5 · p. 27", "Section C · p. 29"], "\(names)")
        await select("test-500")
        check("…each PDF its own", names == ["p. 10"], "\(names)")

        // An unreadable file reads as no bookmarks and is set aside, not written over.
        try? Data("not json".utf8).write(to: store.fileURL)
        store.reload()
        check("an unreadable bookmarks file reads as none", names.isEmpty, "\(names)")
        let aside = setAside()
        check("…and is set aside as it was", aside.count == 1 && (try? String(contentsOf: aside[0], encoding: .utf8)) == "not json"
              && !FileManager.default.fileExists(atPath: store.fileURL.path), "\(aside.map(\.lastPathComponent))")
        aside.forEach { try? FileManager.default.removeItem(at: $0) }

        // The panel closed while showing a PDF whose tab then closes: it lets go of that PDF (it used to keep it, and its
        // pages, until the panel was shown again).
        await select("a")
        Preferences.contentsShown = true
        await pause(400)
        Preferences.contentsShown = false
        await pause(300)
        weak var closedDocument: PDFDocument?
        do {
            closedDocument = tab?.document
            if let index = reader.tabs.firstIndex(where: { $0.title == "a" }) { reader.closeTab(at: index) }
        }
        for _ in 0..<6 {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            await pause(200)
        }
        check("closing a tab the closed panel showed lets go of its PDF", closedDocument == nil)

        // The same through Close Other Tabs (a tab's right-click menu).
        await select("test-500")
        Preferences.contentsShown = true
        await pause(400)
        Preferences.contentsShown = false
        await pause(300)
        await select("toc")
        weak var otherDocument: PDFDocument?
        do {
            otherDocument = reader.tabs.first { $0.title == "test-500" }?.document
            if let strip = root?.tabStrip, let index = reader.tabs.firstIndex(where: { $0.title == "toc" }),
               let menu = reader.tabStrip(strip, menuForTabAt: index),
               let item = menu.items.firstIndex(where: { $0.title == "Close Other Tabs" }) {
                menu.performActionForItem(at: item)
            }
        }
        for _ in 0..<6 {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            await pause(200)
        }
        check("…and through Close Other Tabs", reader.tabs.map(\.title) == ["toc"] && otherDocument == nil, "\(reader.tabs.map(\.title))")

        // Closing the window during a rename keeps what was typed.
        await select("toc")
        if let tab, let view = self.view {
            await scroll(to: 12, y: 700)
            reader.addBookmarkHere()
            Preferences.contentsShowsBookmarks = true
            Preferences.contentsShown = true
            await pause(400)
            let key = tab.bookmarkKey
            panel.beginRenaming(0)
            await pause(100)
            if let field = (panel.bookmarkTable.view(atColumn: 0, row: 0, makeIfNecessary: false) as? ContentsCellView)?.textField,
               let editor = field.currentEditor() as? NSTextView {
                editor.string = "Typed before closing"
                window.close()
                await pause(300)
                store.reload()
                check("closing the window during a rename keeps what was typed",
                      store.bookmarks(for: key).map(\.name) == ["Typed before closing"], "\(store.bookmarks(for: key).map(\.name))")
            } else { check("renaming before closing starts editing", false) }
            _ = view
        }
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
