import AppKit
import PDFKit
@testable import Lookup

// UI checks for the ⌘K search bar. Key presses are posted like real ones, so the app must have focus;
// checks whose keys went nowhere because another app had focus are skipped, not failed.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class SearchHarness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    let extraPDF = ProcessInfo.processInfo.environment["EXTRA_PDF"] ?? ""
    var failures = 0, passes = 0, skips = 0
    var focusLost = false

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var overlay: TabSearchView? { root?.overlay }
    var isOpen: Bool { overlay?.superview != nil }
    var titles: [String] { reader?.tabs.map(\.title) ?? [] }
    var selectedTitle: String { reader?.selectedTab?.title ?? "-" }
    var isKey: Bool { NSApp.isActive && reader?.window?.isKeyWindow == true }
    /// The result rows, as titles.
    var rows: [String] {
        guard let overlay else { return [] }
        return overlay.results.map { result in
            (overlay.value(forKey: "debugTitles") as? [String])?[result.index] ?? "?"
        }
    }
    var table: NSTableView? { overlay.flatMap { find(NSTableView.self, in: $0) } }
    var selectedRow: Int { table?.selectedRow ?? -9 }
    var fieldHasFocus: Bool {
        guard let editor = reader?.window?.firstResponder as? NSTextView else { return false }
        return (editor.delegate as? NSTextField) === overlay?.field
    }
    var pageHasFocus: Bool { reader?.window?.firstResponder === reader?.selectedTab?.pdfView }

    func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = find(type, in: sub) { return match } }
        return nil
    }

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

    func ensureFocus() async {
        for _ in 0..<20 where !isKey {
            NSApp.activate()
            reader?.window?.makeKeyAndOrderFront(nil)
            await pause(100)
        }
        if !isKey { focusLost = true }
    }

    /// Posts a key press (down + up) the way the keyboard would, then lets go of the modifiers.
    func press(_ code: CGKeyCode, _ flags: CGEventFlags = []) async {
        await ensureFocus()
        for down in [true, false] {
            let cg = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            cg.flags = flags
            NSApp.postEvent(NSEvent(cgEvent: cg)!, atStart: false)
        }
        await pause(60)
        if !flags.isEmpty {
            let release = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: reader?.window?.windowNumber ?? 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!
            NSApp.postEvent(release, atStart: false)
            await pause(40)
        }
    }

    /// Types letters with posted key presses (US key codes).
    func type(_ text: String) async {
        let codes: [Character: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
                                             "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32,
                                             "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46, "-": 27, "5": 23, "0": 29]
        for character in text { if let code = codes[character] { await press(code) } }
        await pause(80)
    }

    func snapshot(_ name: String) {
        guard let view = root, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    }

    func run() async {
        await pause(900)
        await ensureFocus()
        guard isKey else {
            print("ABORT  harness could not become the active app (another app has focus)")
            failures += 1
            return
        }
        focusLost = false
        Preferences.tabBarAnimationDuration = 0
        if !extraPDF.isEmpty { NSDocumentController.shared.noteNewRecentDocumentURL(URL(fileURLWithPath: extraPDF)) }
        print("tabs: \(titles), selected \(selectedTitle)")

        // Open with ⌘K.
        let page = reader?.selectedTab?.pdfView
        await press(40, .maskCommand)
        check("⌘K opens the search bar", isOpen)
        check("typing goes to the field", fieldHasFocus, String(describing: reader?.window?.firstResponder))
        check("overlay fills the window", overlay?.frame == root?.bounds, "\(overlay?.frame ?? .zero)")
        // macOS may hand the files over in another order, so which tab is current (and which were used before it)
        // isn't fixed: expect the rule, from the tabs as they are.
        let current = reader?.selectedTab
        let others = (reader?.tabs ?? []).filter { $0 !== current }.sorted { $0.lastUsed > $1.lastUsed }.map(\.title)
        let expected = others + [current?.title ?? "-", "extra"]
        check("empty query lists the other tabs first (most recent first), the current one last, then the recent PDF",
              rows == expected, "\(rows.joined(separator: ", ")) vs \(expected.joined(separator: ", "))")
        check("first row selected", selectedRow == 0)
        snapshot("search-1-open")

        // Filtering and moving.
        await type("toc")
        check("typing filters", rows == ["toc", "toc-big"] || rows == ["toc-big", "toc"], rows.joined(separator: ", "))
        await press(125)                       // ↓
        check("↓ moves down", selectedRow == 1, "\(selectedRow)")
        await press(126)                       // ↑
        check("↑ moves up", selectedRow == 0, "\(selectedRow)")
        await press(45, .maskControl)          // ⌃N
        check("⌃N moves down", selectedRow == 1, "\(selectedRow)")
        await press(35, .maskControl)          // ⌃P
        check("⌃P moves up", selectedRow == 0, "\(selectedRow)")
        await press(48)                        // ⇥
        check("⇥ moves down and keeps focus in the field", selectedRow == 1 && fieldHasFocus, "\(selectedRow)")
        await press(125)
        check("↓ stops at the last row", selectedRow == 1, "\(selectedRow)")
        snapshot("search-2-filtered")

        // Return switches to the selected tab.
        let target = rows.indices.contains(selectedRow) ? rows[selectedRow] : "?"
        await press(36)                        // Return
        check("Return switches to the selected tab", selectedTitle == target, "\(selectedTitle) vs \(target)")
        check("Return closes the bar", !isOpen)
        check("keys go back to the page", pageHasFocus, String(describing: reader?.window?.firstResponder))

        // Esc, empty and with text.
        await press(40, .maskCommand)
        await press(53)                        // Esc
        check("Esc closes the bar (empty field)", !isOpen)
        check("Esc gives focus back to the page", pageHasFocus)
        await press(40, .maskCommand)
        await type("test")
        await press(53)
        check("Esc closes the bar with text typed", !isOpen)
        await press(40, .maskCommand)
        check("reopening starts with an empty field", overlay?.field.stringValue == "", overlay?.field.stringValue ?? "nil")
        await press(40, .maskCommand)
        check("⌘K again closes it", !isOpen)

        // ⌘W only closes the bar; ⌘1 switches tab and closes it.
        let tabCount = titles.count
        await press(40, .maskCommand)
        await press(13, .maskCommand)          // ⌘W
        check("⌘W closes only the bar", !isOpen && titles.count == tabCount, "\(titles.count) tabs")
        await press(40, .maskCommand)
        await press(18, .maskCommand)          // ⌘1
        check("⌘1 switches to tab 1 and closes the bar", !isOpen && reader?.selectedIndex == 0, "selected \(reader?.selectedIndex ?? -1)")

        // A recent PDF opens as a new tab.
        await press(40, .maskCommand)
        await type("extra")
        check("a recent PDF is found", rows.first == "extra", rows.joined(separator: ", "))
        if let first = overlay?.results.first, let cell = table?.view(atColumn: 0, row: 0, makeIfNecessary: false) {
            let texts = cell.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
            check("it's marked as recent", texts.contains { $0.hasPrefix("Recent · ") }, texts.joined(separator: " / "))
            _ = first
        }
        await press(36)
        await pause(300)
        check("choosing it opens it as a tab", titles.contains("extra") && selectedTitle == "extra", "\(titles)")

        // Input method composing: Return must not choose.
        await press(40, .maskCommand)
        let before = selectedTitle
        if let editor = reader?.window?.firstResponder as? NSTextView {
            editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            await press(36)
            check("Return while composing doesn't choose a result", selectedTitle == before, selectedTitle)
            editor.unmarkText()
        }
        if isOpen { await press(53) }
        if isOpen { overlay?.onDismiss?() }

        // Mouse: hover selects, clicking the backdrop closes.
        await press(40, .maskCommand)
        if let table, let window = reader?.window, table.numberOfRows > 2 {
            let point = table.convert(NSPoint(x: 40, y: table.rect(ofRow: 2).midY), to: nil)
            let move = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            table.mouseMoved(with: move)
            check("moving the pointer over a row selects it", selectedRow == 2, "\(selectedRow)")
        }
        if let overlay, let root {
            let corner = root.convert(NSPoint(x: 20, y: root.bounds.height - 20), to: root.superview)
            check("the backdrop takes clicks (not the page)", root.hitTest(corner) === overlay,
                  String(describing: root.hitTest(corner).map { Swift.type(of: $0) }))
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            overlay.mouseDown(with: down)
            check("clicking the backdrop closes the bar", !isOpen)
        }

        // Peek is off while searching.
        Preferences.tabsHidden = true
        await pause(100)
        await press(40, .maskCommand)
        if let zone = root?.subviews.first(where: { String(describing: Swift.type(of: $0)) == "HoverZone" }),
           let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
            zone.mouseEntered(with: enter)
            await pause(400)
            check("the left-edge sidebar doesn't peek while the bar is open", root?.tabStrip.superview?.isHidden == true)
        }
        await press(53)
        Preferences.tabsHidden = false
        await pause(100)

        // Resizing keeps it centered.
        await press(40, .maskCommand)
        if let window = reader?.window, let overlay {
            let saved = window.frame
            window.setContentSize(NSSize(width: 700, height: 600))
            await pause(200)
            let field = overlay.field.superview?.frame ?? .zero
            check("resizing re-centers the bar", overlay.frame == root?.bounds && abs(field.midX - 350) <= 1, "\(field)")
            window.setFrame(saved, display: true)
            await pause(200)
        }
        // Another window taking focus closes it.
        SettingsWindowController.shared.showWindow(nil)
        await pause(300)
        check("focus moving to another window closes the bar", !isOpen)
        SettingsWindowController.shared.window?.close()
        await ensureFocus()

        // The menu item.
        if let item = NSApp.mainMenu?.item(withTitle: "Window")?.submenu?.items.first(where: { $0.action == #selector(ReaderWindowController.searchTabs(_:)) }) {
            check("Window menu has Search Tabs… with ⌘K", item.title == "Search Tabs…" && item.keyEquivalent == "k" && item.keyEquivalentModifierMask == .command)
        } else {
            check("Window menu has Search Tabs…", false)
        }
        if let edit = NSApp.mainMenu?.item(withTitle: "Edit")?.submenu {
            let editTitles = edit.items.filter { !$0.isSeparatorItem }.map(\.title)
            check("Edit menu starts with Undo, Redo, Cut, Copy, Copy As Laid Out, Paste, Select All (AppKit adds its own after)",
                  Array(editTitles.prefix(7)) == ["Undo", "Redo", "Cut", "Copy", "Copy As Laid Out", "Paste", "Select All"],
                  editTitles.joined(separator: ", "))
        }

        // An open search mustn't keep a closed tab's PDF alive. Control: a tab closed without searching.
        func drain() async {
            for _ in 0..<3 {
                if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(e, atStart: false) }
                await pause(300)
            }
        }
        weak var controlDocument: PDFDocument?
        weak var controlView: NSView?
        if let reader, let index = reader.tabs.firstIndex(where: { $0.title == "test-500" }) {
            controlDocument = reader.tabs[index].document
            controlView = reader.tabs[index].pdfView
            reader.closeTab(at: index)
            await drain()
            print("      control (no search): document freed \(controlDocument == nil), view freed \(controlView == nil)")
        }
        weak var closedDocument: PDFDocument?
        weak var closedView: NSView?
        if let reader, let index = reader.tabs.firstIndex(where: { $0.title == "toc-big" }) {
            closedDocument = reader.tabs[index].document
            closedView = reader.tabs[index].pdfView
            await press(40, .maskCommand)
            await type("big")
            await press(53)
            reader.closeTab(at: index)
            await drain()
            print("      after a search: document freed \(closedDocument == nil), view freed \(closedView == nil)")
            check("a closed tab's PDF is freed after searching (same as without searching)",
                  closedDocument == nil || controlDocument != nil, "control freed: \(controlDocument == nil)")
        }

        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }
}

/// Lets the harness read the candidates' titles in the order given to `begin`.
extension TabSearchView {
    @objc var debugTitles: [String] {
        (Mirror(reflecting: self).children.first { $0.label == "candidates" }?.value as? [TabSearchCandidate])?.map(\.title) ?? []
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = SearchHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
