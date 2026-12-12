import AppKit
import PDFKit
import UniformTypeIdentifiers

/// When Lookup started, for the startup time LOOKUP_TIMING=1 reports. Set first thing by main.swift, and by each
/// check's main.swift (checks build without the app's).
@MainActor var launchStart: CFAbsoluteTime = 0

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

    /// A folder holding an open PDF renamed or moved sends nothing: each open file is asked where it is now.
    func applicationDidBecomeActive(_ notification: Notification) {
        FileWatcher.shared.recheck()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Open PDFs renamed or moved elsewhere (Finder…): their tabs follow (FileWatcher.swift).
        FileWatcher.shared.openPaths = { [unowned self] in readerControllers.flatMap(\.tabs).map { $0.url.standardizedFileURL.path } }
        FileWatcher.shared.onMove = { [unowned self] old, new in fileMoved(from: old, to: new) }
        NSApp.activate()
        NotificationCenter.default.addObserver(self, selector: #selector(ocrReadingFinished(_:)), name: OCRReader.finished, object: nil)
        // LOOKUP_RESTORE_SESSION=1 (`open --env`): reopen the last session, as File ▸ Restore Last Session would, so a
        // rebuilt Lookup can be relaunched where it was.
        if ProcessInfo.processInfo.environment["LOOKUP_RESTORE_SESSION"] != nil, !Session.saved.isEmpty {
            restoreLastSession(nil)
        }
        // Files passed at launch arrive before this point. If none came, the blank window: Open PDF… and Restore Last
        // Session (it was the Open panel, which blocked everything else until a file was chosen or it was cancelled).
        DispatchQueue.main.async { [self] in
            if readers.isEmpty { showStartWindow() }
        }
        perform(#selector(startUpdates), with: nil, afterDelay: Updates.startDelay)
    }

    // MARK: Updates (Updates.swift)

    @objc private func startUpdates() {
        Updates.checker?.start()
    }

    @objc func checkForUpdates(_ sender: Any?) {
        Updates.checker?.checkForUpdates()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Finder double-click, "Open With", drop on Dock icon, `open -a Lookup file.pdf`, and lookup: links (at launch they
    /// arrive before `applicationDidFinishLaunching`, like files, so no Open panel shows).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL { open(url, in: nil) } else if let link = LookupLink(url) { open(link) }
        }
    }

    /// Opens a lookup: link's PDF, or shows it if it's open, and goes to its page (past the end: the last page). Only a
    /// PDF that was open already records the move as a jump, so ⌘[ goes back to where the reader was.
    @discardableResult
    func open(_ link: LookupLink) -> ReaderWindowController? {
        // Spelled as the disk does (capitals, links followed), so a tab of this PDF is found, and its bookmarks and
        // highlights with it. A file that isn't there gets open's usual message.
        let url = URL(fileURLWithPath: FileRename.realPath(link.path) ?? link.path).standardizedFileURL
        let wasOpen = readerControllers.contains { $0.indexOfTab(for: url) != nil }
        // The tab is on screen when open returns, its view sized and at its own place (a tab that had been unloaded
        // too), so moving now isn't undone.
        guard let reader = open(url, in: nil) else { return nil }
        guard let index = link.page, let view = reader.selectedTab?.pdfView, let document = view.document,
              document.pageCount > 0, let page = document.page(at: min(index, document.pageCount - 1)) else { return reader }
        if wasOpen { view.recordingJump { view.go(to: page) } } else { view.go(to: page) }
        return reader
    }

    /// Clicking the Dock icon with no windows open shows the blank window; with only minimised ones, AppKit brings
    /// one back instead.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, !NSApp.windows.contains(where: \.isMiniaturized) { showStartWindow() }
        return true
    }

    /// The blank window (StartView.swift): a reader window with no tabs yet, Open PDF… and Restore Last Session in its
    /// middle. One at a time: an existing one comes to the front.
    @discardableResult
    func showStartWindow() -> ReaderWindowController {
        if let blank = readers.first(where: { $0.showsStart && !$0.isClosed }) {
            blank.showWindow(nil)
            return blank
        }
        let reader = makeReader()
        reader.showStart()
        reader.showWindow(nil)
        reportTimingIfAsked(reader)
        return reader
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
            // A scanned book whose text was read opens straight on its text copy.
            let shown = textCopy(for: document, url: url.standardizedFileURL) ?? document
            // Its highlights and notes go on its pages once the window has drawn (a zero-delay timer fires after
            // that), so reading the highlights file never holds up the first frame.
            perform(#selector(attachHighlights(_:)), with: shown, afterDelay: 0, inModes: [.common])
            return shown
        }
        let alert = NSAlert()
        alert.messageText = "Couldn’t open “\(url.lastPathComponent)”"
        alert.informativeText = FileManager.default.fileExists(atPath: url.path)
            ? "The file isn’t a readable PDF." : "The file isn’t there any more (it may have been moved or deleted)."
        alert.runModal()
        return nil
    }

    @objc private func attachHighlights(_ document: PDFDocument) {
        guard let url = document.structure.documentURL else { return }
        HighlightStore.shared.attach(document, url: url)
        ReferenceLinks.shared.attach(document, url: url)   // Lookup's own links, if the book has them
    }

    // MARK: Reopening (⇧⌘T, ⌃⇧T)

    /// Brings back the most recently closed tab (in the front window) or closed window (as a new window).
    @objc func reopenClosedTab(_ sender: Any?) {
        guard let item = RecentlyClosed.shared.popLast() else { NSSound.beep(); return }
        switch item {
        case .tab(let tab):
            open(tab.located().url, in: nil, position: tab.position)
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
        // The blank window has done its job once something came back (if nothing could, it stays).
        if !readerControllers.isEmpty {
            for blank in readers where blank.showsStart && !blank.isClosed { blank.window?.close() }
        }
    }

    /// Opens a saved window's tabs in a new window with its frame, and selects the tab that was selected.
    private func reopen(_ saved: SavedWindow) {
        var saved = saved
        saved.tabs = saved.tabs.map { $0.located() }   // renamed or moved while Lookup was closed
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
                let copy = target.duplicate(first, at: tab.position)
                // At the end, as it was saved (a copy goes right after the first one otherwise).
                if let at = target.tabs.firstIndex(where: { $0 === copy }) { target.moveTab(from: at, to: target.tabs.count - 1) }
                reopened[index] = copy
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
        OCRReader.shared.stopAll()   // nothing reads on after Lookup; Read Text later carries on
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

    // MARK: Scanned books' text (OCR)

    /// The text copy to show for `original` (opened from `url`), if its text has been read and still belongs to the
    /// file. When the file's size or date changed, the original shows for now and its contents are compared in the
    /// background: if they still match, its tabs switch to the copy. Nothing is looked up until some book's text has
    /// been read (no index yet).
    private func textCopy(for original: PDFDocument, url: URL) -> PDFDocument? {
        let store = OCRStore.shared
        guard FileManager.default.fileExists(atPath: store.indexURL.path),
              let usable = store.usableCopy(for: BookmarkKey(document: original, url: url), url: url) else { return nil }
        switch usable.verdict {
        case .current:
            return OCRCopy.open(store.files(for: usable.entry).copy, of: original)
        case .checkContents:
            store.verify(usable.entry, url: url, document: original) { [weak self, weak original] ok in
                guard ok, let self, let original else { return }
                self.showTextCopy(of: original, url: url)
            }
            return nil
        }
    }

    /// Every tab showing `original` switches to its text copy (just read, or found still matching its file).
    func showTextCopy(of original: PDFDocument, url: URL) {
        let store = OCRStore.shared
        guard let entry = store.entry(for: BookmarkKey(document: original, url: url)), entry.complete,
              let copy = OCRCopy.open(store.files(for: entry).copy, of: original) else { return }
        HighlightStore.shared.attach(copy, url: url)
        for reader in readerControllers { reader.switchDocument(of: original, to: copy) }
    }

    /// Every open tab of the file at `path` switches to its text copy (each separately opened copy of the file too).
    func showTextCopy(forPath path: String) {
        var originals: [PDFDocument] = []
        for reader in readerControllers {
            for tab in reader.tabs where tab.url.path == path && !tab.isRecognized && !originals.contains(where: { $0 === tab.source }) {
                originals.append(tab.source)
            }
        }
        for original in originals { showTextCopy(of: original, url: URL(fileURLWithPath: path)) }
    }

    /// Forgets the text of the file at `path`: its tabs show the plain scan again, and the copy is deleted.
    func forgetText(forPath path: String) {
        let url = URL(fileURLWithPath: path)
        var key: BookmarkKey?
        for reader in readerControllers {
            for tab in reader.tabs where tab.url.path == path {
                key = key ?? tab.bookmarkKey
                reader.switchDocument(of: tab.source, to: tab.source)
                // A book that opened on its text copy never had its highlights put on the original's pages.
                HighlightStore.shared.attach(tab.source, url: tab.url)
            }
        }
        if let key = key ?? PDFDocument(url: url).map({ BookmarkKey(document: $0, url: url) }),
           let entry = OCRStore.shared.entry(for: key) {
            OCRStore.shared.forget(entry)
        }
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
        case #selector(checkForUpdates(_:)):
            return Updates.checker?.canCheckForUpdates ?? false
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
        if reader.showsStart {
            print(String(format: "Lookup: first window (the blank one) drawn %.0f ms after launch", ms))
        } else {
            print(String(format: "Lookup: first window drawn %.0f ms after launch (page %d of %d)",
                         ms, page, pdf?.document?.pageCount ?? 0))
        }
        fflush(stdout)
    }
}
