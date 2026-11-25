import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    /// One controller per reader window; each window holds several PDFs as tabs.
    private var readers: [ReaderWindowController] = []
    private var reportedTiming = false

    /// Reader windows that are open (a closed one leaves the list a moment later, with no tabs).
    var readerControllers: [ReaderWindowController] { readers.filter { !$0.tabs.isEmpty } }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false   // Lookup draws its own tabs
        NSApp.mainMenu = MainMenu.build()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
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

    private func open(_ url: URL, in target: ReaderWindowController?) {
        let url = url.standardizedFileURL

        // Already open? Switch to that tab.
        for reader in readers {
            if let index = reader.indexOfTab(for: url) {
                reader.selectTab(at: index)
                reader.showWindow(nil)
                return
            }
        }

        guard let document = PDFDocument(url: url) else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t open “\(url.lastPathComponent)”"
            alert.informativeText = "The file isn’t a readable PDF."
            alert.runModal()
            return
        }

        let reader = target ?? frontmostReader() ?? makeReader()
        reader.addTab(url: url, document: document)
        reader.showWindow(nil)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        reportTimingIfAsked(reader)
    }

    private func frontmostReader() -> ReaderWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? ReaderWindowController }.first
            ?? readers.last { $0.window?.isVisible == true || $0.window?.isMiniaturized == true }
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
        case #selector(closeTab(_:)):
            return NSApp.keyWindow != nil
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
