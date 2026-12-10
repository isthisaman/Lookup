import AppKit
import PDFKit
@testable import Lookup

// UI checks for windows: Open in New Window (⌃W, and the page's and tab's right-click menus), Name Window…,
// Merge All Windows (⌃⇧W), Merge Window With, Search Windows (⌘L) and ⌘K across windows. The quiet part calls the
// code the menu items run (a quiet window can't be key); with HARNESS_QUIET=0 it also presses ⌘L, ⌃W and ⌃⇧W and
// fills the Merge Window With list.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class WindowsHarness {
    var failures = 0, passes = 0, skips = 0
    var focusLost = false
    let app = NSApp.delegate as! AppDelegate
    let extraPDF = ProcessInfo.processInfo.environment["EXTRA_PDF"] ?? ""

    /// The window in front (where new PDFs go).
    var front: ReaderWindowController? {
        NSApp.orderedWindows.compactMap { $0.windowController as? ReaderWindowController }.first { !$0.isClosed }
    }
    var windows: [ReaderWindowController] { app.readerControllers }
    func titles(_ reader: ReaderWindowController?) -> [String] { reader?.tabs.map(\.title) ?? [] }
    func tab(_ title: String, in reader: ReaderWindowController?) -> ReaderTab? { reader?.tabs.first { $0.title == title } }
    func root(_ reader: ReaderWindowController?) -> ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    func page(_ tab: ReaderTab?) -> Int { tab?.pdfView?.readingPosition?.page ?? -1 }
    /// The window a tab is in now.
    func window(of tab: ReaderTab?) -> ReaderWindowController? { windows.first { reader in reader.tabs.contains { $0 === tab } } }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if focusLost {
            focusLost = false
            skips += 1
            print("SKIP  \(name)  — app lost focus to another app"); fflush(stdout)
            return
        }
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64 = 150) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    func run() async {
        await pause(900)
        guard windows.count == 1, let main = windows.first, main.tabs.count == 6 else {
            print("ABORT  expected one window with 6 tabs, got \(windows.map { titles($0) })"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        print("tabs: \(titles(main))"); fflush(stdout)
        let closedBefore = RecentlyClosed.shared.items.count

        // The menus: ⌃W and ⌃⇧W, Name Window… and Merge Window With with no shortcut, nothing else on those keys.
        let windowMenu = NSApp.mainMenu?.items.first { $0.title == "Window" }?.submenu
        func item(_ title: String) -> NSMenuItem? { windowMenu?.items.first { $0.title == title } }
        check("Window ▸ Open in New Window is ⌃W", item("Open in New Window")?.keyEquivalent == "w"
              && item("Open in New Window")?.keyEquivalentModifierMask == .control)
        check("Window ▸ Merge All Windows is ⌃⇧W", item("Merge All Windows")?.keyEquivalent == "W"
              && item("Merge All Windows")?.keyEquivalentModifierMask == [.control, .shift])
        check("Name Window… has no shortcut", item("Name Window…") != nil && item("Name Window…")?.keyEquivalent == "")
        check("Merge Window With is a list with no shortcut", item("Merge Window With")?.submenu != nil
              && item("Merge Window With")?.keyEquivalent == ""
              && item("Merge Window With")?.submenu?.delegate === MergeWindowList.shared)
        let shortcuts = [Commands.openInNewWindow, Commands.mergeAllWindows].compactMap(\.defaultShortcut)
        check("no other menu item or command uses ⌃W or ⌃⇧W", shortcuts.count == 2
              && shortcuts.allSatisfy { shortcut in ShortcutStore.shared.builtInMenuTitle(using: shortcut) == nil
                  && Commands.all.filter { $0.defaultShortcut == shortcut }.count == 1 })
        check("listed in Settings ▸ Shortcuts under Windows", Commands.groups.contains { $0.title == "Windows"
              && $0.commands.map(\.id) == ["searchWindows", "openInNewWindow", "nameWindow", "mergeAllWindows"] })
        check("Window ▸ Search Windows… is ⌘L", item("Search Windows…")?.keyEquivalent == "l"
              && item("Search Windows…")?.keyEquivalentModifierMask == .command
              && ShortcutStore.shared.builtInMenuTitle(using: Shortcut("l", .command)) == nil
              && Commands.all.filter { $0.defaultShortcut == Shortcut("l", .command) }.count == 1)

        // Open in New Window: the tab goes as itself, at its page, with its history and find query.
        guard let c = tab("c", in: main), let cIndex = main.tabs.firstIndex(where: { $0 === c }) else { return }
        main.selectTab(at: cIndex)
        guard let view = c.pdfView, let page3 = view.document?.page(at: 3) else {
            print("ABORT  couldn't show tab c"); failures += 1; return
        }
        view.go(to: page3)
        await pause()
        c.history.recordJump(from: ReadingPosition(page: 0, x: 0, y: 0, scale: nil))
        c.findQuery = "lorem"
        let mainFrame = main.window?.frame ?? .zero
        main.moveToNewWindow(c)
        await pause(300)
        let cWindow = window(of: c)
        check("Open in New Window makes a second window", windows.count == 2 && cWindow != nil && cWindow !== main)
        check("the tab left the first window", titles(main) == ["a", "b", "d", "e", "f"], "\(titles(main))")
        check("the first window shows the next tab", main.selectedTab?.title == "d", main.selectedTab?.title ?? "-")
        check("the new window has just that tab, the same one", cWindow?.tabs.count == 1 && cWindow?.selectedTab === c)
        check("it's at the same page", page(c) == 3, "page \(page(c))")
        check("its history and find query came along", c.history.canGoBack && c.findQuery == "lorem")
        check("its page view is in the new window", c.pdfView != nil && c.pdfView?.window === cWindow?.window)
        check("the new window is named after its PDF", cWindow?.window?.title == "c.pdf", cWindow?.window?.title ?? "-")
        let cFrame = cWindow?.window?.frame ?? .zero
        check("placed a little below and right of the first", cFrame.minX > mainFrame.minX && cFrame.maxY < mainFrame.maxY
              && cFrame.size == mainFrame.size, "\(cFrame) from \(mainFrame)")
        check("moving isn't closing: nothing for ⇧⌘T", RecentlyClosed.shared.items.count == closedBefore)
        check("the new window is in front", front === cWindow)
        check("a window's only tab can't go to a new window",
              cWindow.map { $0.validateMenuItem(contextItem(in: $0, index: 0)) } == false
              && main.validateMenuItem(contextItem(in: main, index: 0)))
        cWindow?.moveToNewWindow(c)
        await pause()
        check("…and asking does nothing", windows.count == 2 && window(of: c) === cWindow)

        // New PDFs open in the window in front.
        if !extraPDF.isEmpty {
            app.open([URL(fileURLWithPath: extraPDF)])
            await pause(300)
            check("a new PDF opens in the window in front", titles(cWindow) == ["c", "extra"], "\(titles(cWindow))")
        }

        // The right-click menus: the page's (PDFKit's own, with ours on top) and a tab's.
        if let cWindow, let pdfView = cWindow.selectedTab?.pdfView, let windowNumber = cWindow.window?.windowNumber {
            let point = pdfView.convert(NSPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY), to: nil)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                           windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let first = pdfView.menu(for: event), again = pdfView.menu(for: event)
            check("the page's right-click menu starts with Open in Split View and Open in New Window",
                  first?.items.prefix(2).map(\.title) == ["Open in Split View", "Open in New Window"]
                  && first?.items.dropFirst(2).first?.isSeparatorItem == true, "\(first?.items.map(\.title) ?? [])")
            check("PDFKit's own items are still there, and ours only once", (first?.numberOfItems ?? 0) > 2
                  && first?.numberOfItems == again?.numberOfItems
                  && again?.items.filter { $0.title == "Open in New Window" }.count == 1)
            let extra = cWindow.selectedTab
            if let menu = first, let index = menu.items.firstIndex(where: { $0.title == "Open in New Window" }) {
                menu.performActionForItem(at: index)
                await pause(300)
                check("choosing it moves that PDF to a new window", windows.count == 3 && titles(cWindow) == ["c"]
                      && window(of: extra)?.tabs.count == 1 && window(of: extra) !== main)
            }
        }
        if let strip = root(main)?.tabStrip {
            let menu = main.tabStrip(strip, menuForTabAt: 0)
            check("a tab's right-click menu has Open in Split View, Open in New Window and Rename…", menu?.items.map(\.title)
                  == ["Close Tab", "Close Other Tabs", "", "Open in Split View", "Open in New Window", "Show in Finder", "Rename…"],
                  "\(menu?.items.map(\.title) ?? [])")
        }

        // A split: moving the other half's tab ends the split; moving the half you're in leaves the other half.
        guard let a = tab("a", in: main), let b = tab("b", in: main), let d = tab("d", in: main) else { return }
        main.selectTab(at: main.tabs.firstIndex { $0 === a }!)
        main.split(with: b)
        main.moveToNewWindow(b)
        await pause(200)
        check("moving the other half's tab ends the split", main.splitPartner == nil && main.selectedTab === a
              && window(of: b) !== main)
        main.split(with: d)
        main.moveToNewWindow(a)
        await pause(200)
        check("moving the half you're in: the other half fills the window", main.splitPartner == nil && main.selectedTab === d
              && window(of: a) !== main, "\(main.selectedTab?.title ?? "-")")
        print("windows: \(windows.map { titles($0) })"); fflush(stdout)

        // Names.
        guard let cWindow = window(of: c) else { return }
        cWindow.setName("  Physics ")
        check("a name is shown instead of the PDF's", cWindow.window?.title == "Physics" && cWindow.name == "Physics")
        check("and saved with the window", cWindow.saved.name == "Physics")
        check("Merge Window With lists it by name", cWindow.menuLabel == "Physics", cWindow.menuLabel)
        check("an unnamed window is listed by its PDF and its other tabs", main.menuLabel == "d.pdf + 2 tabs", main.menuLabel)
        cWindow.setName("")
        check("an empty name goes back to the PDF's", cWindow.window?.title == "c.pdf" && cWindow.name == nil
              && cWindow.saved.name == nil)
        cWindow.setName("Physics")

        // Merge Window With: that window's tabs come in after this window's own; it closes.
        let count = windows.count, mainTitles = titles(main), mainSelected = main.selectedTab
        main.merge([cWindow])
        await pause(300)
        check("merging one window brings its tabs in, at the end", titles(main) == mainTitles + ["c"], "\(titles(main))")
        check("that window closes", cWindow.isClosed && windows.count == count - 1)
        check("this window keeps the tab on screen", main.selectedTab === mainSelected)
        check("merged tabs wait to be shown (no page view yet)", c.pdfView == nil)
        check("merging isn't closing: nothing for ⇧⌘T", RecentlyClosed.shared.items.count == closedBefore)
        main.selectTab(at: main.tabs.firstIndex { $0 === c }!)
        await pause()
        check("a merged tab opens at its page, history and all", page(c) == 3 && c.history.canGoBack && c.findQuery == "lorem")

        await searchChecks(main)

        // Merge All Windows: everything comes in, front window first; this window keeps its name and split.
        main.setName("Desk")
        if let e = tab("e", in: main) { main.split(with: e) }
        let partner = main.splitPartner, current = main.selectedTab
        let others = main.otherReaders
        let expected = titles(main) + others.flatMap { titles($0) }
        main.merge(others)
        await pause(300)
        check("Merge All Windows leaves one window", windows.count == 1 && others.allSatisfy(\.isClosed))
        check("with every tab, front window's first", titles(main) == expected, "\(titles(main)) vs \(expected)")
        check("it keeps its name and its split", main.name == "Desk" && main.splitPartner === partner && main.selectedTab === current)
        check("nothing left to merge", main.otherReaders.isEmpty)

        // A named window comes back named with ⇧⌘T.
        main.window?.close()
        await pause(300)
        check("closing a named window remembers its name for ⇧⌘T",
              RecentlyClosed.shared.items.last.map { if case .window(let w) = $0 { return w.name == "Desk" } else { return false } } == true)
        app.reopenClosedTab(nil)
        await pause(400)
        check("⇧⌘T brings it back with its name", windows.count == 1 && windows.first?.name == "Desk"
              && windows.first?.window?.title == "Desk")

        if !QuietMode.isOn { await keyboardChecks() } else {
            skips += 1; print("SKIP  ⌃W, ⌃⇧W and the Merge Window With list: need focus")
        }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    // MARK: ⌘L (windows) and ⌘K across windows

    func child<T>(_ object: Any, _ name: String) -> T? {
        var mirror: Mirror? = Mirror(reflecting: object)
        while let m = mirror {
            if let value = m.children.first(where: { $0.label == name })?.value as? T { return value }
            mirror = m.superclassMirror
        }
        return nil
    }
    func type(_ text: String, in search: TabSearchView) {
        search.field.stringValue = text
        search.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search.field))
    }

    func searchChecks(_ main: ReaderWindowController) async {
        guard let search = root(main)?.overlay as? TabSearchView ?? { main.openSearch(forSplit: false); return root(main)?.overlay as? TabSearchView }(),
              let a = windows.compactMap({ tab("a", in: $0) }).first, let b = windows.compactMap({ tab("b", in: $0) }).first,
              let aWindow = window(of: a), let bWindow = window(of: b), aWindow !== main, bWindow !== main else {
            print("ABORT  search checks: expected tabs a and b in their own windows"); failures += 1; return
        }
        bWindow.setName("Physics")

        // The same bar, the same place: ⌘K's field and list, then ⌘L's.
        main.openSearch(forSplit: false)
        let fieldPanel: NSView? = child(search, "fieldPanel"), listPanel: NSView? = child(search, "listPanel")
        let tabsField = fieldPanel?.frame, tabsList = listPanel?.frame
        let candidates: () -> [TabSearchCandidate] = { [self] in child(search, "candidates") ?? [] }

        // ⌘K lists every window's tabs and says where the other windows' are.
        let tabCandidates = candidates()
        let everyTab = windows.flatMap { titles($0) }
        check("⌘K lists the tabs of every window", everyTab.allSatisfy { title in tabCandidates.contains { $0.kind == .tab && $0.title == title } },
              "\(tabCandidates.filter { $0.kind == .tab }.map(\.title))")
        let aRow = tabCandidates.first { $0.title == "a" }, bRow = tabCandidates.first { $0.title == "b" }
        let ownRows = tabCandidates.filter { candidate in candidate.kind == .tab && titles(main).contains(candidate.title) }
        check("a tab in a named window says which window", bRow?.detail?.hasSuffix(" · in Physics") == true
              && bRow?.detail?.hasPrefix(bRow?.folder ?? "-") == true, bRow?.detail ?? "-")
        check("a tab in an unnamed window names the PDF that window shows", aRow?.detail?.hasSuffix(" · in the a window") == true,
              aRow?.detail ?? "-")
        check("this window's tabs show just their folder", !ownRows.isEmpty && ownRows.allSatisfy { $0.detail == nil })
        if let index = tabCandidates.firstIndex(where: { $0.title == "a" }) {
            main.chooseSearchResult(index)
            await pause(200)
            check("choosing a tab in another window goes to that window, on that tab", front === aWindow && aWindow.selectedTab === a
                  && root(main)?.overlay == nil)
        }

        // ⌘L: the same bar listing windows.
        main.openWindowSearch()
        check("⌘L opens the bar, listing windows", root(main)?.overlay === search && main.searchMode == .windows
              && search.field.placeholderAttributedString?.string == "Search windows")
        check("⌘L's bar is exactly where ⌘K's is", fieldPanel?.frame == tabsField && listPanel?.frame.minX == tabsList?.minX
              && listPanel?.frame.width == tabsList?.width && listPanel?.frame.minY == tabsList?.minY,
              "\(fieldPanel?.frame ?? .zero) vs \(tabsField ?? .zero)")
        let windowRows = candidates()
        check("one row per window", windowRows.count == windows.count && windowRows.allSatisfy { $0.kind == .window })
        let mainRow = windowRows.first { $0.isCurrent }
        check("a row shows the window's name, or the PDF it shows", windowRows.contains { $0.title == "Physics" }
              && mainRow?.title == main.selectedTab?.title, "\(windowRows.map(\.title))")
        check("…and its tabs", mainRow?.detail == "\(main.tabs.count) tabs: " + titles(main).joined(separator: ", ")
              && windowRows.first { $0.title == "Physics" }?.detail == "1 tab: b", mainRow?.detail ?? "-")
        check("the window you're in comes last", search.results.last.map { windowRows[$0.index].isCurrent } == true)
        type("physics", in: search)
        check("typing a window's name finds it", search.results.first.map { windowRows[$0.index].title } == "Physics")
        type("extra", in: search)
        check("typing a PDF's name finds the window it's in", search.results.count == 1
              && search.results.first.map { windowRows[$0.index].detail } == "1 tab: extra")
        type("physics", in: search)
        if let first = search.results.first {
            main.chooseSearchResult(first.index)
            await pause(200)
            check("Return brings that window to the front", front === bWindow && root(main)?.overlay == nil)
        }
        main.openWindowSearch()
        if let current = windowRows.firstIndex(where: { $0.isCurrent }) {
            main.chooseSearchResult(current)
            check("choosing the window you're in just closes the bar", root(main)?.overlay == nil && front === bWindow)
        }
        bWindow.setName(nil)
    }

    /// A right-click menu item for the tab at `index`, as the page and tab menus make it.
    func contextItem(in reader: ReaderWindowController, index: Int) -> NSMenuItem {
        guard let strip = root(reader)?.tabStrip,
              let item = reader.tabStrip(strip, menuForTabAt: index)?.items.first(where: { $0.title == "Open in New Window" })
        else { return NSMenuItem() }
        return item
    }

    // MARK: Keyboard (focus runs only)

    var isKey: Bool { NSApp.isActive && front?.window?.isKeyWindow == true }

    func ensureFocus() async {
        for _ in 0..<20 where !isKey {
            NSApp.activate()
            front?.window?.makeKeyAndOrderFront(nil)
            await pause(100)
        }
        if !isKey { focusLost = true }
    }

    func press(_ code: CGKeyCode, _ flags: CGEventFlags = []) async {
        await ensureFocus()
        for down in [true, false] {
            let cg = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            cg.flags = flags
            NSApp.postEvent(NSEvent(cgEvent: cg)!, atStart: false)
        }
        await pause(100)
        if !flags.isEmpty {
            let release = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: front?.window?.windowNumber ?? 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 59)!
            NSApp.postEvent(release, atStart: false)
            await pause(40)
        }
        await pause(300)
    }

    func keyboardChecks() async {
        guard let reader = windows.first, reader.tabs.count > 2 else { return }
        let l: CGKeyCode = 37
        await press(l, .maskCommand)                       // ⌘L
        check("⌘L opens the window search", root(front)?.overlay != nil && front?.searchMode == .windows)
        await press(l, .maskCommand)
        check("⌘L again closes it", root(front)?.overlay == nil)
        let w: CGKeyCode = 13
        let moving = reader.selectedTab
        await press(w, .maskControl)                       // ⌃W
        check("⌃W moves the tab you're reading to a new window", windows.count == 2 && window(of: moving) !== reader
              && front === window(of: moving))
        let menu = NSMenu()
        await ensureFocus()
        MergeWindowList.shared.menuNeedsUpdate(menu)
        check("Merge Window With lists the other window", menu.items.map(\.title) == [reader.menuLabel], "\(menu.items.map(\.title))")
        await press(w, [.maskControl, .maskShift])          // ⌃⇧W
        check("⌃⇧W merges every window into the one in front", windows.count == 1 && windows.first === window(of: moving)
              && windows.first?.tabs.count ?? 0 > 2)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = WindowsHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
