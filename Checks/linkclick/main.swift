import AppKit
import ObjectiveC
import PDFKit
@testable import Lookup

// Clicking a link inside the PDF records a jump, so ⌘[ comes back. PDFKit follows the link (`goToDestination:`) after
// the click is over: 1 ms later here, but ~30 ms later in the owner's Lookup, which then recorded nothing (fixed
// 2026-11-28: ReaderView now watches for up to `linkFollowWait`).
// Quiet runs hand the click to the view and hold PDFKit's move back by 50 / 300 ms (`PDFKitHold`), as a busy PDFKit
// does; a drag from the link, a move elsewhere and a move after `linkFollowWait` must not count. Focus runs: real
// clicks, quick (button down and up at once, like a tap) or held, with the link's preview showing or not, with page
// colours on or off; each click's INFO lines say when ReaderView saw the button go down and up and when the page
// moved, measured from the click.
// LINKCLICK_TEXT (optional) clicks the first link whose text contains it, in whatever PDF checks.sh opened
// (LINKCLICK_PDF there); otherwise a link from page 10 to page 400 is added to test-500.
launchStart = CFAbsoluteTimeGetCurrent()

/// What happened during the current click, with times from the click.
@MainActor enum Trace {
    static var lines: [String] = []
    static var clickStart: CFTimeInterval = 0
}
@MainActor func note(_ text: String) {
    Trace.lines.append(String(format: "%6.1f ms  ", (CACurrentMediaTime() - Trace.clickStart) * 1000) + text)
}
@MainActor func where_(_ view: AnyObject) -> String {
    guard let view = view as? ReaderView, let position = view.readingPosition else { return "no position" }
    return "page \(position.page + 1) y \(Int(position.y))"
}

/// Logs ReaderView's mouseDown / mouseUp: when they start and end, and where the page is then.
@MainActor func traceMouse(_ selector: Selector, _ label: String) {
    guard let method = class_getInstanceMethod(ReaderView.self, selector) else { return }
    typealias Handler = @convention(c) (AnyObject, Selector, NSEvent) -> Void
    let original = unsafeBitCast(method_getImplementation(method), to: Handler.self)
    let replacement: @convention(block) (AnyObject, NSEvent) -> Void = { view, event in
        MainActor.assumeIsolated { note("\(label) begins: \(where_(view))") }
        original(view, selector, event)
        MainActor.assumeIsolated {
            note("\(label) ends: \(where_(view))")
            if label == "mouseUp" {
                DispatchQueue.main.async { MainActor.assumeIsolated { note("one turn after mouseUp: \(where_(view))") } }
            }
        }
    }
    method_setImplementation(method, imp_implementationWithBlock(replacement))
}

/// Holds back PDFKit's moves (`goToDestination:`, which it follows a clicked link with), as a busy PDFKit makes them
/// late: the next one is made `delay` ms later, or dropped. Checks' own moves pass while `mode` is `.none`.
@MainActor enum PDFKitHold {
    enum Mode { case none, delay(UInt64), drop }
    static var mode = Mode.none
    static var held = 0
    private static var installed = false

    static func install() {
        let selector = NSSelectorFromString("goToDestination:")
        guard !installed, let method = class_getInstanceMethod(PDFView.self, selector) else { return }
        installed = true
        typealias Go = @convention(c) (AnyObject, Selector, PDFDestination) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Go.self)
        let replacement: @convention(block) (AnyObject, PDFDestination) -> Void = { view, destination in
            MainActor.assumeIsolated {
                switch mode {
                case .none:
                    original(view, selector, destination)
                case .drop:
                    mode = .none; held += 1
                case .delay(let ms):
                    mode = .none; held += 1
                    nonisolated(unsafe) let view = view, destination = destination
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(ms))) {
                        original(view, selector, destination)
                    }
                }
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}

@MainActor
final class LinkClickHarness {
    var failures = 0, passes = 0, skips = 0
    let app = NSApp.delegate as! AppDelegate
    var reader: ReaderWindowController? { app.readerControllers.first }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var page: Int { view?.readingPosition?.page ?? -1 }
    var moveObserver: NSObjectProtocol?

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    var isKey: Bool { NSApp.isActive && reader?.window?.isKeyWindow == true }

