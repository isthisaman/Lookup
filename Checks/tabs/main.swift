import AppKit
@testable import Lookup

// Test driver: compiled together with Sources/Lookup/*.swift (minus main.swift).
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class Harness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0
    var passes = 0
    var skipped = 0
    var focusLost = false

    var delegate: AppDelegate { NSApp.delegate as! AppDelegate }
    var readers: [ReaderWindowController] {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.filter { $0.window?.isVisible == true }
    }
    var reader: ReaderWindowController? { readers.first }
    var selected: Int { reader?.selectedIndex ?? -99 }
    var titles: [String] { reader?.tabs.map(\.title) ?? [] }
    var selectedTitle: String { reader?.selectedTab?.title ?? "-" }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if focusLost {   // a key press went nowhere because another app took focus: not a real result
            focusLost = false
            skipped += 1
            print("SKIP  \(name)  — app lost focus to another app")
            return
        }
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
        fflush(stdout)
    }

    func pause(_ ms: UInt64 = 150) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    /// Queues a real-looking key press (down + up) in the app's event queue, like the keyboard would.
    /// `holding: true` leaves the modifiers "held" (no flagsChanged release is sent).
    func press(_ code: CGKeyCode, _ flags: CGEventFlags = [], holding: Bool = false) async {
        for _ in 0..<20 where !(NSApp.isActive && NSApp.keyWindow != nil) {
            NSApp.activate()
            await pause(100)
        }
        if !(NSApp.isActive && NSApp.keyWindow != nil) { focusLost = true }
        for down in [true, false] {
            let cg = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            cg.flags = flags
            NSApp.postEvent(NSEvent(cgEvent: cg)!, atStart: false)
        }
        await pause(60)
        if !flags.isEmpty && !holding { await releaseModifiers() }
    }

    /// Queues a flagsChanged event with no modifiers held (the user let go of ⌃/⌘/⌥/⇧).
    func releaseModifiers() async {
        let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil,
                                     characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 59)!
        NSApp.postEvent(event, atStart: false)
        await pause(60)
    }

    func snapshot(_ view: NSView?, _ name: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let path = "\(outDir)/\(name).png"
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("SNAP  \(path)")
    }

    /// Asks run.sh's helper to measure this process's memory footprint.
    func memory(_ n: Int) async -> String {
        try? "\(getpid())".write(toFile: "\(outDir)/mem-ready-\(n)", atomically: true, encoding: .utf8)
        for _ in 0..<60 {
            if let s = try? String(contentsOfFile: "\(outDir)/mem-result-\(n)", encoding: .utf8), !s.isEmpty {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            await pause(100)
        }
        return "n/a"
    }

    func allSubviews(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    func run() async {
        await pause(500)
        for _ in 0..<40 where !(NSApp.isActive && NSApp.keyWindow != nil) {
            NSApp.activate()
            reader?.window?.makeKeyAndOrderFront(nil)
            await pause(100)
        }
        guard NSApp.isActive, NSApp.keyWindow != nil else {
            print("ABORT  harness could not become the active app (another app has focus)")
            failures += 1
            return
        }

        // Slides are checked by the animation harness; here layout must land at once.
        Preferences.tabBarAnimationDuration = 0
        await pause(400)
        print("MEM baseline, 3 tabs opened, 1 shown: \(await memory(0))")

        // --- Window and opening
        let window = reader?.window
        check("one reader window, three tabs, last selected", readers.count == 1 && titles == ["a", "b", "c"] && selected == 2,
              "\(readers.count) \(titles) \(selected)")
        check("window title/represented file follow tab", window?.title == "c.pdf" && window?.representedURL?.lastPathComponent == "c.pdf")
        check("native window tabbing off", window?.tabbingMode == .disallowed && !NSWindow.allowsAutomaticWindowTabbing)
        check("transparent titlebar, hidden title, dark", window?.titlebarAppearsTransparent == true
              && window?.titleVisibility == .hidden && window?.appearance?.name == .darkAqua
              && window?.styleMask.contains(.fullSizeContentView) == true)
        check("page background is black", reader?.selectedTab?.pdfView?.backgroundColor == Theme.content)

        // --- In-list next/previous: ⌥⌘↓ / ⌥⌘↑
        let allReaders = NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }
        print("DIAG before keys: active=\(NSApp.isActive) keyWindow=\(NSApp.keyWindow.map { "\(type(of: $0)) '\($0.title)'" } ?? "nil") "
              + "reader key=\(reader?.window?.isKeyWindow == true) main=\(reader?.window?.isMainWindow == true) "
              + "reader windows=\(allReaders.count) visible=\(readers.count) "
              + "first responder=\(String(describing: reader?.window?.firstResponder.map { type(of: $0) }))")
        await press(125, [.maskCommand, .maskAlternate]); check("⌥⌘↓ wraps to first tab", selected == 0, "\(selected)")
        print("DIAG after ⌥⌘↓: keyWindow=\(NSApp.keyWindow.map { "\(type(of: $0)) '\($0.title)'" } ?? "nil") "
              + "reader key=\(reader?.window?.isKeyWindow == true) menu enabled=\(NSApp.mainMenu?.item(withTitle: "Window")?.submenu?.items.first { $0.action == #selector(ReaderWindowController.selectNextTab(_:)) }?.isEnabled == true)")
        await press(125, [.maskCommand, .maskAlternate]); check("⌥⌘↓ next tab", selected == 1, "\(selected)")
        await press(126, [.maskCommand, .maskAlternate]); check("⌥⌘↑ previous tab", selected == 0, "\(selected)")
        await press(126, [.maskCommand, .maskAlternate]); check("⌥⌘↑ wraps to last tab", selected == 2, "\(selected)")
        // Visited: c, a, b, a, c  → most recent first: c, a, b

        // --- ⌃⇥: a quick tap goes to the previous tab; holding ⌃ walks down the sidebar (a, b, c)
        await press(48, .maskControl)
        check("quick ⌃⇥ goes to previously active tab", selectedTitle == "a", selectedTitle)
        await press(48, .maskControl)
        check("quick ⌃⇥ again toggles back", selectedTitle == "c", selectedTitle)
        await press(48, .maskControl, holding: true)
        check("hold ⌃, ⇥: nothing changes for a moment", selectedTitle == "c", selectedTitle)
        await pause(400)
        check("still holding: the next tab down the sidebar (wraps to a)", selectedTitle == "a", selectedTitle)
        await press(48, .maskControl, holding: true)
        check("⇥ again: one more down (b)", selectedTitle == "b", selectedTitle)
        await press(48, [.maskControl, .maskShift], holding: true)
        check("⌃⇧⇥ while holding: one up (a)", selectedTitle == "a", selectedTitle)
        await press(48, [.maskControl, .maskShift], holding: true)
        check("up past the top wraps to the last (c)", selectedTitle == "c", selectedTitle)
        await press(48, .maskControl, holding: true)
        await releaseModifiers()
        check("let go: stays where the walk is (a)", selectedTitle == "a", selectedTitle)
        await press(48, .maskControl)
        check("after the walk, quick ⌃⇥ goes back to the previous tab (c)", selectedTitle == "c", selectedTitle)
        await press(48, .maskControl, holding: true)
        await press(48, .maskControl, holding: true)
        check("⇥⇥ quickly while holding: two tabs down (from c: b)", selectedTitle == "b", selectedTitle)
        await releaseModifiers()
        await press(48, [.maskControl, .maskShift])
        check("quick ⌃⇧⇥ also goes to the previous tab (c)", selectedTitle == "c", selectedTitle)
        reader?.switchToRecentTab(nil)   // like choosing it from the menu: at once
        check("menu Switch to Recent Tab goes to the previous tab (b)", selectedTitle == "b", selectedTitle)
        reader?.switchToRecentTab(nil)
        check("…and again toggles back (c)", selectedTitle == "c", selectedTitle)

        // --- Quick tap off (Settings): every ⌃⇥ goes straight down the sidebar, no waiting.
        Preferences.quickTapGoesBack = false
        await press(48, .maskControl)
        check("quick tap off: ⌃⇥ goes down the sidebar at once (c → a, wrapping)", selectedTitle == "a", selectedTitle)
        await press(48, .maskControl)
        check("…and again (b)", selectedTitle == "b", selectedTitle)
        await press(48, [.maskControl, .maskShift])
        check("…⌃⇧⇥ goes up (a)", selectedTitle == "a", selectedTitle)
        await press(48, .maskControl, holding: true)
        check("…holding: goes down at once, no waiting (b)", selectedTitle == "b", selectedTitle)
        await press(48, .maskControl, holding: true)
        check("…tapping again while holding (c)", selectedTitle == "c", selectedTitle)
        await releaseModifiers()
        check("…let go: stays (c)", selectedTitle == "c", selectedTitle)
        reader?.switchToRecentTab(nil)
        check("…the menu item cycles too (a)", selectedTitle == "a", selectedTitle)
        if let item = NSApp.mainMenu.flatMap({ menu in
            menu.items.compactMap(\.submenu).flatMap(\.items).first { $0.action == #selector(ReaderWindowController.switchToRecentTab(_:)) }
        }) {
            _ = reader?.validateMenuItem(item)
            check("…and is called Cycle to Next Tab", item.title == "Cycle to Next Tab", item.title)
            Preferences.quickTapGoesBack = true
            _ = reader?.validateMenuItem(item)
            check("back on: Switch to Recent Tab", item.title == "Switch to Recent Tab", item.title)
        }
        Preferences.quickTapGoesBack = true

        // --- A longer quick-tap time (Settings): 800 ms.
        Preferences.quickTapMilliseconds = 800
        await press(48, .maskControl, holding: true)        // on a; used c just before
        await pause(400)
        check("800 ms: still waiting at 400 ms", selectedTitle == "a", selectedTitle)
        await pause(600)
        check("800 ms: walks down the sidebar once the time is up (b)", selectedTitle == "b", selectedTitle)
        await releaseModifiers()
        await press(48, .maskControl)
        check("800 ms: a quick tap still goes to the last active tab (a)", selectedTitle == "a", selectedTitle)
        Preferences.quickTapMilliseconds = 200

        // --- Go to tab N
        await press(18, .maskCommand); check("⌘1 first tab", selected == 0, "\(selected)")
        await press(19, .maskCommand); check("⌘2 second tab", selected == 1, "\(selected)")
        await press(25, .maskCommand); check("⌘9 last tab", selected == 2, "\(selected)")
        await press(23, .maskCommand); check("⌘5 with 3 tabs does nothing", selected == 2, "\(selected)")
        check("PDF has focus after switching", window?.firstResponder === reader?.selectedTab?.pdfView)

        // --- Layout
        let content = window?.contentView
        let titlebar = (content?.bounds.height ?? 0) - (window?.contentLayoutRect.height ?? 0)
        let pdfFrame = { self.reader?.selectedTab?.pdfView?.frame ?? .zero }
        check("titlebar overlaps content (full-size content view)", titlebar > 20, "\(titlebar)")
        check("side: PDF right of sidebar, below titlebar", pdfFrame().minX >= 140 && pdfFrame().minY == titlebar, "\(pdfFrame())")
        let openRow = allSubviews(of: content).compactMap { $0 as? TabItemView }.first { $0.style == .openButton }
        check("'+ Open PDF…' row sits below the tabs", (openRow?.frame.minY ?? 0) > 3 * 28, "\(openRow?.frame ?? .zero)")
        snapshot(content, "1-side")

        let viewMenu = NSApp.mainMenu?.item(withTitle: "View")?.submenu
        viewMenu?.update()
        check("View menu: 'Hide Sidebar'", viewMenu?.item(at: 1)?.title == "Hide Sidebar", viewMenu?.item(at: 1)?.title ?? "nil")

        await press(17, [.maskCommand, .maskAlternate])    // ⌥⌘T
        check("⌥⌘T moves tabs to top", Preferences.tabPosition == .top)
        check("top: PDF below titlebar + 36pt bar, full width",
              pdfFrame().minY == titlebar + 37 && pdfFrame().minX == 0 && pdfFrame().width == content?.bounds.width, "\(pdfFrame())")
        viewMenu?.update()
        check("View menu in top mode: 'Hide Tab Bar'", viewMenu?.item(at: 1)?.title == "Hide Tab Bar", viewMenu?.item(at: 1)?.title ?? "nil")
        snapshot(content, "2-top")

        await press(1, [.maskCommand, .maskControl])       // ⌃⌘S
        let fullBelowTitlebar = NSRect(x: 0, y: titlebar, width: content?.bounds.width ?? 0, height: (content?.bounds.height ?? 0) - titlebar)
        check("⌃⌘S hides the bar", Preferences.tabsHidden && pdfFrame() == fullBelowTitlebar, "\(pdfFrame())")
        await press(17, [.maskCommand, .maskAlternate])    // ⌥⌘T while hidden → side, shown
        check("⌥⌘T while hidden shows tabs on side", Preferences.tabPosition == .side && !Preferences.tabsHidden)
        await press(1, [.maskCommand, .maskControl])
        snapshot(content, "3-hidden")
        await press(1, [.maskCommand, .maskControl])
        check("⌃⌘S twice restores the sidebar", !Preferences.tabsHidden && pdfFrame().minX >= 140)

        // --- Re-open / close
        delegate.open([URL(fileURLWithPath: "\(outDir)/a.pdf")])
        check("re-open selects existing tab, no duplicate", selectedTitle == "a" && titles.count == 3, "\(selectedTitle) \(titles)")
        await press(25, .maskCommand)          // ⌘9 → c
        await press(13, .maskCommand)          // ⌘W
        check("⌘W closes selected tab", titles == ["a", "b"] && selected == 1, "\(titles) sel \(selected)")
        await press(48, .maskControl)
        check("⌃⇥ after closing skips the closed tab", selectedTitle == "a", selectedTitle)
        reader?.closeTab(at: 0)
        check("closing tab keeps a valid selection", titles == ["b"] && selected == 0, "\(titles) sel \(selected)")
        delegate.open([URL(fileURLWithPath: "\(outDir)/a.pdf"), URL(fileURLWithPath: "\(outDir)/c.pdf")])
        check("opening more files adds tabs to the same window", titles == ["b", "a", "c"] && readers.count == 1, "\(titles)")

        // --- Custom shortcuts
        let store = ShortcutStore.shared
        let shiftCmdBracket = Shortcut("}", [.command, .shift])
        store.set(shiftCmdBracket, for: Commands.nextTab)
        reader?.selectTab(at: 0)
        await press(30, [.maskCommand, .maskShift])   // ⇧⌘]
        check("custom ⇧⌘] now shows next tab", selected == 1, "\(selected)")
        await press(125, [.maskCommand, .maskAlternate])
        check("old ⌥⌘↓ no longer switches", selected == 1, "\(selected)")
        let nextItem = NSApp.mainMenu?.item(withTitle: "Window")?.submenu?.item(withTitle: "Show Next Tab")
        check("menu item shows new key equivalent", nextItem?.keyEquivalent == "}" && nextItem?.keyEquivalentModifierMask == [.command, .shift])
        let displaced = store.set(shiftCmdBracket, for: Commands.previousTab)
        check("conflict moves shortcut and reports the loser", displaced?.id == "nextTab"
              && store.shortcut(for: Commands.nextTab) == nil && store.shortcut(for: Commands.previousTab) == shiftCmdBracket)
        check("built-in conflicts detected (⌘Q, ⌘,)", store.builtInMenuTitle(using: Shortcut("q", .command)) == "Quit Lookup"
              && store.builtInMenuTitle(using: Shortcut(",", .command)) == "Settings…")
        check("no false built-in conflict for ⌥⌘N", store.builtInMenuTitle(using: Shortcut("n", [.command, .option])) == nil)

        // Rebinding recent-tab to ⌥J : now ⌥ is the key to hold. Tabs here: b, a, c.
        store.set(Shortcut("j", .option), for: Commands.recentTab)
        reader?.selectTab(at: 0); reader?.selectTab(at: 1)          // on a; used b just before
        await press(38, .maskAlternate)                              // a quick ⌥J
        check("rebound recent-tab (⌥J): a quick tap goes to the previous tab (b)", selectedTitle == "b", selectedTitle)
        await press(38, .maskAlternate, holding: true)              // holding ⌥ this time
        await pause(400)
        check("…holding ⌥: down the sidebar from b (a)", selectedTitle == "a", selectedTitle)
        await press(38, .maskAlternate, holding: true)
        check("…tapping again while holding ⌥: one more down (c)", selectedTitle == "c", selectedTitle)
        await releaseModifiers()
        store.restoreDefaults()
        reader?.selectTab(at: 0)
        await press(125, [.maskCommand, .maskAlternate])
        check("restore defaults brings back ⌥⌘↓", selected == 1, "\(selected)")

        // --- Review fixes
        // About panel in front: ⌘W must close About, not a tab; ⌘1 must not switch tabs behind it.
        reader?.selectTab(at: 2)
        let tabsBeforeAbout = titles
        NSApp.orderFrontStandardAboutPanel(nil)
        await pause(300)
        func windows(_ label: String) {
            let list = NSApp.windows.map { "\(type(of: $0))[vis=\($0.isVisible) key=\($0.isKeyWindow) main=\($0.isMainWindow)]" }
            print("DIAG \(label): active=\(NSApp.isActive) key=\(String(describing: NSApp.keyWindow.map { type(of: $0) })) windows=\(list)")
        }
        let about = NSApp.windows.first { $0 is NSPanel && $0.isVisible && !($0.windowController is ReaderWindowController) }
        check("About panel is key, reader is main", about != nil && !(about?.windowController is ReaderWindowController)
              && NSApp.mainWindow?.windowController is ReaderWindowController)
        await press(18, .maskCommand)    // ⌘1
        check("⌘1 with About in front leaves the tabs alone", selected == 2, "\(selected)")
        await press(13, .maskCommand)    // ⌘W
        await pause()
        check("⌘W with About in front closes About, not a tab", about?.isVisible == false && titles == tabsBeforeAbout,
              "\(titles) aboutVisible=\(about?.isVisible ?? false)")
        about?.close()
        reader?.window?.makeKeyAndOrderFront(nil)
        await pause()

        // Top bar with always-visible scroll bars and many tabs: rows keep their height.
        for n in ["d", "e", "f", "g", "h"] { delegate.open([URL(fileURLWithPath: "\(outDir)/\(n).pdf")]) }
        await press(17, [.maskCommand, .maskAlternate])     // ⌥⌘T → top
        reader?.window?.setContentSize(NSSize(width: 700, height: 700))
        await press(48, .maskControl)
        let rows = allSubviews(of: reader?.window?.contentView).compactMap { $0 as? TabItemView }.filter { $0.style == .tab }
        check("legacy scroll bars active in this run", NSScroller.preferredScrollerStyle == .legacy)
        check("top bar rows stay 28pt tall with overflow", rows.count == 8 && rows.allSatisfy { $0.frame.height == 28 },
              rows.map { "\(Int($0.frame.height))" }.joined(separator: ","))
        snapshot(reader?.window?.contentView, "5-top-overflow")
        await press(17, [.maskCommand, .maskAlternate])     // back to side
        let sideScroll = allSubviews(of: reader?.window?.contentView).compactMap { $0 as? NSScrollView }
            .first { $0.documentView?.subviews.contains { $0 is TabItemView } == true }
        check("sidebar scroller stays overlay with legacy preference", sideScroll?.scrollerStyle == .overlay)
        snapshot(reader?.window?.contentView, "6-side-8tabs")

        // Only the 3 most recently used tabs keep a page view; others come back at the same page.
        let loaded = reader?.tabs.filter { $0.pdfView != nil }.count ?? 0
        check("at most 3 tabs keep a loaded page view", loaded <= 3, "\(loaded) of \(titles.count)")
        reader?.selectTab(at: 0)
        await pause(250)
        if let view = reader?.selectedTab?.pdfView, let page = view.document?.page(at: 3) { view.go(to: page) }
        await pause(250)
        for i in [1, 2, 3] { reader?.selectTab(at: i); await pause(150) }
        check("first tab unloaded after 3 others were used", reader?.tabs[0].pdfView == nil)
        reader?.selectTab(at: 0)
        await pause(250)
        let pageIndex = reader?.selectedTab?.pdfView.flatMap { v in v.currentPage.flatMap { v.document?.index(for: $0) } } ?? -1
        check("reloaded tab returns to the same page (4)", pageIndex == 3, "page \(pageIndex + 1)")
        for i in 0..<titles.count { reader?.selectTab(at: i); await pause(400) }
        print("MEM after showing all \(titles.count) tabs (3 kept loaded): \(await memory(1))")
        for tab in reader?.tabs ?? [] where tab !== reader?.selectedTab { tab.unloadView() }
        await pause(1500)
        print("MEM after unloading every other tab's view: \(await memory(2))")

        check("⌃F is not mistaken for Window ▸ Fill (fn⌃F)", store.builtInMenuTitle(using: Shortcut("f", .control)) == nil)
        check("special key names", Shortcut("\u{F739}", .command).displayString == "⌘⌧"
              && Shortcut("ß", .command).displayString == "⌘ß"
              && Shortcut("\u{F701}", [.command, .option]).displayString == "⌥⌘↓")
        let cyrillic = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
                                        windowNumber: 0, context: nil, characters: "т", charactersIgnoringModifiers: "т",
                                        isARepeat: false, keyCode: 45)!
        check("recording on a Cyrillic layout stores the Latin key", Shortcut(event: cyrillic)?.key == "n",
              String(describing: Shortcut(event: cyrillic)?.key))
        let fileMenu = NSApp.mainMenu?.item(withTitle: "File")?.submenu
        if let closeAll = fileMenu?.items.first(where: { $0.action == NSSelectorFromString("closeAll:") }) {
            store.set(Shortcut("k", [.command, .option]), for: Commands.closeWindow)
            check("Close All hides when Close Window uses ⌥", closeAll.isHidden)
            store.set(Shortcut("x", .command), for: Commands.closeWindow)
            check("Close All follows Close Window (⌥⌘X)", !closeAll.isHidden && closeAll.keyEquivalent == "x"
                  && closeAll.keyEquivalentModifierMask == [.command, .option])
            store.restoreDefaults()
            check("Close All back to ⌥⇧⌘W", closeAll.keyEquivalent == "W"
                  && closeAll.keyEquivalentModifierMask == [.command, .option, .shift])
        } else {
            print("NOTE  no Close All alternate in File menu; skipped")
        }
        let optionTab = NSEvent(cgEvent: { let c = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: true)!; c.flags = .maskAlternate; return c }())!
        let shiftTab = NSEvent(cgEvent: { let c = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: true)!; c.flags = .maskShift; return c }())!
        check("⌥⇥ / ⇧⇥ can't be recorded (they never reach menus)", Shortcut(event: optionTab) == nil && Shortcut(event: shiftTab) == nil)
        check("tab rows accept the first click", TabItemView(style: .tab).acceptsFirstMouse(for: nil))

        // --- Settings window + recorder (Settings ▸ Shortcuts)
        delegate.showSettings(nil)
        SettingsWindowController.shared.show(.shortcuts)
        await pause(300)
        var settings = SettingsWindowController.shared.window
        settings?.makeKeyAndOrderFront(nil)
        await pause()
        var recorders = allSubviews(of: settings?.contentView).compactMap { $0 as? ShortcutRecorderView }
        check("settings: one recorder per command", recorders.count == Commands.all.count, "\(recorders.count) vs \(Commands.all.count)")
        settings?.appearance = NSAppearance(named: .aqua)
        settings?.contentView?.layoutSubtreeIfNeeded()
        snapshot(settings?.contentView, "4-settings")
        settings?.appearance = nil
        check("recorder has a per-command VoiceOver label", recorders.first?.accessibilityLabel() == "Open… shortcut",
              recorders.first?.accessibilityLabel() ?? "nil")
        if let second = recorders.dropFirst().first {
            settings?.makeFirstResponder(second)
            await press(49)          // Space
            check("Space starts recording from the keyboard", second.accessibilityValue() as? String == "Type shortcut…")
            await press(53)          // Esc
            check("Esc cancels", second.accessibilityValue() as? String != "Type shortcut…")
            await press(49)          // arm again, then close Settings
            settings?.performClose(nil)
            await pause()
            delegate.showSettings(nil)
            await pause(300)
            check("closing Settings disarms the field", second.accessibilityValue() as? String != "Type shortcut…",
                  String(describing: second.accessibilityValue()))
            // Closing let go of that window; ⌘, made a new one, on the same page.
            settings = SettingsWindowController.shared.window
            recorders = allSubviews(of: settings?.contentView).compactMap { $0 as? ShortcutRecorderView }
            check("Settings reopens on Shortcuts", SettingsWindowController.shared.page == .shortcuts
                  && recorders.count == Commands.all.count)
        }

        if let first = recorders.first {
            settings?.makeKeyAndOrderFront(nil)
            await pause()
                _ = first.accessibilityPerformPress()
            await press(45, [.maskCommand, .maskAlternate])   // ⌥⌘N
            check("recorder captured ⌥⌘N for Open…", store.shortcut(for: Commands.open) == Shortcut("n", [.command, .option]))
            _ = first.accessibilityPerformPress()
            await pause()
            if first.accessibilityValue() as? String == "Type shortcut…", settings?.isKeyWindow == true {
                await press(12, .maskCommand)                 // ⌘Q while recording: must NOT quit
                check("⌘Q while recording is refused, app alive", store.shortcut(for: Commands.open) == Shortcut("n", [.command, .option]))
            } else {
                if settings?.isKeyWindow != true { focusLost = true }   // Settings lost key status to another app
                check("recorder is recording before ⌘Q test", false)
            }
            _ = first.accessibilityPerformPress()
            await press(51)                                   // Delete → remove
            check("Delete removes the shortcut", store.shortcut(for: Commands.open) == nil)
            store.restoreDefaults()
        }
        let tabCountBefore = titles.count
        settings?.makeKeyAndOrderFront(nil)
        await pause()
        await press(13, .maskCommand)
        await pause()
        check("⌘W closes Settings, leaves tabs", settings?.isVisible == false && titles.count == tabCountBefore)

        // --- Closing the last tab closes the window
        reader?.window?.makeKeyAndOrderFront(nil)
        await pause()
        let frameBefore = reader?.window?.frame
        for _ in 0..<titles.count { await press(13, .maskCommand) }
        await pause(300)
        check("closing last tab closes the window", readers.isEmpty, "\(readers.count)")
        delegate.open([URL(fileURLWithPath: "\(outDir)/a.pdf")])
        await pause(300)
        check("reopened window comes back in the same place", reader?.window?.frame == frameBefore,
              "\(String(describing: reader?.window?.frame)) vs \(String(describing: frameBefore))")
        reader?.closeTab(at: 0)
        await pause(200)

        print("RESULT \(passes) passed, \(failures) failed, \(skipped) skipped (focus lost)")
        fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = Harness()
DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
