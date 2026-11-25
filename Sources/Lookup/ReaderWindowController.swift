import AppKit
import PDFKit

/// One open PDF. Only recently used tabs keep a page view (and its rendered pages) in memory;
/// the others rebuild theirs on demand and return to the same spot.
@MainActor
final class ReaderTab {
    let url: URL
    let document: PDFDocument
    private(set) var pdfView: ReaderView?
    /// Where to put the page when the view is (re)made: kept while the tab is unloaded, or given when a
    /// closed tab or a session is reopened.
    private var savedPosition: ReadingPosition?
    /// Back / forward after jumps (⌘[ / ⌘]). Kept here, so it survives the view being unloaded.
    var history = NavigationHistory()
    /// The table of contents and how the panel left it. Made the first time the panel shows this tab.
    private(set) lazy var contents = ContentsState(document: document)
    /// When this tab was last used, across all windows (larger = more recent). Orders the ⌘K results.
    var lastUsed: UInt64 = 0
    /// What the find bar last looked for in this tab; ⌘F brings it back.
    var findQuery = ""
    /// Every page's plain text, for the find bar. Read the first time this tab is searched.
    private(set) lazy var pageText = PageText(url: url, document: document)

    var title: String { url.deletingPathExtension().lastPathComponent }

    init(url: URL, document: PDFDocument, position: ReadingPosition? = nil) {
        self.url = url
        self.document = document
        savedPosition = position
    }

    /// Where the reader is in this tab, loaded or not.
    var position: ReadingPosition? { pdfView?.readingPosition ?? savedPosition }

    /// The tab as it's saved with a session or a closed window.
    var saved: SavedTab { SavedTab(path: url.path, position: position) }

    /// The tab's page view, created if it was unloaded.
    func loadView() -> ReaderView {
        if let pdfView { return pdfView }
        let view = ReaderView()
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.autoScales = true
        view.backgroundColor = Theme.content
        view.document = document
        view.onJump = { [weak self] from in self?.history.recordJump(from: from) }
        pdfView = view
        return view
    }

    /// Puts an unloaded tab back where the reader was. Call once the view has its frame.
    func restorePositionIfNeeded() {
        guard let view = pdfView, let saved = savedPosition else { return }
        savedPosition = nil
        view.go(to: saved, applyingScale: true)
    }

    /// Frees the page view and its rendered pages, remembering the reading position.
    func unloadView() {
        guard let view = pdfView else { return }
        if let position = view.readingPosition { savedPosition = position }
        view.removeFromSuperview()
        view.document = nil
        pdfView = nil
    }
}

