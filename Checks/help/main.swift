import AppKit
@testable import Lookup

// UI checks for Help and the paged Settings window (all quiet: nothing here needs keyboard focus). It opens Help,
// visits every topic, uses the Customize box, the search field, links and Help ▸ Search, then every Settings page,
// Restore Defaults and the ? buttons. Snapshots go to Checks/out/help/.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class HelpHarness {
    var failures = 0, passes = 0
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? NSTemporaryDirectory()

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64 = 100) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func views(in view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { views(in: $0) }
    }
    func buttons(in view: NSView?) -> [NSButton] { views(in: view).compactMap { $0 as? NSButton } }

    func snapshot(_ view: NSView?, _ name: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    }

    /// This process's memory footprint in MB, measured by checks.sh's helper.
    func footprint(_ n: Int) async -> Double? {
        try? "\(getpid())".write(toFile: "\(outDir)/mem-ready-\(n)", atomically: true, encoding: .utf8)
        for _ in 0..<100 {
            if let text = try? String(contentsOfFile: "\(outDir)/mem-result-\(n)", encoding: .utf8), !text.isEmpty {
                let parts = text.split(separator: " ")   // "Footprint: 123 MB"
                guard parts.count >= 3, let value = Double(parts[1]) else { return nil }
                return parts[2] == "KB" ? value / 1024 : value
            }
            await pause(100)
        }
        return nil
    }

    /// The footprint once it stops changing. Right after drawing, macOS counts graphics memory that it marks
    /// reclaimable (and stops counting) a second or two later: measured at once, flipping through Help's topics
    /// looked like +80 MB, a second later +22 MB.
    func steadyFootprint(_ n: Int) async -> Double? {
        var last: Double?
        for i in 0..<12 {
            await pause(1000)
            guard let now = await footprint(n * 100 + i) else { return last }
            if let last, abs(now - last) <= 1 { return now }
            last = now
        }
        return last
    }

    /// Whether the topic's text (and its Customize box) wraps inside what's visible, with no line running past the
    /// right edge. Returns the measurements for the failure message.
    func textFits(_ help: HelpWindowController) -> (Bool, String) {
        let page = help.page
        guard let scroll = page.enclosingScrollView, let manager = page.layoutManager, let container = page.textContainer
        else { return (false, "no scroll view or layout") }
        let visible = scroll.contentSize.width
        let used = manager.usedRect(for: container)
        let lineEnd = page.textContainerOrigin.x + used.maxX
        let boxEnd = page.customize?.frame.maxX ?? 0
        let ok = abs(page.frame.width - visible) < 0.5 && lineEnd <= visible - HelpTextView.inset.width + 1 && boxEnd <= visible
        return (ok, "page \(page.frame.width) in \(visible), lines end at \(lineEnd), box ends at \(boxEnd)")
    }

    func search(_ help: HelpWindowController, _ text: String) {
        help.searchField.stringValue = text
        help.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: help.searchField))
    }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 2 else {
            print("ABORT  expected one window with 2 tabs"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        // Help opens at the size it was last left at, saved by AppKit; start from one wider than it opens at.
        UserDefaults.standard.set("121 195 1056 648 0 0 1470 922 ", forKey: "NSWindow Frame LookupHelp")

        // Nothing of Help or Settings is made at launch.
        check("no Help or Settings window at launch",
              !NSApp.windows.contains { $0.windowController is HelpWindowController || $0.windowController is SettingsWindowController })

        // The Help menu.
        let helpMenu = NSApp.mainMenu?.item(withTitle: "Help")?.submenu
        check("a Help menu, set as the app's help menu (macOS adds its search field)", helpMenu != nil && NSApp.helpMenu === helpMenu)
        let lookupHelp = helpMenu?.items.first { $0.action == #selector(AppDelegate.openHelp(_:)) }
        check("Help ▸ Lookup Help with ⌘?", lookupHelp?.title == "Lookup Help" && lookupHelp?.keyEquivalent == "?"
              && lookupHelp?.keyEquivalentModifierMask == [.command, .shift])
        check("Help ▸ Keyboard Shortcuts", helpMenu?.items.contains { $0.action == #selector(AppDelegate.openShortcutsHelp(_:)) } == true)
        check("Swap Halves (no shortcut) is found by its menu path",
              ShortcutStore.shared.menuPath(for: Commands.swapSplitHalves) == "View ▸ Swap Halves")

        // Memory first, before snapshots or anything that moves the PDF: a steady baseline, then Help with every topic
        // visited (ending on the longest), then Settings with every page shown, then both closed again.
        await pause(1500)
        if let settled = await steadyFootprint(1) {
            appDelegate.openHelp(nil)
            let firstTopic = await steadyFootprint(2) ?? settled
            // The very first window, with no saved size (the one checked below reopens at the size this one saves).
            let (firstFits, firstMeasures) = textFits(HelpWindowController.shared)
            check("first opening ever: the text wraps inside the window", firstFits, firstMeasures)
            for topic in HelpWindowController.shared.topics {
                HelpWindowController.shared.show(topic: topic.id)
                await pause(40)
            }
            let withHelp = await steadyFootprint(3) ?? settled
            for page in SettingsPage.allCases {
                SettingsWindowController.shared.show(page)
                await pause(40)
            }
            let withSettings = await steadyFootprint(4) ?? withHelp
            HelpWindowController.shared.show(topic: "opening")
            HelpWindowController.shared.window?.close()
            SettingsWindowController.shared.show(.general)
            SettingsWindowController.shared.window?.close()
            await pause(800)
            check("closing Help and Settings lets go of their windows", !HelpWindowController.exists && !SettingsWindowController.exists)
            let closed = await steadyFootprint(5) ?? withSettings
            print(String(format: "INFO  memory: %.1f MB steady; Help on its first topic +%.1f, after every topic +%.1f; "
                         + "Settings too +%.1f more (%.1f MB in all); both closed again +%.1f over the start (%.1f MB)",
                         settled, firstTopic - settled, withHelp - settled, withSettings - withHelp, withSettings,
                         closed - settled, closed))
            // Help reads +19…24 MB from run to run; the limit catches drawing the whole page again (+80 MB).
            check("Help adds less than 35 MB", withHelp - settled < 35, String(format: "+%.1f MB", withHelp - settled))
            // Settings and what stays after closing are measured in all, not as what they add: what they add moved
            // with the start (PDFKit's page analysis off, 2026-11-29: the app started 60–100 MB lower and Settings
            // read +32…33 instead of +27…28, though the total fell from ~200–250 to ~158 MB). Every Settings page is
            // built with the window, so a new page shows up here (~3 MB each). The owner chose totals.
            check("with Help and Settings open, under 190 MB in all", withSettings < 190,
                  String(format: "%.1f MB (start %.1f, Help +%.1f, Settings +%.1f)", withSettings, settled,
                         withHelp - settled, withSettings - withHelp))
            // What stays is mostly macOS's one-time cost of drawing these controls (137…138 MB in all after the
            // change above; opening and closing the old single-page Settings on main left +15 MB too).
            check("both closed again, under 150 MB in all", closed < 150,
                  String(format: "%.1f MB (+%.1f over the start)", closed, closed - settled))
        } else {
            print("INFO  memory: couldn't measure")
        }

        // Opening Help.
        appDelegate.openHelp(nil)
        await pause(300)
        let help = HelpWindowController.shared
        guard let window = help.window else { check("Help window builds", false); return }
        window.appearance = NSAppearance(named: .aqua)   // snapshots read better light
        check("Lookup Help opens the Help window", window.isVisible && window.title == "Lookup Help")
        check("13 topics listed, the first one shown", help.listed.count == 13 && help.topic?.id == "opening"
              && help.list.selectedRow == 0, "\(help.listed.count) \(help.topic?.id ?? "none")")
        let (fits, measures) = textFits(help)
        check("the text wraps inside the window, no line past the right edge", fits, measures)

        // Every topic.
        for topic in help.topics {
            help.show(topic: topic.id)
            await pause(20)
            // LaTeX examples (Math in notes) are `keys` and may hold braces: those don't count as markup left over.
            let bracedKeys = topic.blocks.flatMap { block -> [String] in
                switch block {
                case .heading(let line), .paragraph(let line), .bullet(let line):
                    HelpDocument.spans(line).compactMap { if case .key(let key) = $0, key.contains("{") { key } else { nil } }
                case .shortcutTable: []
                }
            }.sorted { $0.count > $1.count }
            let text = bracedKeys.reduce(help.page.string) { $0.replacingOccurrences(of: $1, with: "") }
            let hasBox = help.page.customize != nil
            check("topic “\(topic.title)”: drawn, no markup left, Customize box \(topic.settingsPage == nil ? "none" : "there")",
                  help.topic?.id == topic.id && text.hasPrefix(topic.title) && text.count > 200 && !text.contains("{")
                  && !text.contains("**") && hasBox == (topic.settingsPage != nil) && help.list.selectedRow == help.listed.firstIndex(of: topic))
        }
        help.show(topic: "shortcuts")
        await pause(50)
        snapshot(window.contentView, "help-shortcuts")
        check("the page scrolls as the text view itself (only what's on screen is drawn)",
              help.page.enclosingScrollView?.documentView === help.page)


        // The Customize box on Tabs: the same controls as Settings ▸ Tabs, in step with it.
        help.show(topic: "tabs")
        await pause(50)
        let box = help.page.customize as? CustomizeBox
        snapshot(window.contentView, "help-tabs")
        if let box {
            let scroll = help.page.enclosingScrollView
            scroll?.contentView.scroll(to: NSPoint(x: 0, y: max(0, help.page.frame.height - (scroll?.contentSize.height ?? 0))))
            scroll?.reflectScrolledClipView(scroll!.contentView)
            await pause(50)
            snapshot(window.contentView, "help-tabs-customize")
            if let manager = help.page.layoutManager, let length = help.page.textStorage?.length, length > 3 {
                let lastLine = manager.lineFragmentUsedRect(forGlyphAt: manager.glyphIndexForCharacter(at: length - 3), effectiveRange: nil)
                check("Customize box sits below the text, inside the page", box.superview === help.page
                      && box.frame.minY >= lastLine.maxY + help.page.textContainerOrigin.y && box.frame.maxY <= help.page.bounds.height,
                      "box \(box.frame), last line \(lastLine), page \(help.page.bounds)")
            }
            let width = window.frame.width
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: width + 300, height: window.frame.height)), display: true)
            await pause(50)
            if let manager = help.page.layoutManager, let length = help.page.textStorage?.length, length > 3 {
                let lastLine = manager.lineFragmentUsedRect(forGlyphAt: manager.glyphIndexForCharacter(at: length - 3), effectiveRange: nil)
                check("…and follows the text when the window is resized", box.frame.minY >= lastLine.maxY + help.page.textContainerOrigin.y
                      && box.frame.minY - (lastLine.maxY + help.page.textContainerOrigin.y) < 40, "box \(box.frame), last line \(lastLine)")
            }
            let (widerFits, widerMeasures) = textFits(help)
            check("a wider window: the text re-wraps to it", widerFits, widerMeasures)
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: width, height: window.frame.height)), display: true)
            await pause(50)
            let (narrowerFits, narrowerMeasures) = textFits(help)
            check("narrower again: still inside the window", narrowerFits, narrowerMeasures)
            let saved = window.frame
            window.setContentSize(window.contentMinSize)
            await pause(50)
            let (narrowestFits, narrowestMeasures) = textFits(help)
            check("at the narrowest the window can be, the Customize box still fits", narrowestFits
                  && window.contentMinSize.width < 1000, "\(narrowestMeasures), min width \(window.contentMinSize.width)")
            window.setFrame(saved, display: true)
            await pause(50)
            let boxButtons = buttons(in: box)
            check("…with the quick-tap checkbox naming ⌃⇥", boxButtons.contains { $0.title.hasPrefix("A quick ⌃⇥") && $0.state == .on })
            check("…and a link to Settings ▸ Tabs", box.settingsLink.attributedTitle.string == "Open Settings ▸ Tabs")
            let top = boxButtons.first { $0.title == "On top (horizontal tabs)" }
            top?.performClick(nil)
            await pause(50)
            check("choosing “On top” in Help moves the tabs", Preferences.tabPosition == .top)
            let settingsTop = buttons(in: SettingsWindowController.shared.view(of: .tabs)).first { $0.title == "On top (horizontal tabs)" }
            check("…and Settings ▸ Tabs shows it too", settingsTop?.state == .on)
            let edge = boxButtons.first { $0.title.contains("left edge") }
            check("…where the left-edge checkbox is greyed out", edge?.isEnabled == false)
            settingsTop.flatMap { buttons(in: $0.superview).first { $0.title.hasPrefix("On the side") } }?.performClick(nil)
            await pause(50)
            check("choosing “On the side” in Settings shows in Help", Preferences.tabPosition == .side
                  && boxButtons.first { $0.title.hasPrefix("On the side") }?.state == .on && edge?.isEnabled == true)
            box.openSettings()
            await pause(100)
            check("the Customize link opens Settings ▸ Tabs", SettingsWindowController.shared.window?.isVisible == true
                  && SettingsWindowController.shared.page == .tabs)
        } else {
            check("Tabs topic has a Customize box", false)
        }
        help.show(topic: "search")
        await pause(50)
        let searchBox = help.page.customize as? CustomizeBox
        check("Search's box: only the checkbox (the folder list stays in Settings), and “More in Settings”",
              searchBox?.form.map { views(in: $0).contains { $0 is FolderListView } } == false
              && searchBox?.settingsLink.attributedTitle.string == "More in Settings ▸ Search")
        help.show(topic: "shortcuts")
        await pause(50)
        let shortcutsBox = help.page.customize as? CustomizeBox
        check("Shortcuts' box: just the link", shortcutsBox?.form == nil
              && shortcutsBox?.settingsLink.attributedTitle.string == "Open Settings ▸ Shortcuts")

        // Shortcuts are drawn as they're set now.
        help.show(topic: "find")
        await pause(50)
        check("Find topic shows ⌘F", help.page.string.contains("⌘F"))
        ShortcutStore.shared.set(Shortcut("j", [.command, .option]), for: Commands.find)
        await pause(50)
        check("changing the shortcut changes the text at once", help.page.string.contains("⌥⌘J")
              && !help.page.string.contains("\u{2009}⌘F\u{2009}"))
        ShortcutStore.shared.restoreDefaults()
        await pause(50)
        check("…and back", help.page.string.contains("\u{2009}⌘F\u{2009}"))

        // The search field.
        search(help, "quick tap")
        await pause(50)
        check("search “quick tap”: Tabs first", help.listed.first?.id == "tabs" && help.topic?.id == "tabs",
              help.listed.map(\.id).joined(separator: ","))
        var marks = 0
        if let storage = help.page.textStorage {
            storage.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                if (value as? NSColor) == NSColor.findHighlightColor { marks += 1 }
            }
        }
        check("…with the words highlighted", marks >= 2, "\(marks)")
        snapshot(window.contentView, "help-search")
        search(help, "⌘K")
        await pause(50)
        check("searching a shortcut finds its topics", help.listed.contains { $0.id == "search" })
        search(help, "zzqqxx")
        await pause(50)
        check("no match: empty list and a message", help.listed.isEmpty && help.topic == nil
              && help.page.string.hasPrefix("No help topics match"))
        // The field's × (or Esc) clears it without typing: only its action comes.
        help.searchField.stringValue = ""
        _ = help.searchField.sendAction(help.searchField.action, to: help.searchField.target)
        await pause(50)
        check("clearing the search with its × lists every topic again", help.listed.count > 5, "\(help.listed.count)")
        search(help, "zzqqxx")
        await pause(50)
        search(help, "split")
        await pause(50)
        let before = help.topic?.id
        _ = help.control(help.searchField, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        check("↓ in the search field chooses the next topic", help.topic?.id != before && help.topic?.id == help.listed.dropFirst().first?.id,
              "\(before ?? "-") → \(help.topic?.id ?? "-")")
        search(help, "")
        await pause(50)
        check("clearing the search lists every topic again", help.listed.count == 13)

        // Links in the text.
        help.follow("lookup-help:pages")
        await pause(50)
        check("a help link goes to the topic", help.topic?.id == "pages")
        search(help, "split")
        help.follow("lookup-help:find")
        await pause(50)
        check("…even one the search hid (the search is cleared)", help.topic?.id == "find" && help.searchField.stringValue.isEmpty)
        help.follow("lookup-settings:search")
        await pause(100)
        check("a settings link opens that Settings page", SettingsWindowController.shared.page == .search
              && SettingsWindowController.shared.window?.isVisible == true)

        // Help ▸ Search (macOS's search field in the Help menu).
        var found: [String] = []
        HelpMenuSearch.shared.searchForItems(withSearch: "split", resultLimit: 5) { found = $0.compactMap { $0 as? String } }
        check("Help ▸ Search finds Split view first", found.first == "split", "\(found)")
        check("…titled as in Help", HelpMenuSearch.shared.localizedTitles(forItem: "split") == ["Split view"])
        let fromBackground: [String] = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                HelpMenuSearch.shared.searchForItems(withSearch: "quick tap", resultLimit: 3) { items in
                    continuation.resume(returning: items.compactMap { $0 as? String })
                }
            }
        }
        check("…also when macOS asks from another thread", fromBackground.first == "tabs", "\(fromBackground)")
        HelpMenuSearch.shared.performAction(forItem: "contents")
        await pause(100)
        check("choosing a result opens Help at it", help.topic?.id == "contents" && window.isVisible)
        HelpMenuSearch.shared.showAllHelpTopics(forSearch: "zoom")
        await pause(100)
        check("“Show All Help Topics” searches Help", help.searchField.stringValue == "zoom" && help.listed.contains { $0.id == "pages" })
        search(help, "")

        // Settings: its pages.
        let settings = SettingsWindowController.shared
        guard let settingsWindow = settings.window else { check("Settings window builds", false); return }
        settingsWindow.appearance = NSAppearance(named: .aqua)
        for page in SettingsPage.allCases {
            settings.show(page)
            await pause(50)
            let view = settings.view(of: page)
            let others = SettingsPage.allCases.filter { $0 != page }.compactMap { settings.view(of: $0) }
            check("Settings ▸ \(page.title): shown alone, window titled so",
                  settingsWindow.title == page.title && view?.isHidden == false && others.allSatisfy(\.isHidden))
            if let view { print(String(format: "INFO  Settings ▸ %@: %.0f × %.0f pt", page.title, view.fittingSize.width, view.fittingSize.height)) }
            if let view, let content = settingsWindow.contentView {
                content.layoutSubtreeIfNeeded()
                check("…everything fits", view.fittingSize.height <= content.bounds.height + 0.5
                      && view.form.frame.maxY <= view.bounds.height && view.restoreButton.frame.minY >= 0,
                      "needs \(view.fittingSize) in \(content.bounds.size)")
            }
            snapshot(settingsWindow.contentView, "settings-\(page.rawValue)")
        }
        check("one recorder per command on Shortcuts",
              views(in: settings.view(of: .shortcuts)).filter { $0 is ShortcutRecorderView }.count == Commands.all.count)
        // Every shortcut box fits inside the list (long command names once pushed them past the right edge). Test
        // apps always show the scroll bar that takes room, so the list's visible width already leaves it out.
        settings.show(.shortcuts)
        settingsWindow.contentView?.layoutSubtreeIfNeeded()
        let recorders = views(in: settings.view(of: .shortcuts)).compactMap { $0 as? ShortcutRecorderView }
        if let clip = recorders.first?.enclosingScrollView?.contentView {
            let cut = recorders.filter { clip.convert($0.bounds, from: $0).maxX > clip.bounds.width + 0.5 }
            check("every shortcut box fits inside the list", cut.isEmpty,
                  "\(cut.count) cut off, e.g. \(cut.first?.commandName ?? "") ends at "
                  + "\(cut.first.map { clip.convert($0.bounds, from: $0).maxX } ?? 0) in \(clip.bounds.width)")
        } else {
            check("every shortcut box fits inside the list", false, "no list")
        }
        snapshot(settingsWindow.contentView, "settings-shortcuts")

        // Restore Defaults.
        Preferences.tabPosition = .top
        Preferences.quickTapMilliseconds = 500
        Preferences.quickTapGoesBack = false
        Preferences.tabBarAnimationDuration = 0.5
        settings.view(of: .tabs)?.restoreDefaults()
        await pause(50)
        check("Tabs ▸ Restore Defaults", Preferences.tabPosition == .side && Preferences.quickTapMilliseconds == 200
              && Preferences.quickTapGoesBack && Preferences.tabBarAnimationDuration == 0.25)
        check("…says so", settings.view(of: .tabs)?.messageLabel.stringValue == "Tabs settings are back to their defaults.")
        Preferences.showsSidebarAtLeftEdge = false
        await pause(20)
        check("…until something changes", settings.view(of: .tabs)?.messageLabel.stringValue == "")
        Preferences.showsSidebarAtLeftEdge = true
        Preferences.tabBarAnimationDuration = 0

        Preferences.searchesFolders = true
        Preferences.searchFolders = [NSTemporaryDirectory()]
        settings.view(of: .search)?.restoreDefaults()
        check("Search ▸ Restore Defaults", Preferences.searchesFolders == false   // test apps register "off"
              && Preferences.searchFolders == Preferences.defaultSearchFolders)
        ShortcutStore.shared.set(Shortcut("j", [.command, .option]), for: Commands.find)
        settings.view(of: .shortcuts)?.restoreDefaults()
        check("Shortcuts ▸ Restore Defaults", ShortcutStore.shared.shortcut(for: Commands.find) == Commands.find.defaultShortcut
              && settings.view(of: .shortcuts)?.messageLabel.stringValue == "All shortcuts are back to their defaults.")
        let otherTabs = [SettingsPage.general, .split].flatMap { SettingsList.on($0) }.flatMap(\.keys)
        UserDefaults.standard.set(false, forKey: "warnsBeforeQuitting")
        settings.view(of: .general)?.restoreDefaults()
        check("General ▸ Restore Defaults", Preferences.warnsBeforeQuitting && otherTabs.contains("warnsBeforeQuitting"))

        // The split page's choice, and the menu item that does the same.
        buttons(in: settings.view(of: .split)).first { $0.title.hasPrefix("Stacked") }?.performClick(nil)
        check("Split View ▸ Stacked", Preferences.splitStacked)
        Preferences.splitStacked = false
        await pause(20)
        check("…and the menu's toggle shows there", buttons(in: settings.view(of: .split)).first { $0.title == "Side by side" }?.state == .on)

        // The ? buttons.
        settings.view(of: .split)?.helpButton.performClick(nil)
        await pause(100)
        check("Split View's ? opens Help at Split view", help.topic?.id == "split" && window.isVisible)
        settings.view(of: .general)?.helpButton.performClick(nil)
        await pause(100)
        check("General's ? opens Reopening and sessions (where quitting is)", help.topic?.id == "reopening")

        // Closing lets go of the window; reopening makes a new one at the same topic. Keyboard Shortcuts goes to its page.
        window.close()
        await pause(100)
        check("closed Help is let go", !HelpWindowController.exists)
        appDelegate.openHelp(nil)
        await pause(100)
        let reopened = HelpWindowController.shared
        check("reopening Help starts at the topic it was on", reopened !== help && reopened.window?.isVisible == true
              && reopened.topic?.id == "reopening")
        appDelegate.openShortcutsHelp(nil)
        await pause(100)
        check("Help ▸ Keyboard Shortcuts opens that page", reopened.topic?.id == "shortcuts")
        settings.show(.split)
        settingsWindow.close()
        await pause(100)
        check("closed Settings is let go", !SettingsWindowController.exists)
        appDelegate.showSettings(nil)
        check("⌘, reopens Settings at the page it was on", SettingsWindowController.shared.page == .split
              && SettingsWindowController.shared !== settings)

        SettingsWindowController.shared.window?.close()
        reopened.window?.close()
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = HelpHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        print("RESULT \(harness.failures == 0 ? "PASS" : "FAIL")  \(harness.passes) passed, \(harness.failures) failed")
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
