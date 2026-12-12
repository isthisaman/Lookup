import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for the blank window (StartView.swift): Lookup started with no PDF shows a reader window with no
// tabs and Open PDF… / Restore Last Session in its middle (not the Open panel); its shortcuts follow Settings; Restore
// shows only with a saved session, says what it brings back and replaces the blank window; a PDF opened fills the same
// window; ⌘K opens over it; a Dock click with no window open brings it back; it's never saved in a session. Also how
// long it takes to show (LOOKUP_TIMING) and what it costs in memory, against the Open panel it replaced. A_PDF and
// B_PDF are PDFs to open (none is passed at launch).
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class BlankHarness {
    var failures = 0, passes = 0
    let app = NSApp.delegate as! AppDelegate
    let env = ProcessInfo.processInfo.environment
    var outDir: String { env["HARNESS_OUT"] ?? "/tmp" }

    var readers: [ReaderWindowController] {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.filter { !$0.isClosed && $0.window?.isVisible == true }
    }
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while !condition() { if Date() > until { return false }; await pause(50) }
        return true
    }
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
    /// The footprint once it stops changing (graphics memory just drawn is counted for a second or two).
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
    /// The window's picture over its black background (for looking at; PDF pages don't show this way).
    func snapshot(_ reader: ReaderWindowController, _ name: String) {
        guard let view = reader.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size, flipped: false) { rect in
            Theme.content.setFill(); rect.fill()
            rep.draw(in: rect)
            return true
        }
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    }

    func run() async {
        guard let aPDF = env["A_PDF"], let bPDF = env["B_PDF"] else {
            print("ABORT  expected A_PDF and B_PDF"); failures += 1; finish(); return
        }
        _ = await wait(5) { !readers.isEmpty }
        await pause(300)

        // Started with no PDF: the blank window, not the Open panel.
        guard readers.count == 1, let blank = readers.first, let start = blank.readerView.startView else {
            check("started with no PDF: one blank window", false, "\(readers.count) windows"); finish(); return
        }
        check("started with no PDF: one window with no tabs, Open PDF… and Restore Last Session in its middle, no Open panel",
              blank.tabs.isEmpty && blank.showsStart && !NSApp.windows.contains { $0 is NSOpenPanel && $0.isVisible }
              && blank.window?.title == "Lookup")
        let root = blank.readerView
        Preferences.contentsShown = true
        await pause(200)
        check("no sidebar and no contents panel while it has no tabs", root.tabStrip.superview?.isHidden == true
              && root.contentsPanel.isHidden, "contents shown \(Preferences.contentsShown)")
        check("the choices fill the window below the title bar", start.frame.width == root.bounds.width && start.frame.maxY == root.bounds.maxY,
              "\(start.frame) in \(root.bounds)")
        let rowMiddle = start.openRow.frame.midX
        check("…centred", abs(rowMiddle - start.bounds.midX) <= 1 && start.openRow.frame.minY > start.bounds.height * 0.3,
              "Open PDF… at \(start.openRow.frame)")
        check("no saved session: only Open PDF…", start.restoreRow.isHidden && !start.openRow.isHidden)
        check("their current shortcuts", start.openRow.shortcut == "⌘O" && start.restoreRow.shortcut == "⌃⇧T",
              "\(start.openRow.shortcut) \(start.restoreRow.shortcut)")
        snapshot(blank, "blank-1")

        // Shortcuts follow Settings.
        ShortcutStore.shared.set(Shortcut("o", [.command, .shift]), for: Commands.open)
        await pause(100)
        let changed = start.openRow.shortcut
        ShortcutStore.shared.set(Commands.open.defaultShortcut, for: Commands.open)
        await pause(100)
        check("a shortcut changed in Settings shows at once", changed == "⇧⌘O" && start.openRow.shortcut == "⌘O", changed)

        // What it costs, against the Open panel it replaced (shown without blocking, in a quiet window).
        let withBlank = await steadyFootprint(1)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.begin { _ in }
        let withPanel = await steadyFootprint(2)
        panel.cancel(nil)
        await pause(300)
        print(String(format: "      memory: %.1f MB with the blank window; %.1f MB with the Open panel shown", withBlank ?? -1, withPanel ?? -1))
        check("measured the blank window's memory (and the Open panel's)", withBlank != nil && withPanel != nil)

        // ⌘K over it.
        blank.openSearch(forSplit: false)
        await pause(200)
        check("⌘K opens over the blank window", root.overlay != nil && root.startView === start
              && (root.subviews.firstIndex { $0 === root.overlay } ?? 0) > (root.subviews.firstIndex { $0 === start } ?? 0))
        blank.closeTabSearch(restoreFocus: false)
        await pause(100)

        // A PDF opened fills the same window.
        app.open([URL(fileURLWithPath: aPDF)], in: nil)
        await pause(400)
        check("a PDF opened goes into the blank window, which becomes an ordinary window", readers.count == 1 && readers.first === blank
              && blank.tabs.count == 1 && !blank.showsStart && start.superview == nil && root.tabStrip.superview?.isHidden == false,
              "\(readers.count) windows, \(blank.tabs.count) tabs")
        snapshot(blank, "blank-2-opened")
        Preferences.contentsShown = false

        // Its last tab closed, the window goes (as ever); a Dock click then brings a blank window back.
        blank.closeTab(at: 0)
        _ = await wait(2) { readers.isEmpty }
        check("closing its only tab closes the window", readers.isEmpty)
        _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        await pause(300)
        let again = readers.first
        check("a Dock click with no window open shows the blank window again", readers.count == 1 && again?.showsStart == true
              && !NSApp.windows.contains { $0 is NSOpenPanel && $0.isVisible })
        check("…only one of it", app.showStartWindow() === again && readers.count == 1)

        // A saved session: Restore Last Session says what it brings back, and replaces the blank window.
        let saved = [SavedWindow(tabs: [SavedTab(path: aPDF), SavedTab(path: bPDF)], selected: 1, frame: nil)]
        Session.save(saved)
        guard let again, let againStart = again.readerView.startView else { finish(); return }
        againStart.update()
        await pause(100)
        check("with a saved session, Restore Last Session shows what it brings back",
              !againStart.restoreRow.isHidden && againStart.restoreRow.detail == "1 window, 2 tabs", againStart.restoreRow.detail)
        snapshot(again, "blank-3-session")
        app.saveSession()   // what quitting does: the blank window isn't saved over the session
        check("the blank window is never saved as the session", Session.saved == saved)
        againStart.restoreRow.press()
        await pause(600)
        let restored = readers
        check("Restore Last Session brings the session back and the blank window goes", restored.count == 1
              && restored.first?.tabs.map(\.title) == ["a", "b"] && restored.first?.selectedTab?.title == "b" && again.isClosed,
              "\(restored.map { $0.tabs.map(\.title) })")
        check("StartView summary", StartView.summary([saved[0], saved[0]]) == "2 windows, 4 tabs"
              && StartView.summary([SavedWindow(tabs: [SavedTab(path: aPDF)], selected: 0, frame: nil)]) == "1 window, 1 tab")
        finish()
    }

    func finish() {
        print("RESULT \(passes) passed, \(failures) failed"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = BlankHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