/// A window holding several PDFs as tabs, with the tab bar on the side or on top.
@MainActor
final class ReaderWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private(set) var tabs: [ReaderTab] = []
    private(set) var selectedIndex = -1
    var selectedTab: ReaderTab? { tabs.indices.contains(selectedIndex) ? tabs[selectedIndex] : nil }
    var onClose: (() -> Void)?
    /// Set once the window closes. AppKit releases it a moment later; until then it mustn't count as open.
    private(set) var isClosed = false

    /// Tabs in most-recently-used order; the first is the current tab. Drives ⌃⇥.
    private var recentTabs: [ReaderTab] = []
    /// While the user holds ⌃ and taps ⇥, the order being walked and how far along we are.
    private var recentSwitch: (order: [ReaderTab], position: Int)?
    private var recentSwitchMonitor: Any?
    /// How many recently used tabs keep their page view loaded (instant switching).
    private static let loadedTabLimit = 5
    /// Counts tab uses across all windows, for `ReaderTab.lastUsed`.
    private static var useCount: UInt64 = 0

    /// The ⌘K search bar (made on first use) and what each of its candidates refers to.
    private var tabSearch: TabSearchView?
    private var searchTargets: [SearchTarget] = []
    /// The find bar (⌘F), made on first use.
    private(set) var find: FindController?

    /// A search result's destination. Weak, so an open search never keeps a closed tab alive.
    private struct SearchTarget {
        weak var tab: ReaderTab?
        weak var reader: ReaderWindowController?
        var recentURL: URL?
    }

    private let readerView = ReaderContentView()
    private static let frameName = "ReaderWindow"

    init() {
        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed          // Lookup draws its own tabs
        window.titlebarAppearsTransparent = true  // sidebar runs under the window buttons
        window.titleVisibility = .hidden          // tab names are in the sidebar
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.content
        window.title = "Lookup"
        window.contentView = readerView
        window.contentMinSize = NSSize(width: 400, height: 300)

        // Reuse the last window size/position, or pick a page-shaped default with room for the sidebar.
        if !window.setFrameUsingName(Self.frameName) {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let height = screen.height * 0.9
            window.setContentSize(NSSize(width: min(height * 0.8 + 220, screen.width * 0.9), height: height))
            window.center()
        }

        super.init(window: window)
        window.delegate = self
        readerView.tabStrip.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesDidChange(_:)),
                                               name: Preferences.didChange, object: nil)
        applyPreferences()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Tabs

    func indexOfTab(for url: URL) -> Int? {
        tabs.firstIndex { $0.url == url }
    }

    /// Adds a tab and shows it, at `position` if given (a reopened tab), else at the start.
    func addTab(url: URL, document: PDFDocument, position: ReadingPosition? = nil) {
        tabs.append(ReaderTab(url: url, document: document, position: position))
        selectTab(at: tabs.count - 1)
    }

    /// The window as it's saved with a session or when it's closed.
    var saved: SavedWindow {
        SavedWindow(tabs: tabs.map(\.saved), selected: max(selectedIndex, 0), frame: window.map { NSStringFromRect($0.frame) })
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        finishRecentSwitch()
        show(index)
        markRecent(tabs[index])
    }

    /// Closes one tab; closing the last tab closes the window.
    func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        finishRecentSwitch()
        let closed = tabs.remove(at: index)
        recentTabs.removeAll { $0 === closed }
        RecentlyClosed.shared.add(.tab(closed.saved))   // ⇧⌘T brings it back
        // Free its rendered pages now: a closed tab's page view is kept alive a while by AppKit/PDFKit,
        // and with its document it would hold ~35–50 MB until Lookup quits.
        closed.unloadView()
        guard !tabs.isEmpty else {
            selectedIndex = -1
            readerView.pdfView = nil
            window?.close()
            return
        }
        // Keep the same tab selected; if the selected one closed, take its right-hand neighbour.
        if index < selectedIndex { selectedIndex -= 1 }
        selectTab(at: min(selectedIndex, tabs.count - 1))
    }

    /// Displays a tab without touching the recent-tab order.
    private func show(_ index: Int) {
        closeTabSearch(restoreFocus: false)   // any tab change ends a search; the new page takes focus below
        selectedIndex = index
        let tab = tabs[index]
        if find?.tab !== tab { find?.close(restoreFocus: false) }   // the find bar belongs to the tab it searched
        let view = tab.loadView()
        readerView.pdfView = view                   // gives the view its frame
        tab.restorePositionIfNeeded()
        window?.title = tab.url.lastPathComponent   // used by the Window menu and Mission Control
        window?.representedURL = tab.url
        window?.makeFirstResponder(view)            // so arrow keys / space scroll the page
        reloadTabStrip()
        updateContentsPanel()
    }

    /// Points the contents panel at the selected tab. A closed panel stops following the page,
    /// so it costs nothing while hidden.
    private func updateContentsPanel() {
        let panel = readerView.contentsPanel
        if Preferences.contentsShown, let tab = selectedTab {
            panel.show(tab.contents, in: tab.pdfView)
        } else {
            panel.stopTracking()
        }
    }

    /// Moves `tab` to the front of the recent list and frees page views of tabs not used lately.
    private func markRecent(_ tab: ReaderTab) {
        Self.useCount += 1
        tab.lastUsed = Self.useCount
        recentTabs.removeAll { $0 === tab }
        recentTabs.insert(tab, at: 0)
        for stale in recentTabs.dropFirst(Self.loadedTabLimit) { stale.unloadView() }
    }

    private func reloadTabStrip() {
        readerView.tabStrip.update(titles: tabs.map(\.title),
                                   toolTips: tabs.map(\.url.path),
                                   selectedIndex: selectedIndex)
    }

    /// Tab number from the "Go to Tab" menu: 1–8 are positions, 9 means the last tab.
    private func tabIndex(forNumber number: Int) -> Int? {
        if number == 9 { return tabs.isEmpty ? nil : tabs.count - 1 }
        return tabs.indices.contains(number - 1) ? number - 1 : nil
    }

    // MARK: Recent-tab switching (⌃⇥)
    //
    // Like ⌘⇥ for apps: a quick ⌃⇥ jumps to the previously active tab. Keep ⌃ held and tap ⇥
    // again to go further back; the tab you land on becomes current when ⌃ is released.

    /// Modifier keys that, while held, keep a recent-tab switch going (⌃ by default).
    private static var holdModifiers: NSEvent.ModifierFlags {
        var held: NSEvent.ModifierFlags = []
        for command in [Commands.recentTab, Commands.recentTabReverse] {
            if let shortcut = ShortcutStore.shared.shortcut(for: command) { held.formUnion(shortcut.modifiers) }
        }
        return held.intersection([.command, .control, .option])
    }

    private func stepRecentSwitch(by step: Int) {
        guard tabs.count > 1 else { return }
        if recentSwitch == nil {
            recentSwitch = (recentTabs, 0)
            watchForModifierRelease()
        }
        guard var walk = recentSwitch else { return }
        let count = walk.order.count
        walk.position = ((walk.position + step) % count + count) % count
        recentSwitch = walk
        if let index = tabs.firstIndex(where: { $0 === walk.order[walk.position] }) { show(index) }

        // Chosen from the menu, or a shortcut without a held modifier: commit right away.
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if NSApp.currentEvent?.type != .keyDown || flags.isDisjoint(with: Self.holdModifiers) {
            finishRecentSwitch()
        }
    }

    private func watchForModifierRelease() {
        recentSwitchMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let released = event.type != .flagsChanged
                || event.modifierFlags.isDisjoint(with: MainActor.assumeIsolated { Self.holdModifiers })
            if released {
                MainActor.assumeIsolated { self?.finishRecentSwitch() }
            }
            return event
        }
    }

    /// Ends a recent-tab switch: the tab on screen becomes the most recent one.
    private func finishRecentSwitch() {
        guard recentSwitch != nil else { return }
        recentSwitch = nil
        if let monitor = recentSwitchMonitor {
            NSEvent.removeMonitor(monitor)
            recentSwitchMonitor = nil
        }
        if let tab = selectedTab { markRecent(tab) }
    }

    // MARK: Menu actions (found through the responder chain)
    //
    // Tab commands act only when this window is the key window. When a panel such as About is in
    // front, this window is still the "main" window and AppKit would route ⌘W / ⌘1 here.

    private var isKey: Bool { window?.isKeyWindow == true }

    @objc func closeTab(_ sender: Any?) {
        guard isKey else {
            NSApp.keyWindow?.performClose(sender)   // e.g. ⌘W dismisses the About panel
            return
        }
        if readerView.overlay != nil {
            closeTabSearch(restoreFocus: true)      // ⌘W with the search bar open closes only the search bar
            return
        }
        if find?.isOpen == true {
            find?.close(restoreFocus: true)         // …and with the find bar open, only the find bar
            return
        }
        closeTab(at: selectedIndex)
    }

    @objc func selectNextTab(_ sender: Any?) {
        guard isKey, tabs.count > 1 else { return }
        selectTab(at: (selectedIndex + 1) % tabs.count)
    }

    @objc func selectPreviousTab(_ sender: Any?) {
        guard isKey, tabs.count > 1 else { return }
        selectTab(at: (selectedIndex - 1 + tabs.count) % tabs.count)
    }

    @objc func switchToRecentTab(_ sender: Any?) {
        guard isKey else { return }
        stepRecentSwitch(by: 1)
    }

    @objc func switchToRecentTabReverse(_ sender: Any?) {
        guard isKey else { return }
        stepRecentSwitch(by: -1)
    }

    @objc func selectTabByNumber(_ sender: NSMenuItem) {
        guard isKey, let index = tabIndex(forNumber: sender.tag) else { return }
        selectTab(at: index)
    }

    // MARK: Search bar (⌘K)

    /// Opens the search bar over this window (or closes it when it's already open).
    @objc func searchTabs(_ sender: Any?) {
        guard isKey else { return }
        if readerView.overlay != nil {
            closeTabSearch(restoreFocus: true)
            return
        }
        finishRecentSwitch()
        let (candidates, targets) = searchCandidates()
        let search = tabSearch ?? makeTabSearch()
        searchTargets = targets
        readerView.overlay = search
        search.begin(candidates)
        search.focusField()
    }

    private func makeTabSearch() -> TabSearchView {
        let search = TabSearchView()
        search.onChoose = { [weak self] index in self?.chooseSearchResult(index) }
        search.onDismiss = { [weak self] in self?.closeTabSearch(restoreFocus: true) }
        tabSearch = search
        return search
    }

    /// Every open tab in every reader window, then recently opened PDFs that aren't open.
    private func searchCandidates() -> ([TabSearchCandidate], [SearchTarget]) {
        var candidates: [TabSearchCandidate] = []
        var targets: [SearchTarget] = []
        var openFiles = Set<String>()
        let readers = (NSApp.delegate as? AppDelegate)?.readerControllers ?? [self]
        for reader in readers {
            for tab in reader.tabs {
                openFiles.insert(tab.url.resolvingSymlinksInPath().path)
                candidates.append(TabSearchCandidate(
                    title: tab.title, folder: TabSearchCandidate.folder(of: tab.url), kind: .tab,
                    recency: tab.lastUsed, isCurrent: reader === self && tab === selectedTab))
                targets.append(SearchTarget(tab: tab, reader: reader))
            }
        }
        let recents = NSDocumentController.shared.recentDocumentURLs   // newest first
        for (age, url) in recents.enumerated() where url.isFileURL && url.pathExtension.lowercased() == "pdf" {
            let path = url.resolvingSymlinksInPath().path
            guard !openFiles.contains(path), FileManager.default.fileExists(atPath: path) else { continue }
            openFiles.insert(path)
            candidates.append(TabSearchCandidate(
                title: url.deletingPathExtension().lastPathComponent, folder: TabSearchCandidate.folder(of: url),
                kind: .recent, recency: UInt64(recents.count - age), isCurrent: false))
            targets.append(SearchTarget(recentURL: url))
        }
        return (candidates, targets)
    }

    private func chooseSearchResult(_ index: Int) {
        guard searchTargets.indices.contains(index) else { return }
        let target = searchTargets[index]
        closeTabSearch(restoreFocus: true)
        if let url = target.recentURL {
            (NSApp.delegate as? AppDelegate)?.open([url], in: self)
            return
        }
        // The tab may have closed meanwhile; then there's nothing to do.
        guard let tab = target.tab, let reader = target.reader,
              let tabIndex = reader.tabs.firstIndex(where: { $0 === tab }) else { return }
        reader.selectTab(at: tabIndex)
        if reader !== self { reader.showWindow(nil) }
    }

    /// Takes the search bar away. With `restoreFocus`, keys go back to the page.
    private func closeTabSearch(restoreFocus: Bool) {
        guard readerView.overlay != nil else { return }
        readerView.overlay = nil
        tabSearch?.reset()
        searchTargets = []
        if restoreFocus, let view = selectedTab?.pdfView { window?.makeFirstResponder(view) }
    }

    // MARK: Find in the PDF (⌘F)

    @objc func findInPDF(_ sender: Any?) {
        guard isKey else { return }
        openFind(focus: true)
    }

    /// ⌘G / ⇧⌘G. With the bar closed, the first press opens it on the tab's last query, which already
    /// picks the first match from the reading position on.
    @objc func findNextMatch(_ sender: Any?) {
        guard isKey else { return }
        stepFind(by: 1)
    }

    @objc func findPreviousMatch(_ sender: Any?) {
        guard isKey else { return }
        stepFind(by: -1)
    }

    /// ⌘E: searches for the text selected on the page.
    @objc func findWithSelection(_ sender: Any?) {
        guard isKey, let text = selectionForFind else { return }
        selectedTab?.findQuery = text
        if let find, find.isOpen {
            find.setQuery(text)
        } else {
            openFind(focus: false)
        }
    }

    /// Shows the find bar over the selected tab (no key-window check: the checks call this directly).
    func openFind(focus: Bool) {
        guard let tab = selectedTab else { return }
        closeTabSearch(restoreFocus: false)
        let find = find ?? FindController(host: readerView)
        self.find = find
        find.open(tab, focus: focus)
    }

    private func stepFind(by delta: Int) {
        guard let tab = selectedTab else { return }
        if find?.isOpen == true {
            find?.step(by: delta)
        } else {
            openFind(focus: tab.findQuery.isEmpty)
        }
    }

    private var selectionForFind: String? {
        let text = selectedTab?.pdfView?.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    // MARK: Back and forward (⌘[ / ⌘])

    @objc func goBackInPDF(_ sender: Any?) {
        guard isKey else { return }
        navigate(back: true)
    }

    @objc func goForwardInPDF(_ sender: Any?) {
        guard isKey else { return }
        navigate(back: false)
    }

    /// Goes back to where the selected tab was before its last jump, or forward again (no key-window
    /// check: the checks call this directly).
    func navigate(back: Bool) {
        guard let tab = selectedTab, let view = tab.pdfView, let current = view.readingPosition else { return }
        let target = back ? tab.history.goBack(from: current) : tab.history.goForward(from: current)
        guard let target else { NSSound.beep(); return }
        view.go(to: target, applyingScale: false)   // the zoom stays as it is
    }

    @objc private func closeTabFromMenu(_ sender: NSMenuItem) {
        closeTab(at: sender.tag)
    }

    @objc private func closeOtherTabs(_ sender: NSMenuItem) {
        guard tabs.indices.contains(sender.tag) else { return }
        finishRecentSwitch()
        let kept = tabs[sender.tag]
        for tab in tabs where tab !== kept {
            RecentlyClosed.shared.add(.tab(tab.saved))   // each comes back with its own ⇧⌘T
            tab.unloadView()                             // free their pages, as closeTab(at:) does
        }
        tabs = [kept]
        recentTabs = [kept]
        selectTab(at: 0)
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard tabs.indices.contains(sender.tag) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([tabs[sender.tag].url])
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return true }
        switch action {
        case #selector(closeTab(_:)):
            return isKey ? selectedTab != nil : NSApp.keyWindow != nil
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)),
             #selector(switchToRecentTab(_:)), #selector(switchToRecentTabReverse(_:)):
            return isKey && tabs.count > 1
        case #selector(selectTabByNumber(_:)):
            return isKey && tabIndex(forNumber: item.tag) != nil
        case #selector(closeOtherTabs(_:)):
            return tabs.count > 1
        case #selector(searchTabs(_:)), #selector(findInPDF(_:)), #selector(findNextMatch(_:)),
             #selector(findPreviousMatch(_:)):
            return isKey && selectedTab != nil
        case #selector(findWithSelection(_:)):
            return isKey && selectionForFind != nil
        case #selector(goBackInPDF(_:)):
            return isKey && selectedTab?.history.canGoBack == true
        case #selector(goForwardInPDF(_:)):
            return isKey && selectedTab?.history.canGoForward == true
        default:
            return true
        }
    }

    // MARK: Preferences

    @objc private func preferencesDidChange(_ notification: Notification) {
        applyPreferences(animated: true)
    }

    private func applyPreferences(animated: Bool = false) {
        readerView.revealsSidebarAtEdge = Preferences.showsSidebarAtLeftEdge
        readerView.setTabs(position: Preferences.tabPosition, hidden: Preferences.tabsHidden, animated: animated)
        readerView.setContents(shown: Preferences.contentsShown, animated: animated)
        updateContentsPanel()
    }

    // MARK: Window

    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResignKey(_ notification: Notification) {
        finishRecentSwitch()
        readerView.endPeek()   // a sidebar shown at the left edge goes away with the window's focus
        closeTabSearch(restoreFocus: true)
        // The tab you leave in this window counts as just used, so ⌘K elsewhere lists it first.
        if let tab = selectedTab {
            Self.useCount += 1
            tab.lastUsed = Self.useCount
        }
    }
    func windowDidEnterFullScreen(_ notification: Notification) { readerView.relayout() }
    func windowDidExitFullScreen(_ notification: Notification) { readerView.relayout() }

    func windowWillClose(_ notification: Notification) {
        isClosed = true
        closeTabSearch(restoreFocus: false)
        find?.close(restoreFocus: false)
        finishRecentSwitch()
        readerView.finishAnimations()   // a running slide would keep the view alive
        saveFrame()
        // ⇧⌘T brings back a closed window whole (closing its last tab already recorded that tab).
        if tabs.count == 1 {
            RecentlyClosed.shared.add(.tab(tabs[0].saved))
        } else if tabs.count > 1 {
            RecentlyClosed.shared.add(.window(saved))
        }
        tabs.forEach { $0.unloadView() } // free every tab's pages, as closeTab(at:) does
        onClose?()
    }

    private func saveFrame() {
        window?.saveFrame(usingName: Self.frameName)
    }
}

extension ReaderWindowController: TabStripDelegate {
    func tabStrip(_ strip: TabStripView, didSelectTabAt index: Int) {
        selectTab(at: index)
    }

    func tabStrip(_ strip: TabStripView, didCloseTabAt index: Int) {
        closeTab(at: index)
    }

    func tabStripDidRequestOpen(_ strip: TabStripView) {
        (NSApp.delegate as? AppDelegate)?.runOpenPanel(into: self)
    }

    func tabStrip(_ strip: TabStripView, menuForTabAt index: Int) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("Close Tab", #selector(closeTabFromMenu(_:))),
                                ("Close Other Tabs", #selector(closeOtherTabs(_:))),
                                ("Show in Finder", #selector(showInFinder(_:)))] {
            if action == #selector(showInFinder(_:)) { menu.addItem(.separator()) }
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }
}
