import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// One controller per open PDF window.
    private var readers: [ReaderWindowController] = []
    private var cascadePoint = NSPoint.zero
    private var reportedTiming = false

    func applicationWillFinishLaunching(_ notification: Notification) {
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

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        open(panel.urls)
    }

    func open(_ urls: [URL]) {
        for url in urls { open(url) }
    }

    private func open(_ url: URL) {
        let url = url.standardizedFileURL

        // Already open? Just bring that window forward.
        if let existing = readers.first(where: { $0.url == url }) {
            existing.showWindow(nil)
            return
        }

        guard let document = PDFDocument(url: url) else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t open “\(url.lastPathComponent)”"
            alert.informativeText = "The file isn’t a readable PDF."
            alert.runModal()
            return
        }

        let reader = ReaderWindowController(url: url, document: document)
        reader.onClose = { [weak self, weak reader] in
            self?.readers.removeAll { $0 === reader }
        }
        if let window = reader.window {
            cascadePoint = window.cascadeTopLeft(from: cascadePoint)
        }
        readers.append(reader)
        reader.showWindow(nil)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        reportTimingIfAsked(reader)
    }

    private func reportTimingIfAsked(_ reader: ReaderWindowController) {
        guard !reportedTiming, ProcessInfo.processInfo.environment["LOOKUP_TIMING"] != nil else { return }
        reportedTiming = true
        reader.window?.displayIfNeeded()
        let ms = (CFAbsoluteTimeGetCurrent() - launchStart) * 1000
        let pdf = reader.window?.contentView as? PDFView
        let page = pdf?.currentPage.flatMap { pdf?.document?.index(for: $0) }.map { $0 + 1 } ?? 0
        print(String(format: "Lookup: first window drawn %.0f ms after launch (page %d of %d)",
                     ms, page, pdf?.document?.pageCount ?? 0))
        fflush(stdout)
    }
}
