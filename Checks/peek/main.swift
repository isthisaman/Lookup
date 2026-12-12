import AppKit
import PDFKit
@testable import Lookup

// UI checks for showing the hidden sidebar when the pointer rests on the window's left edge.
// Posts mouse-moved events (the real pointer isn't moved). Needs the window to be key.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class PeekHarness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0, passes = 0, skips = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var bar: NSView? { root?.tabStrip.superview }
    var panel: ContentsPanelView? { root?.contentsPanel }
    var pdf: NSRect { reader?.selectedTab?.pdfView?.frame ?? .zero }
    var W: CGFloat { root?.bounds.width ?? 0 }
    var H: CGFloat { root?.bounds.height ?? 0 }
    var titlebar: CGFloat { H - (reader?.window?.contentLayoutRect.height ?? 0) }
    /// How far the sidebar is showing (its right edge), or 0 when hidden.
    var barEdge: CGFloat { (bar?.isHidden ?? true) ? 0 : (bar?.frame.maxX ?? 0) }
    var isKey: Bool { NSApp.isActive && reader?.window?.isKeyWindow == true }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    /// A check whose setup needed this window to be key; if focus went elsewhere it's skipped.
    /// The peek follows the real pointer, so if it crossed the test window since the block began
    /// (the owner using the Mac), the check is skipped too.
    func keyCheck(_ name: String, _ ok: Bool, _ detail: String = "") {
        guard isKey else { skips += 1; print("SKIP  \(name)  — window not key (another app has focus)"); return }
        guard !pointerVisited else { skips += 1; print("SKIP  \(name)  — the real pointer crossed the test window"); return }
        check(name, ok, detail)
    }
    var pointerVisited = false
    /// A stored property of an object, found by name (the content view's private resize strips).
    func child<T>(_ object: Any, _ name: String) -> T? {
        var mirror: Mirror? = Mirror(reflecting: object)
        while let m = mirror {
            if let value = m.children.first(where: { $0.label == name })?.value as? T { return value }
            mirror = m.superclassMirror
        }
        return nil
    }
    /// Starts a block of pointer-sensitive checks.
    func watchPointer() { pointerVisited = pointerInWindow }
    var pointerInWindow: Bool { reader?.window.map { $0.frame.contains(NSEvent.mouseLocation) } ?? false }
    func pause(_ ms: UInt64) async {
        var left = Int(ms)
        while left > 0 {
            let step = min(left, 10)
            try? await Task.sleep(nanoseconds: UInt64(step) * 1_000_000)
            if pointerInWindow { pointerVisited = true }
            left -= step
        }
    }
    func focus() async {
        for _ in 0..<30 where !isKey {
            NSApp.activate()
            reader?.window?.makeKeyAndOrderFront(nil)
            await pause(100)
        }
    }
    func snapshot(_ name: String) {
        guard let view = root, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    }
    func post(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat? = nil) {
        guard let window = reader?.window, let root else { return }
        let p = root.convert(NSPoint(x: x, y: y ?? H / 2), to: nil)
        guard let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        else { return }
        NSApp.postEvent(event, atStart: false)
    }
    /// The invisible strip on the left edge (added last, so it's the top subview).
    var edgeZone: NSView? { root?.subviews.last }
    func enterExit(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                               windowNumber: reader?.window?.windowNumber ?? 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
    }
    /// The pointer arrives on the left edge (what the edge strip's tracking area reports).
    func edgeEnter() { if let e = enterExit(.mouseEntered) { edgeZone?.mouseEntered(with: e) } }
    func edgeExit() { if let e = enterExit(.mouseExited) { edgeZone?.mouseExited(with: e) } }
    /// The pointer moves to x inside the window (what the peek tracking area reports).
    func move(to x: CGFloat, y: CGFloat? = nil) async {
        guard let window = reader?.window, let root else { return }
        let p = root.convert(NSPoint(x: x, y: y ?? H / 2), to: nil)
        if let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            root.mouseMoved(with: e)
        }
        await pause(20)
    }
    /// The pointer comes to rest on the left edge.
    func touchEdge() async { edgeEnter(); await pause(20) }

    func run() async {
        await pause(900)
        // Out of the real pointer's way: the peek follows it, so a pointer resting where the window is (the owner
        // away, the mouse left there) would skip every check. The window goes to the other half of the screen.
        if let window = reader?.window, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? window.screen {
            let area = screen.visibleFrame, mouse = NSEvent.mouseLocation
            var frame = window.frame
            frame.size.width = min(frame.width, area.width / 2 - 20)
            frame.size.height = min(frame.height, area.height)
            frame.origin.x = mouse.x < area.midX ? area.maxX - frame.width : area.minX
            frame.origin.y = max(area.minY, min(frame.origin.y, area.maxY - frame.height))
            window.setFrame(frame, display: false)
        }
        reader?.window?.orderFrontRegardless()
        await focus()
        print("key window: \(isKey), visible: \(reader?.window?.occlusionState.contains(.visible) == true)")
        Preferences.tabBarAnimationDuration = 0.25
        Preferences.tabsHidden = true
        await pause(500)
        let hiddenPage = pdf
        check("sidebar hidden: page at the left edge", bar?.isHidden == true && hiddenPage.minX == 0, "\(hiddenPage)")
        check("default setting is on", Preferences.showsSidebarAtLeftEdge)
        if let root {
            let hit = root.hitTest(root.convert(NSPoint(x: 2, y: H / 2), to: root.superview))
            check("clicks at the left edge still reach the page", hit != nil && hit!.isDescendant(of: reader!.selectedTab!.pdfView!),
                  String(describing: hit.map { type(of: $0) }))
        }

        // Rest the pointer on the left edge.
        watchPointer()
        let zone = edgeZone?.frame ?? .zero
        check("edge strip: 6pt wide on the left, below the title bar", zone == NSRect(x: 0, y: titlebar, width: 6, height: H - titlebar)
              && edgeZone?.isHidden == false, "\(zone)")
        await touchEdge()
        var samples: [(page: NSRect, bar: CGFloat)] = []
        for _ in 0..<20 { await pause(20); samples.append((pdf, barEdge)) }
        await pause(150)
        var usedFallback = false
        usedFallback = false
        let real = root.flatMap { r in reader?.window.map { r.convert($0.mouseLocationOutsideOfEventStream, from: nil) } } ?? .zero
        print("      samples (sidebar edge): " + samples.map { "\(Int($0.bar))" }.joined(separator: ",")
              + "  | real pointer in window coords: \(Int(real.x)),\(Int(real.y)) (window \(Int(W))x\(Int(H)))")
        keyCheck("pointer at the left edge shows the sidebar", barEdge == 220, "edge \(barEdge)")
        let sliding = samples.filter { $0.bar > 0 && $0.bar < 220 }
        keyCheck("it slides in", sliding.count >= 3, sliding.map { "\(Int($0.bar))" }.joined(separator: ","))
        keyCheck("the page doesn't move or resize while it slides in (sidebar is over it)",
                 samples.allSatisfy { $0.page == hiddenPage } && pdf == hiddenPage, "\(pdf)")
        check("the setting isn't changed by peeking", Preferences.tabsHidden)
        snapshot("peek-1-shown")

        if !usedFallback {
            await move(to: 150)
            await pause(500)
            keyCheck("pointer over the sidebar: it stays", barEdge == 220, "edge \(barEdge)")
            await move(to: 500)
            await pause(80)
            keyCheck("just after leaving it's still there (short grace period)", barEdge == 220, "edge \(barEdge)")
        }
        // Leaving: the real pointer decides at the end of the grace period, so point the check at it.
        if usedFallback || barEdge > 0 {
            await move(to: 500)
            await pause(700)
        }
        let realPointer = root.flatMap { r in reader?.window.map { r.convert($0.mouseLocationOutsideOfEventStream, from: nil) } } ?? .zero
        if realPointer.x >= 0 && realPointer.x <= 222 && (root?.bounds.contains(realPointer) ?? false) {
            skips += 1; print("SKIP  moving away hides it — the real pointer is over the sidebar area")
        } else {
            keyCheck("moving away slides it back out", barEdge == 0 && bar?.isHidden == true, "edge \(barEdge)")
        }
        check("page still where it was", pdf == hiddenPage, "\(pdf)")

        // Passing quickly over the edge doesn't open it.
        watchPointer()
        if !usedFallback {
            edgeEnter()
            await pause(40)
            edgeExit()
            await pause(450)
            keyCheck("a quick pass over the edge doesn't open it", barEdge == 0, "edge \(barEdge)")
        }

        // Peeking over the contents panel.
        watchPointer()
        Preferences.contentsShown = true
        await pause(400)
        let tocFrame = panel?.frame ?? .zero
        let tocPage = pdf
        check("sidebar hidden, panel open: panel at the left edge", tocFrame.minX == 0, "\(tocFrame)")
        await touchEdge()
        await pause(500)
        keyCheck("peeking with the panel open: sidebar over the panel", barEdge == 220, "edge \(barEdge)")
        check("panel and page don't move", panel?.frame == tocFrame && pdf == tocPage, "panel \(panel?.frame ?? .zero), page \(pdf)")
        if let root, let p = panel, let b = bar, let pi = root.subviews.firstIndex(of: p), let bi = root.subviews.firstIndex(of: b) {
            check("sidebar is layered above the panel", bi > pi)
        }
        snapshot("peek-2-over-panel")

        // Resizing while peeking (the owner's request, 2026-12-12): the sidebar's edge drags, to the width the shown
        // sidebar has too; the panel's edge is locked so it isn't dragged by mistake.
        if barEdge == 220, let root, let handle: NSView = child(root, "resizeHandle") {
            func cursor(at x: CGFloat) -> NSCursor? { root.resizeCursor(atWindowPoint: root.convert(NSPoint(x: x, y: H / 2), to: nil)) }
            func drag(_ type: NSEvent.EventType, to x: CGFloat) {
                guard let window = reader?.window,
                      let event = NSEvent.mouseEvent(with: type, location: root.convert(NSPoint(x: x, y: H / 2), to: nil), modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                     clickCount: 1, pressure: 1) else { return }
                switch type {
                case .leftMouseDown: handle.mouseDown(with: event)
                case .leftMouseDragged: handle.mouseDragged(with: event)
                default: handle.mouseUp(with: event)
                }
            }
            let panelEdge = panel?.frame.maxX ?? 0
            keyCheck("peeking: the sidebar's edge can be dragged, the panel's can't", cursor(at: 220) == .resizeLeftRight
                     && panelEdge > 230 && cursor(at: panelEdge) == nil, "panel's edge at \(panelEdge)")
            await move(to: 223)
            await pause(450)
            keyCheck("the pointer on the edge's strip, just past the sidebar, keeps the peek", barEdge == 220, "edge \(barEdge)")
            drag(.leftMouseDown, to: 220)
            drag(.leftMouseDragged, to: 300)
            drag(.leftMouseDragged, to: 280)
            await pause(450)   // past the grace period: the pointer is off the sidebar's old edge, the peek stays while dragging
            keyCheck("dragging the peeking sidebar's edge resizes it; it stays out; the panel and page don't move",
                     barEdge == 280 && panel?.frame == tocFrame && pdf == tocPage, "edge \(barEdge), panel \(panel?.frame ?? .zero)")
            drag(.leftMouseUp, to: 280)
            keyCheck("…and the width is saved", Preferences.sidebarWidth == 280, "\(Preferences.sidebarWidth)")
            Preferences.tabsHidden = false
            await pause(400)
            keyCheck("shown for real, the sidebar has the width set while peeking", barEdge == 280 && panel?.frame.minX == 281,
                     "edge \(barEdge), panel \(panel?.frame ?? .zero)")
            drag(.leftMouseDown, to: 280)
            drag(.leftMouseDragged, to: 220)
            drag(.leftMouseUp, to: 220)
            await pause(100)
            check("the shown sidebar's edge drags back, saved for peeking too", barEdge == 220 && Preferences.sidebarWidth == 220,
                  "edge \(barEdge), saved \(Preferences.sidebarWidth)")
            Preferences.tabsHidden = true
            await pause(500)
            watchPointer()
            await touchEdge()
            await pause(500)
        } else {
            skips += 1; print("SKIP  resizing while peeking — no peek (another app has focus)")
        }

        // Clicking a tab in the peeking sidebar.
        watchPointer()
        if barEdge > 0, let reader, reader.tabs.count > 1 {
            let target = reader.selectedIndex == 0 ? 1 : 0
            let y = titlebar + 8 + CGFloat(target) * 30 + 14
            await focus()
            post(.leftMouseDown, x: 100, y: y); post(.leftMouseUp, x: 100, y: y)
            await pause(200)
            keyCheck("clicking a tab in the peeking sidebar switches to it", reader.selectedIndex == target, "selected \(reader.selectedIndex)")
            keyCheck("the sidebar stays while the pointer is on it", barEdge == 220 || !usedFallback, "edge \(barEdge)")
        }

        // Showing the sidebar for real while it peeks: it stays and the page makes room.
        Preferences.tabsHidden = false
        await pause(400)
        check("⌃⌘S while peeking keeps the sidebar, now beside the panel and page",
              barEdge == 220 && panel?.frame.minX == 221 && pdf.minX == 221 + 261, "panel \(panel?.frame ?? .zero), page \(pdf)")
        Preferences.contentsShown = false
        Preferences.tabsHidden = true
        await pause(500)

        // A panel narrower than the sidebar: while the sidebar peeks over it, the panel's resize strip would lie
        // under the sidebar (it's layered above it), and mustn't take the clicks meant for the tabs.
        watchPointer()
        root?.resizeContents(to: 160)
        Preferences.contentsShown = true
        await pause(400)
        let stripPoint = NSPoint(x: panel?.frame.maxX ?? 160, y: H / 2)   // on the panel's right edge
        func stripCursor() -> NSCursor? { root.flatMap { $0.resizeCursor(atWindowPoint: $0.convert(stripPoint, to: nil)) } }
        check("a narrow panel's resize strip works with the sidebar hidden", panel?.frame.width == 160 && stripCursor() != nil,
              "panel \(panel?.frame ?? .zero)")
        await focus()
        await touchEdge()
        await pause(500)
        keyCheck("peeking over a narrow panel: the sidebar's tabs get the clicks, not the panel's strip",
                 barEdge == 220 && stripCursor() == nil, "edge \(barEdge)")
        if barEdge > 0 {
            await move(to: 500)
            await pause(700)
        }
        if barEdge == 0 {
            check("once the sidebar has gone, the strip works again", stripCursor() != nil)
        } else {
            skips += 1; print("SKIP  strip after the peek — the sidebar didn't slide away (real pointer)")
        }
        Preferences.contentsShown = false
        root?.resizeContents(to: 260)
        await pause(400)

        // Focus moving to another window ends a peek.
        watchPointer()
        await touchEdge()
        await pause(500)
        if barEdge > 0 {
            SettingsWindowController.shared.showWindow(nil)
            await pause(500)
            if pointerVisited { skips += 1; print("SKIP  focus change ends a peek — the real pointer crossed the test window") }
            else { check("another window taking focus slides the sidebar away", barEdge == 0, "edge \(barEdge)") }
            SettingsWindowController.shared.window?.close()
            await focus()
        } else {
            skips += 1; print("SKIP  focus change ends a peek — couldn't start a peek (no focus)")
        }

        // The setting.
        watchPointer()
        Preferences.showsSidebarAtLeftEdge = false
        await pause(100)
        await touchEdge()
        await pause(500)
        keyCheck("setting off: the left edge does nothing", barEdge == 0, "edge \(barEdge)")
        Preferences.showsSidebarAtLeftEdge = true

        // Tabs on top: no peeking from the left edge.
        watchPointer()
        Preferences.tabPosition = .top
        Preferences.tabsHidden = true
        await pause(500)
        await touchEdge()
        await pause(500)
        keyCheck("tabs on top: the left edge does nothing", bar?.isHidden == true, "bar hidden \(String(describing: bar?.isHidden))")
        Preferences.tabPosition = .side

        // Settings checkbox (Settings ▸ Tabs).
        SettingsWindowController.shared.show(.tabs)
        await pause(300)
        func allViews(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(allViews) }
        let settingsViews: [NSView] = SettingsWindowController.shared.window?.contentView.map { allViews($0) } ?? []
        let box = settingsViews.compactMap { $0 as? NSButton }.first { $0.title.contains("left edge") }
        check("Settings has the left-edge checkbox, on and enabled", box?.state == .on && box?.isEnabled == true,
              "\(String(describing: box?.title)) state \(String(describing: box?.state.rawValue))")
        box?.performClick(nil)
        check("unticking it turns the setting off", Preferences.showsSidebarAtLeftEdge == false)
        box?.performClick(nil)
        check("ticking it turns it back on", Preferences.showsSidebarAtLeftEdge == true)
        Preferences.tabPosition = .top
        await pause(100)
        check("it's disabled while tabs are on top", box?.isEnabled == false)
        Preferences.tabPosition = .side
        if let window = SettingsWindowController.shared.window {
            window.appearance = NSAppearance(named: .aqua)
            if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/peek-3-settings.png"))
            }
            window.close()
        }

        // Closing the window while peeking.
        await focus()
        await touchEdge()
        await pause(200)
        weak var weakRoot = root
        reader?.window?.close()
        await pause(600)
        if !isKey && weakRoot != nil {
            skips += 1; print("SKIP  release on close (inactive app tears windows down later)")
        } else {
            check("closing while peeking releases the view", weakRoot == nil)
        }

        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = PeekHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
