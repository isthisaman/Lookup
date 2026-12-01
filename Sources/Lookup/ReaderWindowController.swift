import AppKit
import PDFKit

/// One open PDF. Only recently used tabs keep a page view (and its rendered pages) in memory;
/// the others rebuild theirs on demand and return to the same spot.
@MainActor
final class ReaderTab {
    /// The file. It changes only when a PDF in a temporary folder is kept with Save a Copy (`moveFile`).
    private(set) var url: URL
    /// The PDF the file holds. For a scanned book whose text Lookup has read, this is the original (the scan): its
    /// structure (contents, page labels) and the keys of its bookmarks and highlights come from it.
    private(set) var source: PDFDocument
    /// What's displayed: `source`, or a scanned book's text copy (`OCRCopy`), which draws the scan under its text.
    private(set) var document: PDFDocument
    /// Whether the tab shows a scanned book's text copy.
    var isRecognized: Bool { document !== source }
    /// Whether most of the file's pages have no text (then Read Text is offered). Worked out once, when first asked.
    private(set) lazy var isMostlyScanned = ScannedPDF.isMostlyScanned(source)
    private(set) var pdfView: ReaderView?
    /// Where to put the page when the view is (re)made: kept while the tab is unloaded, or given when a
    /// closed tab or a session is reopened.
    private var savedPosition: ReadingPosition?
    /// Back / forward after jumps (⌘[ / ⌘]). Kept here, so it survives the view being unloaded.
    var history = NavigationHistory()
    /// The table of contents and how the panel left it. Made the first time the panel shows this tab.
    var contents: ContentsState {
        if let contentsState { return contentsState }
        let made = ContentsState(document: source, url: url)
        contentsState = made
        return made
    }
    private var contentsState: ContentsState?
    /// When this tab was last used, across all windows (larger = more recent). Orders the ⌘K results.
    var lastUsed: UInt64 = 0
    /// What the find bar last looked for in this tab; ⌘F brings it back.
    var findQuery = ""
    /// Every page's plain text, for the find bar. Read the first time this tab is searched.
    private(set) lazy var pageText = PageText(url: document.documentURL ?? url, document: document)

    var title: String { url.deletingPathExtension().lastPathComponent }

    /// `document`: what to display (a text copy brings its original along as `source`).
    init(url: URL, document: PDFDocument, position: ReadingPosition? = nil) {
        self.url = url
        self.source = document.structure
        self.document = document
        savedPosition = position
    }

    /// Displays `newDocument` instead (the text copy once read, or the original again): a loaded view is let go and
    /// remade by whoever shows the tab, at the same spot. Find reads the new document's text.
    func useDocument(_ newDocument: PDFDocument) {
        guard newDocument !== document, newDocument.structure === source else { return }
        unloadView()
        document = newDocument
        pageText = PageText(url: newDocument.documentURL ?? url, document: newDocument)
    }