    func run() async {
        await pause(900)
        guard let reader, let window = reader.window, let view, let document = view.document else {
            print("ABORT  no reader window"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        window.setFrame(window.screen?.visibleFrame ?? window.frame, display: true)   // big, like the owner's
        await pause(300)

        // The link to click.
        var link: PDFAnnotation?
        var linkPage: PDFPage?
        var added = false
        if let text = ProcessInfo.processInfo.environment["LINKCLICK_TEXT"] {
            outer: for index in 0..<min(document.pageCount, 60) {
                guard let page = document.page(at: index) else { continue }
                for annotation in page.annotations where annotation.destination != nil
                    && (page.selection(for: annotation.bounds)?.string ?? "").contains(text) {
                    link = annotation; linkPage = page; break outer
                }
            }
        } else if let shown = document.page(at: 9), let target = document.page(at: 400) {
            let made = PDFAnnotation(bounds: CGRect(x: 72, y: 500, width: 300, height: 30), forType: .link, withProperties: nil)
            made.destination = PDFDestination(page: target, at: NSPoint(x: 0, y: 700))
            shown.addAnnotation(made)
            link = made; linkPage = shown; added = true
        }
        guard let link, let linkPage, let destination = link.destination?.page else {
            print("ABORT  no link to click"); failures += 1; return
        }
        let from = document.index(for: linkPage), to = document.index(for: destination)
        let text = (linkPage.selection(for: link.bounds)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        print("INFO  clicking '\(text)' on page \(from + 1), which goes to page \(to + 1)"); fflush(stdout)

        traceMouse(#selector(NSResponder.mouseDown(with:)), "mouseDown")
        traceMouse(#selector(NSResponder.mouseUp(with:)), "mouseUp")
        if QuietMode.isOn {
            await lateFollowChecks(link: link, on: linkPage, from: from, to: to)
            skips += 1; print("SKIP  real link clicks: need focus (a click follows a link only in the key window)")
            if added { linkPage.removeAnnotation(link) }
            print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
            return
        }

        let clip = view.documentView?.enclosingScrollView?.contentView
        clip?.postsBoundsChangedNotifications = true
        var moved = false
        moveObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard Trace.clickStart > 0, !moved, let view = self?.view, view.readingPosition?.page == to else { return }
                moved = true
                note("the page moved to page \(to + 1)")
            }
        }

        let variants: [(name: String, holdMs: UInt64, preview: Bool, theme: PageTheme)] = [
            ("quick click", 0, false, .normal),
            ("quick click, preview showing", 0, true, .normal),
            ("quick click, Sepia", 0, false, .sepia),
            ("quick click, preview showing, Sepia", 0, true, .sepia),
            ("held click (100 ms), preview showing, Sepia", 100, true, .sepia),
            ("quick click, preview showing (again)", 0, true, .normal),
            ("quick click (again)", 0, false, .normal),
        ]
        for variant in variants {
            for _ in 0..<20 where !isKey { NSApp.activate(); window.makeKeyAndOrderFront(nil); await pause(100) }
            guard isKey else { skips += 1; print("SKIP  \(variant.name): couldn't get focus"); continue }
            Preferences.pageTheme = variant.theme
            Preferences.showsLinkPreviews = variant.preview
            view.endLinkPreview()
            // The link a third of the way down the window.
            view.go(to: PDFDestination(page: linkPage, at: NSPoint(x: 0, y: link.bounds.maxY + view.bounds.height / 3 / view.scaleFactor)))
            await pause(300)
            tab?.history = NavigationHistory()
            let point = view.convert(view.convert(NSPoint(x: link.bounds.midX, y: link.bounds.midY), from: linkPage), to: nil)
            if variant.preview {
                view.pointerLocation = { point }
                view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                         clickCount: 0, pressure: 0)!)
                await pause(LinkPreviewLook.delay > 1 ? 1500 : 800)
            } else {
                view.pointerLocation = nil
            }
            let previewShown = view.linkPreview?.isShown == true
            Trace.lines = []
            moved = false
            Trace.clickStart = CACurrentMediaTime()
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                   clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!, atStart: false)
                if type == .leftMouseDown, variant.holdMs > 0 { await pause(variant.holdMs) }
            }
            await pause(700)
            Trace.clickStart = 0
            let back = tab?.history.back.map { $0.page + 1 } ?? []
            for line in Trace.lines { print("INFO    \(line)") }
            check("\(variant.name): the link is followed and Back remembers page \(from + 1)"
                  + (variant.preview ? (previewShown ? " (preview was showing)" : " (preview did NOT show)") : ""),
                  page == to && back == [from + 1], "now page \(page + 1), back list \(back)")
            if !isKey { print("INFO    (focus was lost during this click)") }
        }
        view.pointerLocation = nil
        Preferences.pageTheme = .normal
        Preferences.showsLinkPreviews = true
        if added { linkPage.removeAnnotation(link) }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    /// Quiet runs: these click the link (calling the view's mouse handlers, as a quiet window ignores posted clicks)
    /// with PDFKit's move held back, late as it was in the owner's Lookup: the jump must still be recorded. A drag from
    /// the link, a move elsewhere, and a move after `linkFollowWait` (PDFKit's move dropped, the check moving the page
    /// itself) aren't jumps.
    func lateFollowChecks(link: PDFAnnotation, on linkPage: PDFPage, from: Int, to: Int) async {
        guard let view, let window = view.window, let destination = link.destination, let document = view.document else { return }
        var back: [Int] { tab?.history.back.map { $0.page + 1 } ?? [] }
        /// Shows the link a third of the way down, with an empty history; returns where it is in the window.
        func showLink() async -> NSPoint {
            view.go(to: PDFDestination(page: linkPage, at: NSPoint(x: 0, y: link.bounds.maxY + view.bounds.height / 3 / view.scaleFactor)))
            await pause(200)
            tab?.history = NavigationHistory()
            return view.convert(view.convert(NSPoint(x: link.bounds.midX, y: link.bounds.midY), from: linkPage), to: nil)
        }
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        // A quiet window ignores posted clicks, so the press is handed to the view. On a link, PDFKit's mouseDown waits
        // for the button to come up in a loop of its own (`trackMouse:forAnnotation:`), so the release (and any drag)
        // goes in the queue first, for that loop to take; then the view gets the release, as it does in a real click.
        func click(at point: NSPoint, dragging: CGFloat = 0) {
            let end = NSPoint(x: point.x, y: point.y - dragging)
            if dragging > 0 { NSApp.postEvent(mouse(.leftMouseDragged, end), atStart: false) }
            NSApp.postEvent(mouse(.leftMouseUp, end), atStart: false)
            view.mouseDown(with: mouse(.leftMouseDown, point))
            view.mouseUp(with: mouse(.leftMouseUp, end))
        }

        PDFKitHold.install()

        // PDFKit late, as it was in the owner's Lookup: the jump is recorded when the page gets there.
        for delay: UInt64 in [50, 300] {
            let held = PDFKitHold.held
            let point = await showLink()
            PDFKitHold.mode = .delay(delay)
            click(at: point)
            await pause(10)
            let early = page
            await pause(delay + 150)
            PDFKitHold.mode = .none
            guard PDFKitHold.held == held + 1 else {
                skips += 1; print("SKIP  late follows: PDFKit followed the link without goToDestination:"); return
            }
            check("PDFKit following the link \(delay) ms after the click: still a jump (Back remembers page \(from + 1))",
                  early == from && page == to && back == [from + 1], "page \(early + 1) → \(page + 1), back list \(back)")
        }

        // Not jumps: PDFKit's own move is dropped, and the check moves the page itself.
        var point = await showLink()
        PDFKitHold.mode = .drop
        click(at: point, dragging: 30)
        await pause(50)
        PDFKitHold.mode = .none
        view.go(to: destination)
        await pause(50)
        check("a drag from the link (selecting text), then the page moving there, isn't a jump", page == to && back.isEmpty,
              "back list \(back)")

        let elsewhere = (to + document.pageCount / 2) % document.pageCount
        point = await showLink()
        PDFKitHold.mode = .drop
        click(at: point)
        await pause(50)
        PDFKitHold.mode = .none
        view.go(to: PDFDestination(page: document.page(at: elsewhere)!, at: NSPoint(x: 0, y: 700)))
        await pause(50)
        check("the page moving somewhere the link doesn't go isn't a jump", page == elsewhere && back.isEmpty,
              "now page \(page + 1), back list \(back)")

        point = await showLink()
        PDFKitHold.mode = .drop
        click(at: point)
        await pause(UInt64(ReaderView.linkFollowWait * 1000) + 200)
        PDFKitHold.mode = .none
        view.go(to: destination)
        await pause(50)
        check("nor is the page moving there after \(ReaderView.linkFollowWait) s", page == to && back.isEmpty, "back list \(back)")
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = LinkClickHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
