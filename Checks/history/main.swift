import AppKit
import PDFKit
@testable import Lookup

// UI checks for back / forward (⌘[ ⌘]), reopening closed tabs and windows (⇧⌘T) and restoring the last
// session (⌃⇧T). The quiet part calls the same code the menu items run (a quiet window can't be key);
// with HARNESS_QUIET=0 it also presses the keys and clicks a real link.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class HistoryHarness {
    var failures = 0, passes = 0, skips = 0
    var focusLost = false
    let app = NSApp.delegate as! AppDelegate

    var readers: [ReaderWindowController] { app.readerControllers }
    var reader: ReaderWindowController? {
        NSApp.orderedWindows.compactMap { $0.windowController as? ReaderWindowController }.first { !$0.isClosed }
            ?? readers.last
    }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    /// The page (0-based) at the top of the selected tab's view.
    var page: Int { view?.readingPosition?.page ?? -1 }
    func titles(_ reader: ReaderWindowController?) -> [String] { reader?.tabs.map(\.title) ?? [] }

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
    func pause(_ ms: UInt64 = 120) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    func select(_ title: String) {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
    }
    func goTo(_ index: Int) {
        guard let view, let target = view.document?.page(at: index) else { return }
        view.go(to: target)
    }
    /// A jump the way the table of contents makes one.
    func jump(to index: Int) {
        guard let view, let target = view.document?.page(at: index) else { return }
        view.recordingJump { view.go(to: target) }
    }

    func run() async {
        await pause(900)
        guard let first = reader, first.tabs.count == 3 else {
            print("ABORT  expected one window with 3 tabs, got \(titles(reader))"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        print("tabs: \(titles(first)), selected \(tab?.title ?? "-")")
        check("quit warning is on by default", Preferences.warnsBeforeQuitting)
        check("no session saved yet, nothing closed yet", Session.saved.isEmpty && RecentlyClosed.shared.items.isEmpty)

        // Back and forward.
        select("test-500")
        goTo(9)
        await pause()
        check("reading page 10", page == 9, "page \(page + 1)")
        jump(to: 99)
        check("a jump records where the reader was", page == 99 && tab?.history.back.map(\.page) == [9],
              "page \(page + 1), back \(tab?.history.back.map(\.page) ?? [])")
        reader?.navigate(back: true)
        check("back returns to page 10", page == 9 && tab?.history.canGoForward == true, "page \(page + 1)")
        reader?.navigate(back: false)
        check("forward returns to page 100", page == 99, "page \(page + 1)")
        jump(to: 199)
        reader?.navigate(back: true)
        reader?.navigate(back: true)
        check("back twice walks both jumps", page == 9 && tab?.history.forward.map(\.page) == [199, 99],
              "page \(page + 1), forward \(tab?.history.forward.map(\.page) ?? [])")
        jump(to: 300)
        check("a new jump drops the forward list", tab?.history.canGoForward == false && tab?.history.back.map(\.page) == [9])
        reader?.navigate(back: true)
        reader?.navigate(back: true)
        check("back with nothing left stays put", page == 9, "page \(page + 1)")
        if let view {
            let scale = view.scaleFactor
            view.autoScales = false
            view.scaleFactor = scale * 1.5
            jump(to: 50)
            view.scaleFactor = scale * 2
            reader?.navigate(back: true)
            check("going back keeps the zoom", abs(view.scaleFactor - scale * 2) < 0.01 && page == 9, "scale \(view.scaleFactor)")
            view.autoScales = true
        }
        check("plain scrolling isn't a jump", { goTo(120); return tab?.history.back.map(\.page) == [] }(),
              "\(tab?.history.back.map(\.page) ?? [])")

        // Which clicks count as a link inside the PDF.
        if let view, let document = view.document, let target = document.page(at: 400) {
            goTo(120)
            await pause()
            let shown = document.page(at: 120)!
            let inside = PDFAnnotation(bounds: CGRect(x: 72, y: 600, width: 200, height: 40), forType: .link, withProperties: nil)
            inside.destination = PDFDestination(page: target, at: NSPoint(x: 0, y: 700))
            let action = PDFAnnotation(bounds: CGRect(x: 72, y: 500, width: 200, height: 40), forType: .link, withProperties: nil)
            action.action = PDFActionGoTo(destination: PDFDestination(page: target, at: NSPoint(x: 0, y: 700)))
            let web = PDFAnnotation(bounds: CGRect(x: 72, y: 400, width: 200, height: 40), forType: .link, withProperties: nil)
            web.action = PDFActionURL(url: URL(string: "https://example.com")!)
            [inside, action, web].forEach(shown.addAnnotation)
            func click(_ pagePoint: NSPoint) -> NSEvent {
                let point = view.convert(view.convert(pagePoint, from: shown), to: nil)
                return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                          windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                          clickCount: 1, pressure: 1)!
            }
            check("a link to a page counts", view.isLinkInsidePDF(at: click(NSPoint(x: 150, y: 620))))
            check("a link with a go-to action counts", view.isLinkInsidePDF(at: click(NSPoint(x: 150, y: 520))))
            check("a web link doesn't", !view.isLinkInsidePDF(at: click(NSPoint(x: 150, y: 420))))
            check("plain text doesn't", !view.isLinkInsidePDF(at: click(NSPoint(x: 150, y: 200))))
            if QuietMode.isOn { [inside, action, web].forEach(shown.removeAnnotation) }
        }

        // History lives with the tab, so unloading its view (beyond the 5 recent tabs) keeps it.
        jump(to: 250)
        select("toc")
        reader?.tabs.first { $0.title == "test-500" }?.unloadView()
        let unloaded = reader?.tabs.first { $0.title == "test-500" }
        check("an unloaded tab keeps its history", unloaded?.pdfView == nil && unloaded?.history.canGoBack == true)
        select("test-500")
        await pause()
        check("and comes back where it was", page == 250, "page \(page + 1)")
        reader?.navigate(back: true)
        check("and can still go back", page == 120, "page \(page + 1)")

        // Reopening a closed tab.
        goTo(41)
        await pause()
        let index = reader?.tabs.firstIndex { $0.title == "test-500" } ?? -1
        reader?.closeTab(at: index)
        check("closing a tab remembers it with its page",
              RecentlyClosed.shared.items.last.map { if case .tab(let t) = $0 { return t.url.lastPathComponent == "test-500.pdf" && t.position?.page == 41 } else { return false } } == true)
        app.reopenClosedTab(nil)
        await pause()
        check("⇧⌘T brings it back, selected, on the same page", tab?.title == "test-500" && page == 41 && reader?.tabs.count == 3,
              "\(tab?.title ?? "-") page \(page + 1), \(titles(reader))")
        check("and it's no longer in the closed list", RecentlyClosed.shared.items.isEmpty)

        // Reopening a closed window, whole.
        select("test-500")
        let closedTitles = titles(reader)
        reader?.window?.close()
        await pause(300)
        check("closing a window remembers all its tabs",
              RecentlyClosed.shared.items.last.map { if case .window(let w) = $0 { return w.tabs.count == 3 } else { return false } } == true
              && readers.isEmpty, "\(readers.count) windows open")
        app.reopenClosedTab(nil)
        await pause(300)
        check("⇧⌘T brings the window back with its tabs in order", readers.count == 1 && titles(reader) == closedTitles,
              "\(titles(reader))")
        check("with the same tab selected, on the same page", tab?.title == "test-500" && page == 41, "\(tab?.title ?? "-") page \(page + 1)")
        app.reopenClosedTab(nil)
        check("⇧⌘T with nothing closed does nothing", readers.count == 1 && reader?.tabs.count == 3)

        // Restoring the last session.
        select("toc")
        app.saveSession()
        let session = Session.saved
        check("quitting saves every window's tabs and positions", session.count == 1 && session[0].tabs.count == 3
              && session[0].tabs.first { $0.path.hasSuffix("test-500.pdf") }?.position?.page == 41
              && session[0].tabs[session[0].selected].path.hasSuffix("toc.pdf"),
              session.map { "\($0.tabs.map { "\(($0.path as NSString).lastPathComponent)@\($0.position?.page ?? -1)" }) sel \($0.selected)" }.joined(separator: " | "))
        Session.save([])
        check("quitting with nothing open keeps the saved session", Session.saved == session)
        readers.forEach { $0.window?.close() }
        await pause(300)
        app.restoreLastSession(nil)
        await pause(300)
        check("⌃⇧T reopens the windows and tabs", readers.count == 1 && titles(reader) == closedTitles, "\(titles(reader))")
        check("with the selected tab", tab?.title == "toc", tab?.title ?? "-")
        select("test-500")
        await pause()
        check("and each tab's page", page == 41, "page \(page + 1)")
        app.restoreLastSession(nil)
        await pause(200)
        check("⌃⇧T again doesn't duplicate open tabs", readers.count == 1 && reader?.tabs.count == 3,
              "\(readers.count) windows, \(reader?.tabs.count ?? 0) tabs")

        if !QuietMode.isOn { await keyboardChecks() } else {
            skips += 1; print("SKIP  keyboard and real-click checks (⌘[ ⌘] ⇧⌘T, clicking a link): need focus")
        }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    // MARK: Keyboard and clicks (focus runs only)

    var isKey: Bool { NSApp.isActive && reader?.window?.isKeyWindow == true }

    func ensureFocus() async {
        for _ in 0..<20 where !isKey {
            NSApp.activate()
            reader?.window?.makeKeyAndOrderFront(nil)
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
        await pause(80)
        if !flags.isEmpty {
            let release = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: reader?.window?.windowNumber ?? 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!
            NSApp.postEvent(release, atStart: false)
            await pause(40)
        }
    }

    func keyboardChecks() async {
        await ensureFocus()
        guard isKey else { skips += 1; print("SKIP  keyboard checks: couldn't get focus"); return }
        focusLost = false
        select("test-500")
        goTo(9)
        await pause()

        // A real click on a link inside the PDF.
        if let view, let document = view.document, let shown = document.page(at: 9), let target = document.page(at: 400) {
            let link = PDFAnnotation(bounds: CGRect(x: 72, y: 500, width: 300, height: 60), forType: .link, withProperties: nil)
            link.destination = PDFDestination(page: target, at: NSPoint(x: 0, y: 700))
            shown.addAnnotation(link)
            let before = tab?.history.back.count ?? 0
            let point = view.convert(view.convert(NSPoint(x: 220, y: 530), from: shown), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                               clickCount: 1, pressure: 1)!
                NSApp.postEvent(event, atStart: false)
            }
            await pause(400)
            check("clicking a link follows it and records where the reader was", page == 400
                  && (tab?.history.back.count ?? 0) == before + 1 && tab?.history.back.last?.page == 9,
                  "page \(page + 1), back \(tab?.history.back.map(\.page) ?? [])")
            shown.removeAnnotation(link)
        }

        await press(33, .maskCommand)                   // ⌘[
        check("⌘[ goes back", page == 9, "page \(page + 1)")
        await press(30, .maskCommand)                   // ⌘]
        check("⌘] goes forward", page == 400, "page \(page + 1)")

        // A click on a table of contents entry is a jump too.
        select("toc")
        Preferences.contentsShown = true
        await pause(400)
        if let outline = reader?.window.flatMap({ find(NSOutlineView.self, in: $0.contentView!) }), outline.numberOfRows > 5 {
            let before = page
            let rect = outline.rect(ofRow: 5)
            let point = outline.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: reader?.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                                   clickCount: 1, pressure: 1)!, atStart: false)
            }
            await pause(300)
            check("a contents entry jump can be undone with ⌘[", page != before && tab?.history.canGoBack == true,
                  "page \(before + 1) → \(page + 1)")
            await press(33, .maskCommand)
            check("⌘[ returns from the contents jump", page == before, "page \(page + 1)")
        } else { skips += 1; print("SKIP  contents jump: no outline rows") }
        Preferences.contentsShown = false

        let count = reader?.tabs.count ?? 0
        await press(13, .maskCommand)                   // ⌘W
        check("⌘W closed the tab", reader?.tabs.count == count - 1)
        await press(17, [.maskCommand, .maskShift])     // ⇧⌘T
        check("⇧⌘T reopens it", reader?.tabs.count == count && tab?.title == "toc", tab?.title ?? "-")
    }

    func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = find(type, in: sub) { return match } }
        return nil
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = HistoryHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