    /// Reads `newURL` instead (a kept copy of the same PDF: Save a Copy of a file in a temporary folder), showing
    /// `newDocument` (opened from it, or its text copy). A loaded view is let go and remade by whoever shows the tab,
    /// at the same spot; history, find query and the rest stay, as the pages are the same.
    func moveFile(to newURL: URL, document newDocument: PDFDocument) {
        unloadView()
        url = newURL
        source = newDocument.structure
        document = newDocument
        contentsState = nil
        pageText = PageText(url: newDocument.documentURL ?? newURL, document: newDocument)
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
    /// A ⌃⇥ in progress: the tab it started from, how many tabs down (+) or up (−) the sidebar it has gone,
    /// and whether it's still waiting to see if ⌃ is let go quickly (then it goes to the previous tab instead).
    private var recentSwitch: (start: ReaderTab, steps: Int, pending: Bool)?
    /// Let go of ⌃ sooner than this after ⌃⇥ and it's a quick tap (previous tab); hold it longer and it walks
    /// the sidebar. Set in Settings (milliseconds).
    private static var quickTapTime: TimeInterval { Double(Preferences.quickTapMilliseconds) / 1000 }
    private var recentSwitchMonitor: Any?
    /// How many recently used tabs keep their page view loaded (instant switching).
    private static let loadedTabLimit = 3
    /// Counts tab uses across all windows, for `ReaderTab.lastUsed`.
    private static var useCount: UInt64 = 0

    /// The tab `show` last put on screen (its identity), so a real switch can flash the new tab's name.
    private var lastShownTab: ObjectIdentifier?

    /// In a split, the other half's tab. The half the reader is in shows `selectedTab`.
    private(set) var splitPartner: ReaderTab?
    /// In a split, whether the half the reader is in is the first (left, or top when stacked) one.
    private(set) var focusedFirst = true
    /// While split: watches scroll and pinch events to move to the half where one starts. (PDFView's own
    /// scroll view takes scroll events before the PDFView sees them, so the view itself can't tell.) A trackpad
    /// scroll's first event doesn't always reach it, so the other half's scroll view saying a live scroll or pinch
    /// started (`otherHalfStartedMoving`) moves there too.
    private var splitGestureMonitor: Any?

    /// The ⌘K search bar (made on first use, and also used for ⌘L) and what each of its candidates refers to.
    private var tabSearch: TabSearchView?
    private var searchTargets: [SearchTarget] = []
    /// What the open bar lists and what choosing a result does.
    enum SearchMode {
        case tabs      // ⌘K: tabs, recent and folder PDFs; switch to it
        case split     // ⇧⌘\: the same list; put it in the other half of a split
        case windows   // ⌘L: reader windows; bring it to the front
        case contents  // ⌘;: this PDF's bookmarks, highlights and notes, and contents entries; go there
    }
    private(set) var searchMode = SearchMode.tabs
    /// The find bar (⌘F), made on first use.
    private(set) var find: FindController?

    /// A search result's destination (for ⌘L, `reader` alone). Weak, so an open search never keeps a closed tab
    /// or window alive.
    private struct SearchTarget {
        weak var tab: ReaderTab?
        weak var reader: ReaderWindowController?
        var recentURL: URL?
        /// ⌘;: where a contents entry, bookmark, highlight or note goes.
        var destination: PDFDestination?
        var action: PDFAction?
    }

    let readerView = ReaderContentView()
    /// Marker mode (HighlightActions.swift): per window; its palette, made the first time it starts.
    lazy var marker: MarkerMode = {
        let marker = MarkerMode()
        marker.onChange = { [weak self] in self?.markerChanged() }
        return marker
    }()
    var madePalette: MarkerPaletteView?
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
        readerView.onSwapHalves = { [weak self] in self?.swapHalves() }
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesDidChange(_:)),
                                               name: Preferences.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(folderLibraryChanged(_:)),
                                               name: FolderLibrary.didChange, object: nil)
        watchReading()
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

    /// Moves a tab to another place in the list (dragging it). The selection, the split and the recent-tab
    /// order follow the tabs themselves, so only the list changes.
    func moveTab(from: Int, to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to), from != to else { return }
        let selected = selectedTab
        tabs.insert(tabs.remove(at: from), at: to)
        if let selected, let index = tabs.firstIndex(where: { $0 === selected }) { selectedIndex = index }
        reloadTabStrip()
    }

    /// The window as it's saved with a session or when it's closed.
    var saved: SavedWindow {
        let partner = splitPartner.flatMap { partner in tabs.firstIndex { $0 === partner } }
        return SavedWindow(tabs: tabs.map(\.saved), selected: max(selectedIndex, 0), frame: window.map { NSStringFromRect($0.frame) },
                           splitPartner: partner, focusedFirst: partner == nil ? nil : focusedFirst, name: name)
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
        RecentlyClosed.shared.add(.tab(tabs[index].saved))   // ⇧⌘T brings it back
        let url = tabs[index].url
        removeTab(at: index)
        stopReadingIfClosed([url])
    }

    /// Takes a tab out of the window (closed, or moving to another window); taking the last one closes the window.
    private func removeTab(at index: Int) {
        finishRecentSwitch()
        let current = selectedTab
        let closed = tabs.remove(at: index)
        recentTabs.removeAll { $0 === closed }
        // Free its rendered pages now: a closed tab's page view is kept alive a while by AppKit/PDFKit,
        // and with its document it would hold ~35–50 MB until Lookup quits. (A tab moving to another window
        // gets a new view there, at the same place.)
        closed.unloadView()
        if !tabs.contains(where: { $0.source === closed.source }) { readerView.contentsPanel.forget(closed.source) }
        guard !tabs.isEmpty else {
            selectedIndex = -1
            splitPartner = nil
            readerView.setPages(focused: nil, other: nil, focusedFirst: true)
            window?.close()
            return
        }
        // Closing either half of a split ends it, and the other half fills the window. Otherwise keep
        // the same tab selected; if the selected one closed, take its right-hand neighbour.
        var next = current
        if closed === splitPartner {
            splitPartner = nil
        } else if closed === current, let partner = splitPartner {
            next = partner
            splitPartner = nil
        }
        if let next, next !== closed, let nextIndex = tabs.firstIndex(where: { $0 === next }) {
            selectedIndex = nextIndex
            selectTab(at: nextIndex)
        } else {
            selectTab(at: min(index, tabs.count - 1))
        }
    }

    /// Displays a tab without touching the recent-tab order.
    private func show(_ index: Int) {
        closeTabSearch(restoreFocus: false)   // any tab change ends a search; the new page takes focus below
        let tab = tabs[index]
        if let partner = splitPartner, partner === tab, let current = selectedTab, current !== tab {
            // The tab in the other half of the split: go to that half.
            splitPartner = current
            focusedFirst.toggle()
        }
        selectedIndex = index
        if find?.tab !== tab { find?.close(restoreFocus: false) }   // the find bar belongs to the tab it searched
        let view = tab.loadView()
        let other = splitPartner?.loadView()
        // A click into the other half makes it the current one: right after the click (it's taking focus
        // at that moment, and the click itself, e.g. on a link, still goes to it).
        view.onFocus = nil
        if let partner = splitPartner {
            other?.onFocus = { [weak self, weak partner] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let partner, partner === self.splitPartner,
                              let index = self.tabs.firstIndex(where: { $0 === partner }) else { return }
                        self.selectTab(at: index)
                    }
                }
            }
        }
        readerView.setPages(focused: view, other: other, focusedFirst: focusedFirst)   // gives the views their frames
        tab.restorePositionIfNeeded()
        splitPartner?.restorePositionIfNeeded()
        for shown in [tab, splitPartner].compactMap({ $0 }) {   // the page's right-click menu, marker mode
            shown.pdfView?.pageMenuItems = { [weak self, weak shown] in
                guard let self, let shown else { return [] }
                return self.pageMenuItems(for: shown)
            }
            shown.pdfView?.marker = marker
        }
        updateWindowTitle()
        window?.representedURL = tab.url
        updateReadingBoxes()
        window?.makeFirstResponder(view)            // so arrow keys / space scroll the page
        reloadTabStrip()
        updateContentsPanel()
        watchSplitGestures(splitPartner != nil)
        // A real switch (not a window's first tab, nor re-showing the same one) flashes the PDF's name; while ⌃⇥
        // walks the tabs it stays up until the walk ends.
        if let last = lastShownTab, last != ObjectIdentifier(tab) {
            readerView.flashTitle(tab.title, stays: recentSwitch != nil)
        }
        lastShownTab = ObjectIdentifier(tab)
    }

    private func watchSplitGestures(_ watch: Bool) {
        if watch, splitGestureMonitor == nil {
            splitGestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                MainActor.assumeIsolated { self?.gestureStarted(event) }
                return event
            }
            let center = NotificationCenter.default
            for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.willStartLiveMagnifyNotification] {
                center.addObserver(self, selector: #selector(otherHalfStartedMoving(_:)), name: name, object: nil)
            }
        } else if !watch, let monitor = splitGestureMonitor {
            NSEvent.removeMonitor(monitor)
            splitGestureMonitor = nil
            let center = NotificationCenter.default
            for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.willStartLiveMagnifyNotification] {
                center.removeObserver(self, name: name, object: nil)
            }
        }
    }

    /// The reader started scrolling or pinching the other half: its own scroll view says a live scroll (or pinch)
    /// started, which it does only for the reader's own gestures and scroll-bar drags, never for a jump. That half
    /// becomes current. Needed besides `gestureStarted`: a trackpad scroll started soon after another sometimes
    /// reaches the event monitor only as "changed" events (seen in the owner's log), so it never looked like a
    /// start there. Also used by the checks.
    @objc func otherHalfStartedMoving(_ notification: Notification) {
        guard let window, let view = splitPartner?.pdfView, readerView.overlay == nil,
              let scrollView = notification.object as? NSScrollView, scrollView === view.documentView?.enclosingScrollView
        else { return }
        window.makeFirstResponder(view)   // → onFocus → that half becomes current
    }

    /// A scroll or pinch starting over the other half of the split makes it the current half (the event
    /// itself still goes on to scroll it). Also used by the checks.
    func gestureStarted(_ event: NSEvent) {
        guard let window, let view = splitPartner?.pdfView, readerView.overlay == nil else { return }
        let starts = event.type == .magnify
            ? event.phase == .began
            : SplitLayout.startsGesture(phase: event.phase, momentumPhase: event.momentumPhase)
        guard starts else { return }
        let inWindow: NSPoint
        if event.window === window {
            inWindow = event.locationInWindow
        } else if event.window == nil, window.frame.contains(event.locationInWindow) {
            inWindow = window.convertPoint(fromScreen: event.locationInWindow)   // made-up events (checks)
        } else {
            return
        }
        // What's under the pointer must be that half (not the find bar, a peeking sidebar…).
        let point = readerView.superview.map { $0.convert(inWindow, from: nil) } ?? inWindow
        guard let hit = readerView.hitTest(point), hit.isDescendant(of: view) else { return }
        window.makeFirstResponder(view)   // → onFocus → that half becomes current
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
        // The other half of a split stays loaded however long ago it was used.
        for stale in recentTabs.dropFirst(Self.loadedTabLimit) where stale !== splitPartner { stale.unloadView() }
    }

    private func reloadTabStrip() {
        readerView.tabStrip.update(titles: tabs.map(\.title),
                                   toolTips: tabs.map(\.url.path),
                                   selectedIndex: selectedIndex,
                                   partnerIndex: splitPartner.flatMap { partner in tabs.firstIndex { $0 === partner } })
    }

    /// Tab number from the "Go to Tab" menu: 1–8 are positions, 9 means the last tab.
    private func tabIndex(forNumber number: Int) -> Int? {
        if number == 9 { return tabs.isEmpty ? nil : tabs.count - 1 }
        return tabs.indices.contains(number - 1) ? number - 1 : nil
    }

    // MARK: Recent-tab switching (⌃⇥)
    //
    // With "quick tap goes to the last active tab" on (Settings, default): a quick ⌃⇥ (⌃ let go within the set
    // time, 200 ms by default) jumps to the previously active tab, so tapping toggles between two tabs. Keep ⌃
    // held past that and it goes to the next tab down the sidebar instead; each further ⇥ goes one more down
    // (⌃⇧⇥ one up), wrapping around, and the tab you're on when ⌃ is let go stays. ⇥ pressed again before the
    // time is up counts as walking too (two taps = two tabs down).
    // With it off: every ⌃⇥ goes straight to the next tab down the sidebar (⌃⇧⇥ up), no waiting.

    /// Modifier keys that, while held, keep a recent-tab switch going (⌃ by default).
    private static var holdModifiers: NSEvent.ModifierFlags {
        var held: NSEvent.ModifierFlags = []
        for command in [Commands.recentTab, Commands.recentTabReverse] {
            if let shortcut = ShortcutStore.shared.shortcut(for: command) { held.formUnion(shortcut.modifiers) }
        }
        return held.intersection([.command, .control, .option])
    }

    /// ⌃⇥ (`step` 1) or ⌃⇧⇥ (-1). (Not private: checks call it, as the menu would.)
    func stepRecentSwitch(by step: Int) {
        guard tabs.count > 1, let current = selectedTab else { return }
        let quickTapGoesBack = Preferences.quickTapGoesBack
        // Chosen from the menu, or a shortcut without a held modifier: at once (the previous tab, or the next
        // one down the sidebar with quick taps off).
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        guard NSApp.currentEvent?.type == .keyDown, !flags.isDisjoint(with: Self.holdModifiers) else {
            finishRecentSwitch()
            if quickTapGoesBack {
                showPreviousTab()
            } else if let index = tabIndex(steps: step, from: current) {
                show(index)
            }
            if let tab = selectedTab { markRecent(tab) }
            return
        }
        guard var walk = recentSwitch else {
            watchForModifierRelease()
            if quickTapGoesBack {
                // The first ⇥: wait to see whether ⌃ is let go quickly.
                recentSwitch = (current, step, true)
                perform(#selector(startSidebarWalk), with: nil, afterDelay: Self.quickTapTime)
            } else {
                recentSwitch = (current, step, false)   // straight down the sidebar
                showWalk()
            }
            return
        }
        walk.steps += step          // a ⇥ while still waiting starts the walk too (two taps = two tabs)
        walk.pending = false
        recentSwitch = walk
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(startSidebarWalk), object: nil)
        showWalk()
    }

    /// ⌃ is still held after the quick-tap time: go down (or up) the sidebar.
    @objc private func startSidebarWalk() {
        guard var walk = recentSwitch, walk.pending else { return }
        walk.pending = false
        recentSwitch = walk
        showWalk()
    }

    /// Shows the tab `steps` places down the sidebar from where the walk started (wrapping around).
    private func showWalk() {
        guard let walk = recentSwitch, let index = tabIndex(steps: walk.steps, from: walk.start) else { return }
        show(index)
    }

    /// The tab `steps` places down the sidebar from `tab` (wrapping around). In a split, the other half's tab is
    /// passed over: ⌃⇥ changes only the half you're in, never moves you to the other one (⌥⌘\ does that). Nil when
    /// there's no other tab to go to.
    func tabIndex(steps: Int, from tab: ReaderTab) -> Int? {
        let walkable = tabs.filter { $0 !== splitPartner }
        guard walkable.count > 1, let start = walkable.firstIndex(where: { $0 === tab }) else { return nil }
        let target = walkable[((start + steps) % walkable.count + walkable.count) % walkable.count]
        return tabs.firstIndex { $0 === target }
    }

    /// Shows the previously active tab: the most recent one that isn't on screen (in a split, not the other half's
    /// tab either, so a quick ⌃⇥ stays in the half you're in). None used yet (tabs opened together and never shown):
    /// the next one down the sidebar.
    private func showPreviousTab() {
        guard let current = selectedTab else { return }
        if let previous = recentTabs.first(where: { $0 !== current && $0 !== splitPartner }),
           let index = tabs.firstIndex(where: { $0 === previous }) {
            show(index)
        } else if let index = tabIndex(steps: 1, from: current) {
            show(index)
        }
    }

    private func watchForModifierRelease() {
        recentSwitchMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let released = event.type == .flagsChanged
                && event.modifierFlags.isDisjoint(with: MainActor.assumeIsolated { Self.holdModifiers })
            if released {
                MainActor.assumeIsolated { self?.finishRecentSwitch(letGo: true) }   // a quick tap goes back
            } else if event.type != .flagsChanged {
                MainActor.assumeIsolated { self?.finishRecentSwitch() }              // a click: just stop
            }
            return event
        }
    }

    /// Ends a ⌃⇥: the tab on screen becomes the most recent one. `letGo` (⌃ released) while still waiting means
    /// it was a quick tap: go to the previous tab first. Anything else (a click, a tab closing) just stops.
    private func finishRecentSwitch(letGo: Bool = false) {
        guard let walk = recentSwitch else { return }
        recentSwitch = nil
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(startSidebarWalk), object: nil)
        if let monitor = recentSwitchMonitor {
            NSEvent.removeMonitor(monitor)
            recentSwitchMonitor = nil
        }
        if letGo, walk.pending { showPreviousTab() }
        readerView.releaseTitle()   // the walked-to tab's name fades after the usual moment
        if let tab = selectedTab { markRecent(tab) }
    }

    // MARK: Menu actions (found through the responder chain)
    //
    // Tab commands act only when this window is the key window. When a panel such as About is in
    // front, this window is still the "main" window and AppKit would route ⌘W / ⌘1 here.

    var isKey: Bool { window?.isKeyWindow == true }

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

    // MARK: Search bar (⌘K, and ⌘L for windows)

    /// Opens the search bar over this window (or closes it when it's already open).
    @objc func searchTabs(_ sender: Any?) {
        guard isKey else { return }
        if readerView.overlay != nil {
            closeTabSearch(restoreFocus: true)
            return
        }
        openSearch(forSplit: false)
    }

    /// ⌘L: the same bar, listing the reader windows. Pressed again it closes; over the ⌘K list it switches lists.
    @objc func searchWindows(_ sender: Any?) {
        guard isKey else { return }
        if readerView.overlay != nil, searchMode == .windows {
            closeTabSearch(restoreFocus: true)
            return
        }
        openWindowSearch()
    }

    /// Shows the search bar: to switch to a tab (⌘K) or to choose the other half of a split (⇧⌘\).
    /// No key-window check: the checks call this directly.
    func openSearch(forSplit: Bool) {
        FolderLibrary.shared.refresh()   // in the background; the open list updates if it finds something new
        let (candidates, targets) = searchCandidates()
        showSearch(forSplit ? .split : .tabs, candidates, targets,
                   placeholder: forSplit ? "Open a PDF in the other half" : "Search tabs and PDFs")
    }

    /// Shows the search bar listing the reader windows (⌘L). No key-window check: the checks call this directly.
    func openWindowSearch() {
        let (candidates, targets) = windowCandidates()
        showSearch(.windows, candidates, targets, placeholder: "Search windows")
    }

    private func showSearch(_ mode: SearchMode, _ candidates: [TabSearchCandidate], _ targets: [SearchTarget],
                            placeholder: String, selecting: Int? = nil, nothingToSearch: String? = nil) {
        finishRecentSwitch()
        let search = tabSearch ?? makeTabSearch()
        searchTargets = targets
        searchMode = mode
        search.setPlaceholder(placeholder)
        readerView.overlay = search
        search.begin(candidates, selecting: selecting, nothingToSearch: nothingToSearch)
        search.focusField()
    }

    // MARK: Search contents, bookmarks and highlights (⌘;)

    /// ⌘;: a bar in ⌘K's look over this PDF's bookmarks, highlights and notes, and contents (the half you're in). Pressed again it closes;
    /// over another list it switches.
    @objc func searchContentsAndBookmarks(_ sender: Any?) {
        guard isKey else { return }
        if readerView.overlay != nil, searchMode == .contents {
            closeTabSearch(restoreFocus: true)
            return
        }
        openContentsSearch()
    }

    /// No key-window check: the checks call this directly.
    func openContentsSearch() {
        guard let tab = selectedTab else { return }
        window?.makeFirstResponder(nil)   // what's being typed (a rename, a note) is saved first, so it's listed as typed
        let (candidates, targets, current) = contentsCandidates(for: tab)
        showSearch(.contents, candidates, targets, placeholder: "Search contents, bookmarks and highlights of “\(tab.title)”",
                   selecting: current, nothingToSearch: "This PDF has no table of contents, bookmarks or highlights.")
    }

    /// The tab's bookmarks, then its highlights and notes in page order, then every contents entry in book order (a
    /// sub-section says which chapter it's in), and
    /// the index of the entry being read (highlighted first, so ↑↓ go to its neighbours).
    private func contentsCandidates(for tab: ReaderTab) -> ([TabSearchCandidate], [SearchTarget], Int?) {
        var candidates: [TabSearchCandidate] = []
        var targets: [SearchTarget] = []
        let document = tab.document
        for bookmark in tab.bookmarks {
            let page = document.page(at: bookmark.position.page)
            candidates.append(TabSearchCandidate(title: bookmark.name, folder: "", kind: .bookmark, recency: 0, isCurrent: false,
                                                 trailing: document.pageLabel(at: bookmark.position.page)))
            targets.append(SearchTarget(destination: page.map { PDFDestination(page: $0, at: NSPoint(x: bookmark.position.x, y: bookmark.position.y)) }))
        }
        // Highlights (the text; the note shows under it) and free notes, in page order.
        if let file = HighlightStore.shared.file(for: tab.bookmarkKey) {
            func rotation(_ page: Int) -> Int { document.page(at: page)?.rotation ?? 0 }
            let items = HighlightLogic.inPageOrder(file.highlights.map(HighlightItem.highlight) + file.notes.map(HighlightItem.note),
                                                   rotation: rotation)
            for item in items {
                let page = document.page(at: item.page)
                let position = item.jumpPosition(rotation: rotation(item.page), box: page?.bounds(for: .cropBox) ?? .zero)
                // Cut short: every candidate's title and folder are folded again on each keystroke.
                let note = item.noteText.map { String(HighlightExport.oneLine($0).prefix(160)) }
                switch item {
                case .highlight(let highlight):
                    candidates.append(TabSearchCandidate(title: String(HighlightExport.oneLine(highlight.text).prefix(160)), folder: note ?? "", kind: .highlight,
                                                         recency: 0, isCurrent: false, detail: note ?? "", trailing: document.pageLabel(at: item.page)))
                case .note:
                    candidates.append(TabSearchCandidate(title: note ?? "Empty note", folder: "", kind: .note, recency: 0, isCurrent: false,
                                                         detail: "Note", trailing: document.pageLabel(at: item.page)))
                }
                targets.append(SearchTarget(destination: page.map { PDFDestination(page: $0, at: NSPoint(x: position.x, y: position.y)) }))
            }
        }
        var entries: [(item: PDFOutline, chapter: String?)] = []
        func collect(_ parent: PDFOutline, chapter: String?) {
            for i in 0..<parent.numberOfChildren {
                guard let item = parent.child(at: i) else { continue }
                entries.append((item, chapter))
                collect(item, chapter: chapter ?? item.displayLabel)
            }
        }
        if let root = tab.contents.root { collect(root, chapter: nil) }
        var current: Int?
        let lines = tab.pdfView?.readingLines ?? []   // the entry the contents panel highlights
        let reading = tab.contents.root == nil || lines.isEmpty ? nil : tab.contents.index.entry(lines: lines)
        for (order, entry) in entries.enumerated() {
            if entry.item === reading { current = candidates.count }
            candidates.append(TabSearchCandidate(
                title: entry.item.displayLabel, folder: entry.chapter ?? "", kind: .chapter, recency: UInt64(entries.count - order),
                isCurrent: false, detail: entry.chapter.map { "in \($0)" } ?? "", trailing: entry.item.target?.page?.label))
            targets.append(SearchTarget(destination: entry.item.target, action: entry.item.action))
        }
        return (candidates, targets, current)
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
            // A tab in another window says which one, after its folder (whose end says the most when it's cut).
            let elsewhere = reader === self ? nil : " · in \(reader.searchName)"
            for tab in reader.tabs {
                openFiles.insert(tab.url.resolvingSymlinksInPath().path)
                let folder = TabSearchCandidate.folder(of: tab.url)
                candidates.append(TabSearchCandidate(
                    title: tab.title, folder: folder, kind: .tab,
                    recency: tab.lastUsed, isCurrent: reader === self && tab === selectedTab,
                    detail: elsewhere.map { folder + $0 }))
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
        // PDFs in the search folders (Settings), as of the last scan.
        for pdf in FolderLibrary.shared.current where !openFiles.contains(pdf.url.path) {
            openFiles.insert(pdf.url.path)
            candidates.append(TabSearchCandidate(
                title: pdf.url.deletingPathExtension().lastPathComponent, folder: TabSearchCandidate.folder(of: pdf.url),
                kind: .folder, recency: UInt64(max(0, pdf.modified.timeIntervalSince1970)), isCurrent: false))
            targets.append(SearchTarget(recentURL: pdf.url))
        }
        return (candidates, targets)
    }

    /// Every reader window, found by its name (or the PDF on screen) or by the names of its tabs. The window used
    /// most recently comes first, this one last.
    private func windowCandidates() -> ([TabSearchCandidate], [SearchTarget]) {
        let readers = (NSApp.delegate as? AppDelegate)?.readerControllers ?? [self]
        let candidates = readers.map { reader in
            let titles = reader.tabs.map(\.title)
            let count = titles.count == 1 ? "1 tab" : "\(titles.count) tabs"
            return TabSearchCandidate(
                title: reader.name ?? reader.selectedTab?.title ?? "Lookup", folder: titles.joined(separator: ", "),
                kind: .window, recency: reader.tabs.map(\.lastUsed).max() ?? 0, isCurrent: reader === self,
                detail: "\(count): " + titles.joined(separator: ", "))
        }
        return (candidates, readers.map { SearchTarget(reader: $0) })
    }

    /// How other windows' tabs in ⌘K say where they are: the window's name, or the PDF it shows.
    private var searchName: String {
        name ?? selectedTab.map { "the \($0.title) window" } ?? "another window"
    }

    /// A folder scan finished while the search bar is open: show what it found, keeping what's typed.
    @objc private func folderLibraryChanged(_ notification: Notification) {
        guard readerView.overlay != nil, searchMode == .tabs || searchMode == .split, let search = tabSearch else { return }
        let (candidates, targets) = searchCandidates()
        searchTargets = targets
        search.replaceCandidates(candidates)
    }

    /// Acts on the result at `index` of the open search, as if it had been chosen (also used by the checks).
    func chooseSearchResult(_ index: Int) {
        guard searchTargets.indices.contains(index) else { return }
        let target = searchTargets[index]
        let mode = searchMode
        closeTabSearch(restoreFocus: true)
        switch mode {
        case .split:
            chooseForSplit(target)
        case .contents:
            guard let view = selectedTab?.pdfView else { return }
            view.recordingJump {
                if let destination = target.destination { view.go(to: destination) } else if let action = target.action { view.perform(action) }
            }
        case .windows:
            // The window may have closed meanwhile; then there's nothing to do.
            guard let reader = target.reader, !reader.isClosed, reader !== self else { return }
            reader.bringToFront()
        case .tabs:
            if let url = target.recentURL {
                (NSApp.delegate as? AppDelegate)?.open([url], in: self)
                return
            }
            // The tab may have closed meanwhile; then there's nothing to do.
            guard let tab = target.tab, let reader = target.reader,
                  let tabIndex = reader.tabs.firstIndex(where: { $0 === tab }) else { return }
            reader.selectTab(at: tabIndex)
            if reader !== self { reader.bringToFront() }   // a tab in another window: go to that window
        }
    }

    /// Makes this window the front one, out of the Dock if it was minimized.
    func bringToFront() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        showWindow(nil)
    }

    /// Takes the search bar away. With `restoreFocus`, keys go back to the page.
    func closeTabSearch(restoreFocus: Bool) {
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
        closeTabSearch(restoreFocus: !focus)   // the find bar takes the keys only with focus; otherwise the page does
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

    // MARK: Scanned books' text (OCR)

    /// Shows `document` (a scanned book's text copy, or its original again) in every tab of this window whose
    /// original is `source`, each at the same spot. An open find bar on one of them opens again with its query.
    func switchDocument(of source: PDFDocument, to document: PDFDocument) {
        let affected = tabs.filter { $0.source === source && $0.document !== document }
        guard !affected.isEmpty else { return }
        let findTab = find?.tab
        let reopensFind = findTab.map { tab in affected.contains { $0 === tab } } ?? false
        if reopensFind { find?.close(restoreFocus: false) }
        let onScreen = [selectedTab, splitPartner].compactMap { $0 }.contains { tab in affected.contains { $0 === tab } }
        for tab in affected { tab.useDocument(document) }
        if onScreen, selectedIndex >= 0 { show(selectedIndex) }
        if reopensFind, let findTab, findTab.pdfView != nil { find?.open(findTab, focus: false, keepingPlace: true) }
    }

    /// Every tab of this window reading `oldURL` reads `newURL` instead (a kept copy: Save a Copy of a PDF in a
    /// temporary folder), showing `document`, each at the same spot. An open find bar opens again with its query.
    func moveTabs(from oldURL: URL, to newURL: URL, document: PDFDocument) {
        let oldPath = oldURL.standardizedFileURL.path
        let affected = tabs.filter { $0.url.standardizedFileURL.path == oldPath }
        guard !affected.isEmpty else { return }
        let findTab = find?.tab
        let reopensFind = findTab.map { tab in affected.contains { $0 === tab } } ?? false
        if reopensFind { find?.close(restoreFocus: false) }
        let onScreen = [selectedTab, splitPartner].compactMap { $0 }.contains { tab in affected.contains { $0 === tab } }
        let oldSources = affected.map(\.source)
        for tab in affected { tab.moveFile(to: newURL, document: document) }
        for source in oldSources where !tabs.contains(where: { $0.source === source }) { readerView.contentsPanel.forget(source) }
        // Undo steps for bookmarks and highlights name the file they were made in: they'd now act on the old one.
        window?.undoManager?.removeAllActions()
        if onScreen, selectedIndex >= 0 { show(selectedIndex) } else { reloadTabStrip() }
        if reopensFind, let findTab, findTab.pdfView != nil { find?.open(findTab, focus: false, keepingPlace: true) }
    }

    // MARK: Split view (⌘\, ⇧⌘\, ⌥⌘\)

    /// Splits the window with the previously used tab, or ends the split (both tabs stay open).
    @objc func toggleSplitView(_ sender: Any?) {
        guard isKey else { return }
        toggleSplit()
    }

    /// Asks which PDF goes in the other half (the ⌘K list), then splits.
    @objc func splitWithChosenPDF(_ sender: Any?) {
        guard isKey else { return }
        if readerView.overlay != nil {
            closeTabSearch(restoreFocus: true)
            return
        }
        openSearch(forSplit: true)
    }

    /// Opens the PDF you're reading in the other half too (View ▸ Open in Split View).
    @objc func openInSplitView(_ sender: Any?) {
        guard isKey, let current = selectedTab else { return }
        openInSplit(current)
    }

    /// From a page's or a tab's right-click menu (the tag is the tab's place).
    @objc func openTabInSplitFromMenu(_ sender: NSMenuItem) {
        guard tabs.indices.contains(sender.tag) else { return }
        openInSplit(tabs[sender.tag])
    }

    /// Whether Open in Split View would change anything for `tab`: not for the tab already in the other half, nor
    /// for the current one when the other half already shows its PDF.
    func canOpenInSplit(_ tab: ReaderTab) -> Bool {
        guard tabs.contains(where: { $0 === tab }), let current = selectedTab else { return false }
        if tab === splitPartner { return false }
        if tab === current { return splitPartner?.source !== current.source }
        return true
    }

    /// Puts `tab`'s PDF in the other half: the current tab is shown twice (a second tab for it, at the same spot);
    /// another tab of this window goes beside the current one. A tab the other half showed stays open. No
    /// key-window check: the checks call this directly.
    func openInSplit(_ tab: ReaderTab) {
        guard canOpenInSplit(tab) else { return }
        split(with: tab === selectedTab ? duplicate(tab) : tab)
    }

    /// Moves to the other half of a split.
    @objc func switchSplitHalf(_ sender: Any?) {
        guard isKey, let partner = splitPartner, let index = tabs.firstIndex(where: { $0 === partner }) else { return }
        selectTab(at: index)
    }

    /// Swaps the two halves' places. The divider stays put and the reader stays in the same PDF.
    @objc func swapSplitHalves(_ sender: Any?) {
        guard isKey else { return }
        swapHalves()
    }

    /// No key-window check: the divider's swap button and the checks call this directly.
    func swapHalves() {
        guard splitPartner != nil else { return }
        focusedFirst.toggle()
        show(selectedIndex)
    }

    /// ⌘\: splits with the tab used before this one (with a single tab, the same PDF twice), or un-splits.
    /// No key-window check: the checks call this directly.
    func toggleSplit() {
        if splitPartner != nil {
            unsplit()
            return
        }
        guard let current = selectedTab else { return }
        split(with: recentTabs.first { $0 !== current } ?? duplicate(current))
    }

    /// Shows `partner` in the other half (a new split puts the current tab first: left or top).
    func split(with partner: ReaderTab) {
        guard let current = selectedTab, partner !== current, tabs.contains(where: { $0 === partner }) else { return }
        finishRecentSwitch()
        if splitPartner == nil { focusedFirst = true }
        splitPartner = partner
        markRecent(partner)
        markRecent(current)   // the current tab stays the most recent
        show(selectedIndex)
    }

    /// Ends the split: the half the reader is in fills the window, the other tab stays open.
    func unsplit() {
        guard splitPartner != nil else { return }
        splitPartner = nil
        show(selectedIndex)
    }

    /// Puts a reopened window's split back.
    func restoreSplit(focused: ReaderTab, partner: ReaderTab, focusedFirst: Bool) {
        guard let index = tabs.firstIndex(where: { $0 === focused }) else { return }
        selectTab(at: index)
        split(with: partner)
        self.focusedFirst = focusedFirst
        show(selectedIndex)
    }

    /// A second tab for the same PDF, right after `tab` (so one PDF can be in both halves). It shares the
    /// loaded document and starts where `tab` is (or at `position`).
    @discardableResult
    func duplicate(_ tab: ReaderTab, at position: ReadingPosition? = nil) -> ReaderTab {
        let copy = ReaderTab(url: tab.url, document: tab.document, position: position ?? tab.position)
        let index = (tabs.firstIndex { $0 === tab } ?? tabs.count - 1) + 1
        tabs.insert(copy, at: index)
        if index <= selectedIndex { selectedIndex += 1 }
        reloadTabStrip()
        return copy
    }

    /// ⇧⌘\ chose a result: put it in the other half.
    private func chooseForSplit(_ target: SearchTarget) {
        if let url = target.recentURL {
            guard let document = (NSApp.delegate as? AppDelegate)?.loadDocument(url) else { return }
            let tab = ReaderTab(url: url.standardizedFileURL, document: document)
            tabs.append(tab)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            split(with: tab)
            return
        }
        guard let tab = target.tab, let reader = target.reader else { return }   // closed meanwhile
        if reader === self, tab !== selectedTab {
            split(with: tab)
        } else {
            split(with: duplicate(tab))   // the current PDF, or one open in another window: a tab for it here
        }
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

    /// ⌥⌘G: type a page number to go to (in the half you're in).
    @objc func goToPageNumber(_ sender: Any?) {
        guard isKey else { return }
        closeTabSearch(restoreFocus: true)   // over the ⌘K bar the box would take the keys out from under it
        selectedTab?.pdfView?.beginPageEntry()
    }

    // MARK: Zoom

    /// ⌘0: the whole page in view, in the half you're in.
    @objc func fitPageInView(_ sender: Any?) {
        guard isKey else { return }
        selectedTab?.pdfView?.fitPage()
    }

    /// View ▸ Page Layout: one of the four layouts (the item's tag is its place in `PageLayout.allCases`), in the
    /// half you're in.
    @objc func setPageLayout(_ sender: NSMenuItem) {
        guard isKey, PageLayout.allCases.indices.contains(sender.tag) else { return }
        selectedTab?.pdfView?.setPageLayout(PageLayout.allCases[sender.tag])
    }

    /// View ▸ Page Layout ▸ Cover Alone (two pages only).
    @objc func toggleCoverAlone(_ sender: Any?) {
        guard isKey, let view = selectedTab?.pdfView, view.pageLayout.isTwoPages else { return }
        view.setCoverAlone(!view.displaysAsBook)
    }

    // MARK: Bookmarks (Bookmarks.swift)

    /// ⌘D: marks the spot at the top of the window, in the half you're in.
    @objc func addBookmark(_ sender: Any?) {
        guard isKey else { return }
        addBookmarkHere()
    }

    /// Marks the spot (nothing new if it's already marked); the title banner says which. No key-window check: the
    /// checks call this directly. Returns whether a bookmark was added.
    @discardableResult
    func addBookmarkHere() -> Bool {
        guard let tab = selectedTab, let position = tab.pdfView?.readingPosition else { return false }
        if let existing = tab.bookmarks.first(where: { $0.isAt(position) }) {
            readerView.flashTitle("Already bookmarked: \(existing.name)")
            return false
        }
        let bookmark = Bookmark(name: tab.bookmarkName(at: position, lines: tab.pdfView?.readingLinesBelowTop ?? []), position: position)
        BookmarkStore.shared.add(bookmark, for: tab.bookmarkKey)
        readerView.flashTitle("Bookmarked: \(bookmark.name)")
        return true
    }

    /// Go ▸ Bookmarks ▸ one of them (the item's tag is its place in the tab's bookmarks).
    @objc func goToBookmark(_ sender: NSMenuItem) {
        guard isKey, let list = selectedTab?.bookmarks, list.indices.contains(sender.tag) else { return }
        go(to: list[sender.tag])
    }

    /// Where Next / Previous Bookmark last went: the bookmark and where the view landed, in `bookmarkStepTab`.
    private var lastBookmarkStep: (id: String, landed: ReadingPosition)?
    private weak var bookmarkStepTab: ReaderTab?

    /// Goes to `bookmark` in the half you're in, as a jump ⌘[ can undo.
    func go(to bookmark: Bookmark) {
        guard let view = selectedTab?.pdfView else { return }
        view.recordingJump { view.go(to: bookmark.position, applyingScale: false) }
    }

    @objc func nextBookmark(_ sender: Any?) {
        guard isKey else { return }
        stepBookmark(forward: true)
    }

    @objc func previousBookmark(_ sender: Any?) {
        guard isKey else { return }
        stepBookmark(forward: false)
    }

    /// The next bookmark after the spot at the top of the window (or the one before it); a beep at the end.
    /// Going to a bookmark doesn't always put it at the top (a page shown whole, the right page of a spread, the end
    /// of the PDF), so while the view is still where the last step left it, the next step counts from that
    /// bookmark; and one that wouldn't move the view at all is passed over.
    func stepBookmark(forward: Bool) {
        guard let tab = selectedTab, let view = tab.pdfView, let here = view.readingPosition else { return }
        let list = tab.bookmarks
        var ahead: [Bookmark]
        if let last = lastBookmarkStep, bookmarkStepTab === tab, !last.landed.isFar(from: here),
           let index = list.firstIndex(where: { $0.id == last.id }) {
            ahead = forward ? Array(list[(index + 1)...]) : list[..<index].reversed()
        } else {
            ahead = forward ? list.filter { here.comesBefore($0.position, rotation: view.rotation(ofPage: $0.position.page)) }
                : list.filter { $0.position.comesBefore(here, rotation: view.rotation(ofPage: $0.position.page)) }.reversed()
        }
        for target in ahead {
            go(to: target)
            if let landed = view.readingPosition, landed.isFar(from: here) {
                lastBookmarkStep = (target.id, landed)
                bookmarkStepTab = tab
                return
            }
        }
        NSSound.beep()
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
        splitPartner = nil
        let closing = tabs.filter { $0 !== kept }
        for tab in closing {
            RecentlyClosed.shared.add(.tab(tab.saved))   // each comes back with its own ⇧⌘T
            tab.unloadView()                             // free their pages, as closeTab(at:) does
        }
        tabs = [kept]
        recentTabs = [kept]
        for tab in closing where tab.source !== kept.source { readerView.contentsPanel.forget(tab.source) }   // as removeTab
        selectTab(at: 0)
        stopReadingIfClosed(closing.map(\.url))
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard tabs.indices.contains(sender.tag) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([tabs[sender.tag].url])
    }

    // MARK: Windows (⌃W, Name Window…, ⌃⇧W, Merge Window With)
    //
    // A tab moves between windows as itself (its place, zoom, history, find query and table of contents go
    // with it); only its page view is let go and remade in the new window. Moving isn't closing: ⇧⌘T doesn't
    // list it, and a window emptied by a merge closes without being listed either.

    /// The name given with Window ▸ Name Window…, used instead of the PDF's name in the Window menu and
    /// Mission Control. Nil: the window is called after the PDF on screen.
    private(set) var name: String?

    /// Names the window (blank or nil: back to the PDF's name). No key-window check: the checks call this.
    func setName(_ newName: String?) {
        let trimmed = newName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = trimmed.isEmpty ? nil : trimmed
        updateWindowTitle()
    }

    private func updateWindowTitle() {
        window?.title = name ?? selectedTab?.url.lastPathComponent ?? "Lookup"
    }

    /// How Merge Window With lists this window: its name (or its PDF's) and how many other tabs it has.
    var menuLabel: String {
        let title = name ?? selectedTab?.url.lastPathComponent ?? "Lookup"
        let more = tabs.count - 1
        return more < 1 ? title : "\(title) + \(more) \(more == 1 ? "tab" : "tabs")"
    }

    /// The other open reader windows, front to back (minimized ones last).
    var otherReaders: [ReaderWindowController] {
        ((NSApp.delegate as? AppDelegate)?.readersFrontToBack ?? []).filter { $0 !== self }
    }

    @objc func openTabInNewWindow(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        moveToNewWindow(tab)
    }

    /// From the right-click menu of a page or of a tab in the list.
    @objc private func openTabInNewWindowFromMenu(_ sender: NSMenuItem) {
        guard tabs.indices.contains(sender.tag) else { return }
        moveToNewWindow(tabs[sender.tag])
    }

    /// Moves `tab` into a new window of its own (not a window's only tab). No key-window check: the checks call this.
    func moveToNewWindow(_ tab: ReaderTab) {
        (NSApp.delegate as? AppDelegate)?.moveToNewWindow(tab, from: self)
    }

    /// Takes `tab` out of this window, for another window to `adopt`. In a split, the other half fills the window.
    @discardableResult
    func take(_ tab: ReaderTab) -> Bool {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return false }
        removeTab(at: index)
        return true
    }

    /// Takes out every tab, for another window to `adopt`, and closes this window.
    func takeAllTabs() -> [ReaderTab] {
        window?.makeFirstResponder(nil)   // ends a rename in the bookmark list, keeping what's typed
        finishRecentSwitch()
        let taken = tabs
        taken.forEach { $0.unloadView() }
        tabs = []
        recentTabs = []
        splitPartner = nil
        selectedIndex = -1
        readerView.setPages(focused: nil, other: nil, focusedFirst: true)
        updateContentsPanel()   // stops following the page that left
        window?.close()
        return taken
    }

    /// Adds tabs from other windows after this window's own, and shows `selecting` (else the tab on screen stays,
    /// split and all).
    func adopt(_ moved: [ReaderTab], selecting: ReaderTab? = nil) {
        guard !moved.isEmpty else { return }
        finishRecentSwitch()
        closeTabSearch(restoreFocus: true)   // its results say where the tabs were
        tabs.append(contentsOf: moved)
        recentTabs.append(contentsOf: moved.sorted { $0.lastUsed > $1.lastUsed })
        if let selecting, let index = tabs.firstIndex(where: { $0 === selecting }) {
            selectTab(at: index)
        } else if selectedTab == nil {
            selectTab(at: 0)
        } else {
            reloadTabStrip()
        }
    }

    /// Asks for a name in a sheet. Left empty, the window goes back to its PDF's name.
    @objc func nameThisWindow(_ sender: Any?) {
        guard isKey, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Name Window"
        alert.informativeText = "Leave it empty to call the window after the PDF you’re reading."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        field.stringValue = name ?? ""
        field.placeholderString = selectedTab?.url.lastPathComponent
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.setName(field.stringValue)
        }
    }

    @objc func mergeAllReaderWindows(_ sender: Any?) {
        guard isKey else { return }
        merge(otherReaders)
    }

    /// An item of Window ▸ Merge Window With (its tag is that window's number).
    @objc func mergeChosenWindow(_ sender: NSMenuItem) {
        guard isKey, let other = otherReaders.first(where: { $0.window?.windowNumber == sender.tag }) else { return }
        merge([other])
    }

    /// The action of the Merge Window With item itself, which only opens its list: it's there so the item is greyed
    /// out when there's no other window.
    @objc func mergeWindowList(_ sender: Any?) {}

    /// Brings every tab of `others` into this window, after its own tabs, front window first; those windows
    /// close. This window keeps its name, its split and the tab on screen. No key-window check: the checks call this.
    func merge(_ others: [ReaderWindowController]) {
        adopt(others.filter { $0 !== self && !$0.isClosed }.flatMap { $0.takeAllTabs() })
    }

    /// Added at the top of a page's right-click menu.
    func pageMenuItems(for tab: ReaderTab) -> [NSMenuItem] {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return [] }
        return [(Commands.openInSplit.title, #selector(openTabInSplitFromMenu(_:))),
                (Commands.openInNewWindow.title, #selector(openTabInNewWindowFromMenu(_:)))].map { title, action in
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            return item
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return true }
        if let state = validateTextItem(item) { return state }
        switch action {
        case #selector(closeTab(_:)):
            return isKey ? selectedTab != nil : NSApp.keyWindow != nil
        case #selector(switchToRecentTab(_:)), #selector(switchToRecentTabReverse(_:)):
            let reverse = action == #selector(switchToRecentTabReverse(_:))
            item.title = Preferences.quickTapGoesBack
                ? (reverse ? "Switch to Recent Tab (Reverse)" : "Switch to Recent Tab")
                : (reverse ? "Cycle to Previous Tab" : "Cycle to Next Tab")
            return isKey && tabs.count > 1
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)):
            return isKey && tabs.count > 1
        case #selector(selectTabByNumber(_:)):
            return isKey && tabIndex(forNumber: item.tag) != nil
        case #selector(closeOtherTabs(_:)), #selector(openTabInNewWindowFromMenu(_:)):
            return tabs.count > 1
        case #selector(openTabInNewWindow(_:)):
            return isKey && tabs.count > 1
        case #selector(nameThisWindow(_:)), #selector(mergeChosenWindow(_:)):
            return isKey
        case #selector(mergeAllReaderWindows(_:)), #selector(mergeWindowList(_:)):
            return isKey && !otherReaders.isEmpty
        case #selector(searchTabs(_:)), #selector(searchWindows(_:)), #selector(findInPDF(_:)), #selector(findNextMatch(_:)),
             #selector(findPreviousMatch(_:)), #selector(saveCopy(_:)):
            return isKey && selectedTab != nil
        case #selector(findWithSelection(_:)):
            return isKey && selectionForFind != nil
        case #selector(toggleSplitView(_:)):
            item.title = splitPartner == nil ? "Split View With Previous Tab" : "Close Split View"
            return isKey && selectedTab != nil
        case #selector(splitWithChosenPDF(_:)):
            return isKey && selectedTab != nil
        case #selector(openInSplitView(_:)):
            return isKey && selectedTab.map(canOpenInSplit) == true
        case #selector(openTabInSplitFromMenu(_:)):
            return tabs.indices.contains(item.tag) && canOpenInSplit(tabs[item.tag])
        case #selector(switchSplitHalf(_:)), #selector(swapSplitHalves(_:)):
            return isKey && splitPartner != nil
        case #selector(goToPageNumber(_:)):
            return isKey && selectedTab?.pdfView != nil
        case #selector(addBookmark(_:)), #selector(searchContentsAndBookmarks(_:)), #selector(goToBookmark(_:)):
            return isKey && selectedTab?.pdfView != nil
        case #selector(nextBookmark(_:)), #selector(previousBookmark(_:)):
            return isKey && selectedTab?.pdfView != nil && selectedTab?.bookmarks.isEmpty == false
        case #selector(fitPageInView(_:)):
            item.state = selectedTab?.pdfView?.fitsPage == true ? .on : .off
            return isKey && selectedTab?.pdfView != nil
        case #selector(setPageLayout(_:)):
            let current = selectedTab?.pdfView?.pageLayout
            item.state = PageLayout.allCases.indices.contains(item.tag) && PageLayout.allCases[item.tag] == current ? .on : .off
            return isKey && current != nil
        case #selector(toggleCoverAlone(_:)):
            item.state = selectedTab?.pdfView?.displaysAsBook == true ? .on : .off
            return isKey && selectedTab?.pdfView?.pageLayout.isTwoPages == true
        case #selector(goBackInPDF(_:)):
            return isKey && selectedTab?.history.canGoBack == true
        case #selector(goForwardInPDF(_:)):
            return isKey && selectedTab?.history.canGoForward == true
        default:
            return validateHighlightItem(item, action: action) ?? true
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
        readerView.setSplitStacked(Preferences.splitStacked)
        updateContentsPanel()
    }

    // MARK: Window

    func windowDidResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidResignKey(_ notification: Notification) {
        guard !isClosed else { return }   // closing: windowWillClose has ended it all; a slide now would never finish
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
        window?.makeFirstResponder(nil)   // ends a rename in the bookmark list (or any typing), keeping what's typed
        isClosed = true
        watchSplitGestures(false)
        closeTabSearch(restoreFocus: false)
        find?.close(restoreFocus: false)
        finishRecentSwitch()
        readerView.finishAnimations()   // a running slide would keep the view alive
        readerView.dropPeek()           // after it (a peek sliding in ends as an overlay, so the page keeps its size for
                                        // the positions saved below); not slid away, as that slide would keep the view too
        saveFrame()
        // ⇧⌘T brings back a closed window whole (closing its last tab already recorded that tab).
        if tabs.count == 1 {
            RecentlyClosed.shared.add(.tab(tabs[0].saved))
        } else if tabs.count > 1 {
            RecentlyClosed.shared.add(.window(saved))
        }
        tabs.forEach { $0.unloadView() } // free every tab's pages, as closeTab(at:) does
        stopReadingIfClosed(tabs.map(\.url))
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

    func tabStrip(_ strip: TabStripView, moveTabFrom from: Int, to: Int) {
        moveTab(from: from, to: to)
    }

    func tabStripDidRequestOpen(_ strip: TabStripView) {
        (NSApp.delegate as? AppDelegate)?.runOpenPanel(into: self)
    }

    func tabStrip(_ strip: TabStripView, menuForTabAt index: Int) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("Close Tab", #selector(closeTabFromMenu(_:))),
                                ("Close Other Tabs", #selector(closeOtherTabs(_:))),
                                (Commands.openInSplit.title, #selector(openTabInSplitFromMenu(_:))),
                                (Commands.openInNewWindow.title, #selector(openTabInNewWindowFromMenu(_:))),
                                ("Show in Finder", #selector(showInFinder(_:)))] {
            if action == #selector(openTabInSplitFromMenu(_:)) { menu.addItem(.separator()) }
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }
}
