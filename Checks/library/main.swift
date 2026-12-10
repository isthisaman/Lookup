import AppKit
import PDFKit
@testable import Lookup

// UI checks for dragging tabs to reorder them and for ⌘K finding PDFs in the search folders. The quiet part
// drives the tab rows' mouse handlers and the search directly; with HARNESS_QUIET=0 it also drags a tab with
// posted mouse events.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class LibraryHarness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0, passes = 0, skips = 0
    var focusLost = false
    let app = NSApp.delegate as! AppDelegate

    var reader: ReaderWindowController? {
        NSApp.orderedWindows.compactMap { $0.windowController as? ReaderWindowController }.first { !$0.isClosed }
            ?? app.readerControllers.last
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var titles: [String] { reader?.tabs.map(\.title) ?? [] }
    var selected: String { reader?.selectedTab?.title ?? "-" }
    var rows: [TabItemView] {
        guard let strip = root?.tabStrip else { return [] }
        return all(TabItemView.self, in: strip).filter { $0.accessibilityRole() == .radioButton }.sorted { $0.index < $1.index }
    }
    var rowTitles: [String] { rows.map(\.title) }

    func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }
    func child<T>(_ object: Any, _ name: String) -> T? {
        var mirror: Mirror? = Mirror(reflecting: object)
        while let m = mirror {
            if let value = m.children.first(where: { $0.label == name })?.value as? T { return value }
            mirror = m.superclassMirror
        }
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

    /// A mouse event over `row`, moved by `offset` (in the row's own coordinates, y down) from its middle.
    func mouse(_ type: NSEvent.EventType, _ row: TabItemView, by offset: NSPoint = .zero) -> NSEvent {
        let point = row.convert(NSPoint(x: row.bounds.midX + offset.x, y: row.bounds.midY + offset.y), to: nil)
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: reader?.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                  clickCount: 1, pressure: 1)!
    }
    /// A mouse event at `start` (window coordinates) moved by `offset` (x right, y down, like the list).
    func mouse(_ type: NSEvent.EventType, at start: NSPoint, by offset: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: start.x + offset.x, y: start.y - offset.y), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: reader?.window?.windowNumber ?? 0,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    /// Presses `row`, drags it by `offset` in a few steps (measured from where the press was, like a real
    /// pointer: the row itself moves along), and lets go.
    func drag(_ row: TabItemView, by offset: NSPoint) async {
        let start = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        row.mouseDown(with: mouse(.leftMouseDown, at: start, by: .zero))
        for step in 1...4 {
            let part = CGFloat(step) / 4
            row.mouseDragged(with: mouse(.leftMouseDragged, at: start, by: NSPoint(x: offset.x * part, y: offset.y * part)))
            await pause(30)
        }
        row.mouseUp(with: mouse(.leftMouseUp, at: start, by: offset))
        await pause(250)
    }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 4 else {
            print("ABORT  expected one window with 4 tabs, got \(titles)"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        // Recent PDFs outlive a run (only the test app's settings are cleared), and a PDF opened in an earlier run
        // would be listed as recent rather than as a folder PDF: start without any.
        NSDocumentController.shared.clearRecentDocuments(nil)
        print("tabs: \(titles)")

        // Dragging a tab down the sidebar.
        guard let first = rows.first else { check("tab rows are there", false); return }
        let step = (rows.count > 1 ? rows[1].frame.minY - rows[0].frame.minY : 30)
        let firstSlot = first.frame.minY
        let press = first.convert(NSPoint(x: first.bounds.midX, y: first.bounds.midY), to: nil)
        first.mouseDown(with: mouse(.leftMouseDown, at: press, by: .zero))
        first.mouseDragged(with: mouse(.leftMouseDragged, at: press, by: NSPoint(x: 0, y: 2)))
        check("a press selects the tab at once", selected == "a")
        check("a tiny move doesn't start a drag", root?.tabStrip.isDraggingTab == false)
        first.mouseDragged(with: mouse(.leftMouseDragged, at: press, by: NSPoint(x: 0, y: step * 2.2)))
        await pause(250)
        check("moving further lifts the tab", root?.tabStrip.isDraggingTab == true && (first.layer?.zPosition ?? 0) > 0)
        let below = rows.first { $0.title == "b" }
        check("the others slide up to make room", below.map { abs($0.frame.minY - firstSlot) < 1 } == true,
              "b at \(below?.frame.minY ?? -1), first slot \(firstSlot)")
        first.mouseUp(with: mouse(.leftMouseUp, at: press, by: NSPoint(x: 0, y: step * 2.2)))
        await pause(250)
        check("dropping it there moves it", titles == ["b", "c", "a", "d"], "\(titles)")
        check("the list shows the new order", rowTitles == titles, "\(rowTitles)")
        check("the dragged tab stays selected", selected == "a" && rows.first { $0.isSelected }?.title == "a"
              && reader.window?.title == "a.pdf")
        check("nothing stays lifted", rows.allSatisfy { ($0.layer?.zPosition ?? 0) == 0 && $0.alphaValue == 1 }
              && root?.tabStrip.isDraggingTab == false)

        // A plain click doesn't move anything; dragging past the end stops at the end.
        if let c = rows.first(where: { $0.title == "c" }) {
            c.mouseDown(with: mouse(.leftMouseDown, c))
            c.mouseUp(with: mouse(.leftMouseUp, c))
            check("a click just selects", titles == ["b", "c", "a", "d"] && selected == "c")
            await drag(c, by: NSPoint(x: 0, y: 900))
            check("dragging past the end puts it last", titles == ["b", "a", "d", "c"], "\(titles)")
        }
        if let d = rows.first(where: { $0.title == "d" }) {
            await drag(d, by: NSPoint(x: 0, y: -900))
            check("dragging past the top puts it first", titles == ["d", "b", "a", "c"], "\(titles)")
        }

        // The split, ⌘1 and the saved session follow the new order. (Pressing a tab selects it, so in a split
        // drag the tab that's on screen: pressing another would put it in the half you're in, as a click does.)
        reader.selectTab(at: reader.tabs.firstIndex { $0.title == "a" } ?? 0)
        reader.toggleSplit()
        let pair = (reader.selectedTab?.title, reader.splitPartner?.title)
        let before = titles
        if let a = rows.first(where: { $0.title == "a" }) { await drag(a, by: NSPoint(x: 0, y: step * 2)) }
        check("in a split, dragging moves the tab", titles != before, "\(before) → \(titles)")
        check("reordering keeps the split's halves", reader.selectedTab?.title == pair.0 && reader.splitPartner?.title == pair.1
              && rows.first { $0.isPartner }?.title == pair.1, "\(titles)")
        reader.toggleSplit()
        check("⌘1 means the first tab in the new order", reader.tabs.first?.title == titles.first)
        app.saveSession()
        check("the session keeps the new order", Session.saved.first?.tabs.map { ($0.path as NSString).lastPathComponent }
              == titles.map { $0 + ".pdf" }, "\(Session.saved.first?.tabs.map(\.path) ?? [])")

        // Tabs on top: dragging along the bar.
        Preferences.tabPosition = .top
        await pause(200)
        if let firstTop = rows.first, rows.count > 1 {
            let order = titles
            let across = rows[1].frame.minX - rows[0].frame.minX
            await drag(firstTop, by: NSPoint(x: across * 1.2, y: 0))
            check("tabs on top: dragging across the bar moves it", titles == [order[1], order[0], order[2], order[3]], "\(titles)")
        }
        Preferences.tabPosition = .side
        await pause(200)

        await folderChecks(reader)
        settingsChecks()
        await titleChecks(reader)

        if !QuietMode.isOn { await mouseChecks() } else {
            skips += 1; print("SKIP  a real mouse drag: needs focus")
        }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    // MARK: The PDF's name after switching tabs

    func titleChecks(_ reader: ReaderWindowController) async {
        guard let root else { return }
        await pause(1500)   // let any earlier name fade
        check("no name showing when nothing switched", !root.isTitleBannerShown)
        guard let other = reader.tabs.first(where: { $0 !== reader.selectedTab }),
              let index = reader.tabs.firstIndex(where: { $0 === other }) else { return }
        reader.selectTab(at: index)
        await pause(150)
        let page = reader.selectedTab?.pdfView?.frame ?? .zero, banner = root.titleBannerFrame ?? .zero
        check("switching tabs shows the PDF's name", root.isTitleBannerShown && root.titleBannerText == other.title,
              root.titleBannerText ?? "none")
        check("a short name is drawn on one line", root.titleBannerLines == 1, "\(root.titleBannerLines ?? 0) lines")
        check("at the top centre of the page", abs(banner.midX - page.midX) <= 1 && banner.minY == page.minY + FindLook.margin
              && banner.height == FindLook.height, "\(banner) on \(page)")
        await pause(1500)
        check("it fades after a moment", !root.isTitleBannerShown)
        reader.selectTab(at: index)
        await pause(100)
        check("choosing the tab already shown doesn't show it again", !root.isTitleBannerShown)

        // In a split: moving to the other half shows that half's PDF, in that half; swapping or un-splitting doesn't.
        reader.toggleSplit()
        await pause(100)
        check("splitting (same tab in front) doesn't show it", !root.isTitleBannerShown)
        if let partner = reader.splitPartner, let partnerIndex = reader.tabs.firstIndex(where: { $0 === partner }) {
            reader.selectTab(at: partnerIndex)
            await pause(150)
            let half = reader.selectedTab?.pdfView?.frame ?? .zero, inHalf = root.titleBannerFrame ?? .zero
            check("moving to the other half shows its name, over that half", root.titleBannerText == partner.title
                  && abs(inHalf.midX - half.midX) <= 1, "\(inHalf) on \(half)")
            await pause(1500)
            reader.swapHalves()
            await pause(100)
            check("swapping the halves doesn't show it", !root.isTitleBannerShown)
            reader.openFind(focus: false)
            if let back = reader.tabs.firstIndex(where: { $0 === reader.splitPartner }) { reader.selectTab(at: back) }
            reader.openFind(focus: false)
            await pause(150)
            if let find = reader.find?.bar.frame, let shown = root.titleBannerFrame, reader.find?.isOpen == true {
                check("never under the find bar", !find.insetBy(dx: -6, dy: 0).intersects(shown), "\(shown) vs \(find)")
            }
            reader.find?.close(restoreFocus: false)
            await pause(1500)
        }
        reader.toggleSplit()
        await pause(100)
        check("un-splitting doesn't show it", !root.isTitleBannerShown)
    }

    // MARK: Settings ▸ Switching tabs (the window is built, never shown)

    func settingsChecks() {
        guard let view = SettingsWindowController.shared.window?.contentViewController?.view else {
            check("Settings window builds", false); return
        }
        let boxes = all(NSButton.self, in: view).filter { $0.title.hasPrefix("A quick") }
        check("Settings has the quick-tap checkbox, ticked, naming the key", boxes.count == 1 && boxes.first?.state == .on
              && boxes.first?.title.contains("⌃⇥") == true, boxes.first?.title ?? "none")
        let field = all(NSTextField.self, in: view).first { $0.accessibilityLabel() == "Quick tap time in milliseconds" }
        let stepper = all(NSStepper.self, in: view).first { $0.accessibilityLabel() == "Quick tap time in milliseconds" }
        check("…and the time, 200 ms", field?.integerValue == 200 && stepper?.integerValue == 200)
        Preferences.quickTapGoesBack = false
        check("unticked: the time is greyed out", field?.isEnabled == false && stepper?.isEnabled == false
              && boxes.first?.state == .off)
        Preferences.quickTapGoesBack = true
        if let stepper {
            stepper.integerValue = 250
            _ = stepper.sendAction(stepper.action, to: stepper.target)
            check("the arrows change the time", Preferences.quickTapMilliseconds == 250 && field?.integerValue == 250)
        }
        Preferences.quickTapMilliseconds = 5000
        check("times are kept within 50…1000 ms", Preferences.quickTapMilliseconds == 1000 && field?.integerValue == 1000)
        Preferences.quickTapMilliseconds = 200
        // A typed time is kept however typing ends (Tab, a click elsewhere, closing Settings), not only with Return;
        // one out of range is brought into range instead of keeping the cursor in the field.
        if let field, let window = field.window, window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView {
            editor.string = "300"
            window.makeFirstResponder(nil)
            check("a typed time is kept when typing ends without Return", Preferences.quickTapMilliseconds == 300,
                  "\(Preferences.quickTapMilliseconds)")
            if window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView {
                editor.string = "9999"
                let left = window.makeFirstResponder(nil)
                check("…one out of range is brought into range", left && Preferences.quickTapMilliseconds == 1000
                      && field.integerValue == 1000, "\(Preferences.quickTapMilliseconds)")
            }
        } else {
            check("(the time field takes typing)", false)
        }
        Preferences.quickTapMilliseconds = 200
    }

    // MARK: Search folders

    func folderChecks(_ reader: ReaderWindowController) async {
        // A folder tree: PDFs at two levels, and one that's open as a tab.
        let fm = FileManager.default
        let tree = URL(fileURLWithPath: outDir).appendingPathComponent("tree")
        try? fm.removeItem(at: tree)
        try? fm.createDirectory(at: tree.appendingPathComponent("Physics/QFT"), withIntermediateDirectories: true)
        let sample = reader.tabs.first!.url
        for name in ["Zeta Notes.pdf", "Physics/Omega Lectures.pdf", "Physics/QFT/Sigma Problems.pdf"] {
            try? fm.copyItem(at: sample, to: tree.appendingPathComponent(name))
        }
        let openOne = tree.appendingPathComponent("Physics/Omega Lectures.pdf")
        app.open([openOne], in: reader)
        await pause(200)
        Preferences.searchFolders = [tree.path]
        Preferences.searchesFolders = true

        func candidates() -> [TabSearchCandidate] {
            guard let search = root?.overlay else { return [] }
            return child(search, "candidates") ?? []
        }
        func folderTitles() -> [String] { candidates().filter { $0.kind == .folder }.map(\.title).sorted() }

        reader.openSearch(forSplit: false)
        let scanStart = CACurrentMediaTime()
        var scanDone: Double?
        for _ in 0..<200 where folderTitles().isEmpty {
            await pause(50)
            if scanDone == nil, !FolderLibrary.shared.current.isEmpty { scanDone = (CACurrentMediaTime() - scanStart) * 1000 }
        }
        print(String(format: "NOTE  scan done after %@ ms, list showed it after %.0f ms (library has %d)",
                     scanDone.map { String(format: "%.0f", $0) } ?? "never", (CACurrentMediaTime() - scanStart) * 1000,
                     FolderLibrary.shared.current.count)); fflush(stdout)
        check("⌘K lists PDFs from the search folders, at any depth", folderTitles() == ["Sigma Problems", "Zeta Notes"], "\(folderTitles())")
        check("a folder PDF that's open shows once, as the tab", candidates().filter { $0.title == "Omega Lectures" }.map(\.kind) == [.tab])
        check("placeholder mentions PDFs", root?.overlay?.field.placeholderAttributedString?.string == "Search tabs and PDFs")
        if let search = root?.overlay {
            let order = search.results.map { candidates()[$0.index].kind }
            let firstFolder = order.firstIndex(of: .folder) ?? -1
            check("folder PDFs come after the tabs", firstFolder > 0 && (order.lastIndex(of: .tab) ?? -1) < firstFolder, "\(order)")

            // A click in the search box but off the text (its margin, as the window would deliver it) keeps the bar
            // and what's typed; a click on the backdrop closes it. (A quiet window gets no posted clicks, so the click
            // goes to the view the window's hit test finds.)
            func click(atSearchPoint point: NSPoint) {
                guard let container = search.superview, let window = search.window else { return }
                let inContainer = search.convert(point, to: container)
                let event = NSEvent.mouseEvent(with: .leftMouseDown, location: search.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                container.hitTest(inContainer)?.mouseDown(with: event)
            }
            if let box = search.field.superview {
                search.field.stringValue = "zeta"
                click(atSearchPoint: NSPoint(x: box.frame.minX + 6, y: box.frame.midY))
                check("a click in the search box's margin keeps the bar and what's typed", root?.overlay === search
                      && search.field.stringValue == "zeta")
                click(atSearchPoint: NSPoint(x: box.frame.midX, y: box.frame.minY + 3))
                check("…below the text too", root?.overlay === search)
                click(atSearchPoint: NSPoint(x: search.bounds.minX + 4, y: search.bounds.minY + 4))
                check("a click on the backdrop closes it", root?.overlay == nil)
                reader.openSearch(forSplit: false)
                await pause(100)
            } else {
                check("the search box", false)
            }
        }

        // A file added while the bar is closed shows up on the next ⌘K (the list updates when the scan ends).
        root?.overlay?.onDismiss?()
        try? fm.copyItem(at: sample, to: tree.appendingPathComponent("Physics/QFT/Tau Notes.pdf"))
        reader.openSearch(forSplit: false)
        for _ in 0..<30 where !folderTitles().contains("Tau Notes") { await pause(50) }
        check("a new file is found on the next search", folderTitles().contains("Tau Notes"), "\(folderTitles())")

        // Choosing a folder PDF opens it as a tab.
        if let index = candidates().firstIndex(where: { $0.title == "Sigma Problems" }) {
            reader.chooseSearchResult(index)
            await pause(300)
            check("choosing a folder PDF opens it", reader.selectedTab?.title == "Sigma Problems" && root?.overlay == nil)
        } else { check("Sigma Problems is listed", false) }

        // Turned off: no folder PDFs.
        Preferences.searchesFolders = false
        reader.openSearch(forSplit: false)
        await pause(300)
        check("with the setting off, no folder PDFs", folderTitles().isEmpty, "\(folderTitles())")
        root?.overlay?.onDismiss?()
        Preferences.searchesFolders = true

        // The split view's ⇧⌘\ list offers them too.
        reader.openSearch(forSplit: true)
        for _ in 0..<30 where folderTitles().isEmpty { await pause(50) }
        if let index = candidates().firstIndex(where: { $0.title == "Zeta Notes" }) {
            reader.chooseSearchResult(index)
            await pause(300)
            check("⇧⌘\\ can put a folder PDF in the other half", reader.splitPartner?.title == "Zeta Notes")
            reader.toggleSplit()
        } else { check("Zeta Notes is listed for the split", false) }
    }

    // MARK: A real drag (focus runs only)

    var isKey: Bool { NSApp.isActive && reader?.window?.isKeyWindow == true }

    func mouseChecks() async {
        for _ in 0..<20 where !isKey {
            NSApp.activate()
            reader?.window?.makeKeyAndOrderFront(nil)
            await pause(100)
        }
        guard isKey, rows.count > 2 else { skips += 1; print("SKIP  a real mouse drag: couldn't get focus"); return }
        let order = titles
        let row = rows[0], step = rows[1].frame.minY - rows[0].frame.minY
        let start = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        // 1.2 rows down: the tab's middle is then over the second slot.
        for (type, dy) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseDragged, step * 0.5), (.leftMouseDragged, step * 0.9),
                           (.leftMouseDragged, step * 1.2), (.leftMouseUp, step * 1.2)] {
            NSApp.postEvent(mouse(type, at: start, by: NSPoint(x: 0, y: dy)), atStart: false)
            await pause(60)
        }
        await pause(300)
        check("a real mouse drag reorders the tabs", titles == [order[1], order[0]] + order.dropFirst(2), "\(order) → \(titles)")
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = LibraryHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
