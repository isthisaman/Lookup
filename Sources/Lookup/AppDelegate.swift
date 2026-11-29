import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    /// One controller per reader window; each window holds several PDFs as tabs.
    private var readers: [ReaderWindowController] = []
    private var reportedTiming = false

    /// Reader windows that are open (a closed one leaves the list a moment later, with no tabs).
    var readerControllers: [ReaderWindowController] { readers.filter { !$0.tabs.isEmpty && !$0.isClosed } }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false   // Lookup draws its own tabs
        NSApp.mainMenu = MainMenu.build()
        // Help ▸ Search also lists Lookup's help topics. Help.md is read on the first search, not now.
        NSApp.registerUserInterfaceItemSearchHandler(HelpMenuSearch.shared)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        // LOOKUP_RESTORE_SESSION=1 (`open --env`): reopen the last session, as File ▸ Restore Last Session would, so a
        // rebuilt Lookup can be relaunched where it was.
        if ProcessInfo.processInfo.environment["LOOKUP_RESTORE_SESSION"] != nil, !Session.saved.isEmpty {
            restoreLastSession(nil)
        }
        // Files passed at launch arrive before this point. If none came, ask for one.
        DispatchQueue.main.async { [self] in
            if readers.isEmpty { openDocument(nil) }
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Finder double-click, "Open With", drop on Dock icon, `open -a Lookup file.pdf`.
    func application(_ application: NSApplication, open urls: [URL]) {
        open(urls)
    }

    /// Clicking the Dock icon with no windows open shows the Open panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openDocument(nil) }
        return true
    }

    // MARK: Opening files

    @objc func openDocument(_ sender: Any?) {
        runOpenPanel(into: nil)
    }

    /// Asks for PDFs and opens them as tabs in `reader` (or the frontmost reader window).
    func runOpenPanel(into reader: ReaderWindowController?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        open(panel.urls, in: reader)
    }

    /// Opens each PDF as a tab: in `reader` if given, else in the frontmost reader window.
    func open(_ urls: [URL], in reader: ReaderWindowController? = nil) {
        for url in urls { open(url, in: reader) }
    }

    /// Opens one PDF as a tab (at `position`, for a reopened tab) and returns the window it's in.
    /// A PDF that's already open is just shown, where it is.
    @discardableResult
    private func open(_ url: URL, in target: ReaderWindowController?, position: ReadingPosition? = nil)
        -> ReaderWindowController? {
        let url = url.standardizedFileURL

        // Already open? Switch to that tab.
        for reader in readerControllers {
            if let index = reader.indexOfTab(for: url) {
                reader.selectTab(at: index)
                reader.showWindow(nil)
                return reader
            }
        }

        guard let document = loadDocument(url) else { return nil }

        let reader = target ?? frontmostReader() ?? makeReader()
        reader.addTab(url: url, document: document, position: position)
        reader.showWindow(nil)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        reportTimingIfAsked(reader)
        return reader
    }

    /// Reads a PDF, or says why it can't (and returns nil).
    func loadDocument(_ url: URL) -> PDFDocument? {
        if let document = PDFDocument(url: url) {
            document.delegate = ThemedPages.shared   // its pages draw in the page colours (made on first use)
            // Its highlights and notes go on its pages once the window has drawn (a zero-delay timer fires after
            // that), so reading the highlights file never holds up the first frame.
            perform(#selector(attachHighlights(_:)), with: document, afterDelay: 0, inModes: [.common])
            return document
        }
        let alert = NSAlert()
        alert.messageText = "Couldn’t open “\(url.lastPathComponent)”"
        alert.informativeText = FileManager.default.fileExists(atPath: url.path)
            ? "The file isn’t a readable PDF." : "The file isn’t there any more (it may have been moved or deleted)."
        alert.runModal()
        return nil
    }

    @objc private func attachHighlights(_ document: PDFDocument) {
        if let url = document.documentURL { HighlightStore.shared.attach(document, url: url) }
    }

    /// Whether `url` is open in some window.
    private func isOpen(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        return readerControllers.contains { $0.indexOfTab(for: url) != nil }
    }

    // MARK: Reopening (⇧⌘T, ⌃⇧T)

    /// Brings back the most recently closed tab (in the front window) or closed window (as a new window).
    @objc func reopenClosedTab(_ sender: Any?) {
        guard let item = RecentlyClosed.shared.popLast() else { NSSound.beep(); return }
        switch item {
        case .tab(let tab):
            open(tab.url, in: nil, position: tab.position)
        case .window(let window):
            reopen(window)
        }
    }

    /// Reopens the windows and tabs open when Lookup last quit. Tabs that are open already are left
    /// where they are.
    @objc func restoreLastSession(_ sender: Any?) {
        let windows = Session.saved
        guard !windows.isEmpty else { NSSound.beep(); return }
        for window in windows.reversed() { reopen(window) }   // back to front, so the front one ends up in front
    }

    /// Opens a saved window's tabs in a new window with its frame, and selects the tab that was selected.
    private func reopen(_ saved: SavedWindow) {
        // Files open in other windows stay there; a PDF that was in the window twice (both halves of a
        // split) comes back twice.
        let openElsewhere = Set(readerControllers.flatMap { $0.tabs.map(\.url) })
        var reader: ReaderWindowController?
        var reopened: [Int: ReaderTab] = [:]   // saved index → its new tab
        for (index, tab) in saved.tabs.enumerated() where !openElsewhere.contains(tab.url.standardizedFileURL) {
            let target = reader ?? {
                let made = makeReader()
                if let frame = saved.frame { made.window?.setFrame(NSRectFromString(frame), display: false) }
                made.setName(saved.name)
                reader = made
                return made
            }()
            if let first = target.tabs.first(where: { $0.url == tab.url.standardizedFileURL }) {
                reopened[index] = target.duplicate(first, at: tab.position)
            } else if open(tab.url, in: target, position: tab.position) === target, let added = target.tabs.last {
                reopened[index] = added
            }
        }
        guard let reader else {
            // Everything was open already: show the tab that was selected.
            if saved.tabs.indices.contains(saved.selected) { open(saved.tabs[saved.selected].url, in: nil) }
            return
        }
        if reader.tabs.isEmpty {
            readers.removeAll { $0 === reader }   // none of its files could be opened
            return
        }
        if let focused = reopened[saved.selected] {
            if let partnerIndex = saved.splitPartner, let partner = reopened[partnerIndex] {
                reader.restoreSplit(focused: focused, partner: partner, focusedFirst: saved.focusedFirst ?? true)
            } else if let index = reader.tabs.firstIndex(where: { $0 === focused }) {
                reader.selectTab(at: index)
            }
        }
        reader.showWindow(nil)
    }

    // MARK: Quitting

    /// Asks before ⌘Q quits with PDFs open (if that's turned on in Settings), then saves the session
    /// for ⌃⇧T.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let openTabs = readerControllers.reduce(0) { $0 + $1.tabs.count }
        let fromAppleEvent = NSAppleEventManager.shared().currentAppleEvent != nil
        if QuitWarning.shouldAsk(enabled: Preferences.warnsBeforeQuitting, openTabs: openTabs, fromAppleEvent: fromAppleEvent),
           !confirmQuit(openTabs: openTabs) {
            return .terminateCancel
        }
        for window in NSApp.windows { window.makeFirstResponder(nil) }   // ends renames, note boxes, Settings fields, keeping what's typed
        saveSession()
        return .terminateNow
    }

    /// The windows and their tabs, front to back.
    func saveSession() {
        Session.save(readersFrontToBack.map(\.saved))
    }

    /// Open reader windows, front to back (minimized ones last).
    var readersFrontToBack: [ReaderWindowController] {
        let open = readerControllers   // a window that just closed can still be listed on screen a moment
        let ordered = NSApp.orderedWindows.compactMap { window in open.first { $0.window === window } }
        let rest = open.filter { reader in !ordered.contains { $0 === reader } }   // minimized
        return ordered + rest
    }

    // MARK: Windows (⌃W)

    /// Moves `tab` out of `source` into a new window of its own, placed a little below and right of `source`.
    /// The tab keeps its place, zoom, history and find; a window's only tab stays where it is.
    func moveToNewWindow(_ tab: ReaderTab, from source: ReaderWindowController) {
        guard source.tabs.count > 1, source.take(tab) else { return }
        let reader = makeReader()
        if let window = reader.window, let frame = source.window?.frame,
           source.window?.styleMask.contains(.fullScreen) == false {
            window.setFrame(frame, display: false)
            window.cascadeTopLeft(from: window.cascadeTopLeft(from: NSPoint(x: frame.minX, y: frame.maxY)))
        }
        reader.adopt([tab], selecting: tab)
        reader.showWindow(nil)
    }

    private func confirmQuit(openTabs: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Quit Lookup?"
        alert.informativeText = QuitWarning.message(
            openTabs: openTabs, restoreShortcut: ShortcutStore.shared.shortcut(for: Commands.restoreSession)?.displayString)
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don’t ask again"
        let quit = alert.runModal() == .alertFirstButtonReturn
        if quit, alert.suppressionButton?.state == .on {
            Preferences.warnsBeforeQuitting = false   // can be turned back on in Settings
        }
        return quit
    }

    private func frontmostReader() -> ReaderWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? ReaderWindowController }.first
            ?? readers.last { !$0.isClosed && ($0.window?.isVisible == true || $0.window?.isMiniaturized == true) }
    }

    private func makeReader() -> ReaderWindowController {
        let reader = ReaderWindowController()
        reader.onClose = { [weak self, weak reader] in
            // Let the window finish closing before the controller is released.
            DispatchQueue.main.async {
                self?.readers.removeAll { $0 === reader }
            }
        }
        readers.append(reader)
        return reader
    }

    // MARK: Menu actions

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.showWindow(sender)
    }

    /// Help ▸ Lookup Help: the Help window, as it was left (first topic the first time).
    @objc func openHelp(_ sender: Any?) {
        HelpWindowController.shared.show()
    }

    /// Help ▸ Keyboard Shortcuts: the Help window's list of current shortcuts.
    @objc func openShortcutsHelp(_ sender: Any?) {
        HelpWindowController.shared.show(topic: "shortcuts")
    }

    @objc func toggleTabPosition(_ sender: Any?) {
        Preferences.tabsHidden = false   // moving the tabs should also show them
        Preferences.tabPosition = Preferences.tabPosition == .side ? .top : .side
    }

    @objc func toggleTabsHidden(_ sender: Any?) {
        Preferences.tabsHidden.toggle()
    }

    @objc func toggleContents(_ sender: Any?) {
        Preferences.contentsShown.toggle()
    }

    /// Split view halves side by side ↔ stacked (all windows).
    @objc func toggleSplitStacked(_ sender: Any?) {
        Preferences.splitStacked.toggle()
    }

    /// View ▸ Page Colours: a theme (the item's tag is its place in `Preferences.pageThemes`), for every PDF.
    @objc func setPageTheme(_ sender: NSMenuItem) {
        let themes = Preferences.pageThemes
        guard themes.indices.contains(sender.tag) else { return }
        Preferences.pageTheme = themes[sender.tag]
    }

    /// ⇧⌘D: the next theme (Normal → Sepia → Dark → the owner's own → Normal).
    @objc func cyclePageColors(_ sender: Any?) {
        Preferences.pageTheme = Preferences.pageTheme.next(in: Preferences.pageThemes)
    }

    /// View ▸ Page Colours ▸ New Theme…: Settings ▸ General with the New Theme box open.
    @objc func newPageTheme(_ sender: Any?) {
        SettingsWindowController.shared.show(.general)
        PageThemeEditor.begin(editing: nil)
    }

    /// View ▸ Page Colours ▸ Edit Themes…: Settings ▸ General, where the themes are.
    @objc func editPageThemes(_ sender: Any?) {
        SettingsWindowController.shared.show(.general)
    }

    /// ⌘W in a window without tabs (e.g. Settings) closes that window.
    /// Reader windows handle `closeTab(_:)` themselves before it gets here.
    @objc func closeTab(_ sender: Any?) {
        NSApp.keyWindow?.performClose(sender)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return true }
        switch action {
        case #selector(toggleTabPosition(_:)):
            item.title = Preferences.tabPosition == .side ? "Move Tabs to Top" : "Move Tabs to Side"
        case #selector(toggleTabsHidden(_:)):
            let bar = Preferences.tabPosition == .side ? "Sidebar" : "Tab Bar"
            item.title = (Preferences.tabsHidden ? "Show " : "Hide ") + bar
        case #selector(toggleContents(_:)):
            item.title = (Preferences.contentsShown ? "Hide" : "Show") + " Table of Contents"
        case #selector(toggleSplitStacked(_:)):
            item.title = Preferences.splitStacked ? "Place Halves Side by Side" : "Stack Halves"
        case #selector(setPageTheme(_:)):
            let themes = Preferences.pageThemes
            item.state = themes.indices.contains(item.tag) && themes[item.tag].id == Preferences.pageTheme.id ? .on : .off
        case #selector(closeTab(_:)):
            return NSApp.keyWindow != nil
        case #selector(reopenClosedTab(_:)):
            return !RecentlyClosed.shared.items.isEmpty
        case #selector(restoreLastSession(_:)):
            return !Session.saved.isEmpty
        default:
            break
        }
        return true
    }

    // MARK: Timing (LOOKUP_TIMING=1)

    private func reportTimingIfAsked(_ reader: ReaderWindowController) {
        guard !reportedTiming, ProcessInfo.processInfo.environment["LOOKUP_TIMING"] != nil else { return }
        reportedTiming = true
        reader.window?.displayIfNeeded()
        let ms = (CFAbsoluteTimeGetCurrent() - launchStart) * 1000
        let pdf = reader.selectedTab?.pdfView
        let page = pdf?.currentPage.flatMap { pdf?.document?.index(for: $0) }.map { $0 + 1 } ?? 0
        print(String(format: "Lookup: first window drawn %.0f ms after launch (page %d of %d)",
                     ms, page, pdf?.document?.pageCount ?? 0))
        fflush(stdout)
    }
}
