import AppKit
import PDFKit
@testable import Lookup

// UI checks for the table of contents panel. Drives Preferences and posts mouse events directly,
// so it mostly works while another app has keyboard focus (the window has to be on screen).
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class TocHarness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var panel: ContentsPanelView? { root?.contentsPanel }
    var outline: NSOutlineView? { panel.flatMap { find(NSOutlineView.self, in: $0) } }
    var list: NSScrollView? { panel.flatMap { find(NSScrollView.self, in: $0) } }
    /// The Contents | Bookmarks switch sits `inset` from the panel's top (under the title bar, or 0), the list right below it.
    func listStarts(below inset: CGFloat) -> Bool {
        guard let panel, let list else { return false }
        return panel.sideSwitch.frame.minY >= inset && panel.sideSwitch.frame.maxY <= inset + ContentsPanelView.headerHeight
            && list.frame.minY == inset + ContentsPanelView.headerHeight
    }
    var emptyLabel: NSTextField? { panel?.subviews.compactMap { $0 as? NSTextField }.first }
    var pdfView: PDFView? { reader?.selectedTab?.pdfView }
    var pdf: NSRect { pdfView?.frame ?? .zero }
    var W: CGFloat { root?.bounds.width ?? 0 }
    var H: CGFloat { root?.bounds.height ?? 0 }
    var titlebar: CGFloat { H - (reader?.window?.contentLayoutRect.height ?? 0) }
    var currentPage: Int { pdfView.flatMap { v in v.currentPage.flatMap { v.document?.index(for: $0) } } ?? -1 }

    func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = find(type, in: sub) { return match } }
        return nil
    }
    func label(_ row: Int) -> String { (outline?.item(atRow: row) as? PDFOutline)?.displayLabel ?? "?" }
    var rows: Int { outline?.numberOfRows ?? -1 }
    var selected: String { guard let o = outline, o.selectedRow >= 0 else { return "none" }; return label(o.selectedRow) }
    func row(_ text: String) -> Int { (0..<max(0, rows)).first { label($0) == text } ?? -1 }
    func row(prefix: String) -> Int { (0..<max(0, rows)).first { label($0).hasPrefix(prefix) } ?? -1 }
    func item(atRow row: Int) -> PDFOutline? { row >= 0 ? outline?.item(atRow: row) as? PDFOutline : nil }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    var skips = 0
    /// Posted mouse events only arrive while this app is active; otherwise the check is skipped.
    var mouseActive = false
    func mouseCheck(_ name: String, _ ok: Bool, _ detail: String = "") {
        guard mouseActive else { skips += 1; print("SKIP  \(name)  — app lost focus, mouse events didn't arrive"); return }
        check(name, ok, detail)
    }
    func focus() async {
        NSApp.activate()
        reader?.window?.makeKeyAndOrderFront(nil)
        for _ in 0..<30 where !(NSApp.isActive && reader?.window?.isKeyWindow == true) { await pause(100) }
        mouseActive = NSApp.isActive && reader?.window?.isKeyWindow == true
    }
    var onScreen: Bool {
        let ok = reader?.window?.occlusionState.contains(.visible) == true
        if !ok { skips += 1; print("NOTE  window covered now: skipping a block of slide checks") }
        return ok
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func snapshot(_ name: String) {
        guard let view = root, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    }
    func selectTab(named name: String) async {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.url.lastPathComponent == name }) else {
            print("      (no tab named \(name))"); return
        }
        reader.selectTab(at: index)
        await pause(150)
    }
    func mouse(_ type: NSEvent.EventType, at point: NSPoint) {
        guard let window = reader?.window,
              let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        else { return }
        NSApp.postEvent(event, atStart: false)
    }
    func click(row: Int) async {
        guard let o = outline, row >= 0 else { print("      (no row to click)"); return }
        o.scrollRowToVisible(row)
        let r = o.rect(ofRow: row)
        let p = o.convert(NSPoint(x: r.midX + 30, y: r.midY), to: nil)
        await focus()
        mouse(.leftMouseDown, at: p); mouse(.leftMouseUp, at: p)
        await pause(250)
        mouseActive = mouseActive && NSApp.isActive
    }
    func go(page: Int, y: CGFloat) async {
        guard let v = pdfView, let p = v.document?.page(at: page) else { return }
        v.go(to: PDFDestination(page: p, at: NSPoint(x: 0, y: y)))
        await pause(150)
    }

    func run() async {
        await pause(900)
        reader?.window?.orderFrontRegardless()
        await pause(300)
        let visible = reader?.window?.occlusionState.contains(.visible) == true
        if !visible { print("NOTE  window is covered: slide animations can't run, so their checks are skipped") }
        print("tabs: " + (reader?.tabs.map(\.url.lastPathComponent).joined(separator: ", ") ?? "none"))
        if Preferences.contentsShown {
            // Launched with the panel already open, with the two PDFs that have a table of contents. macOS doesn't
            // always hand files over in the order given (nor sorted by name), so check whichever is on screen: its
            // list fills in right after the window draws.
            let expected = ["toc-big.pdf": (rows: 60, chapter: "Chapter 1"), "toc.pdf": (rows: 8, chapter: "Preface")]
            let onScreen = reader?.selectedTab?.url.lastPathComponent ?? "none"
            let other = onScreen == "toc.pdf" ? "toc-big.pdf" : "toc.pdf"
            check("launch with panel open: list filled in for the tab on screen",
                  rows == expected[onScreen]?.rows && list?.isHidden == false,
                  "\(onScreen): \(rows) rows, list hidden \(String(describing: list?.isHidden))")
            check("launch with panel open: current chapter highlighted", selected == expected[onScreen]?.chapter,
                  "\(onScreen): \(selected)")
            await selectTab(named: other)
            check("launch with panel open: the other tab fills in too (toc.pdf uses the PDF's open flags)",
                  rows == expected[other]?.rows, "\(other): \(rows) rows")
            let extra = ProcessInfo.processInfo.environment["EXTRA_PDF"] ?? ""
            (NSApp.delegate as? AppDelegate)?.open([URL(fileURLWithPath: extra)])
            await pause(300)
            check("launch with panel open: empty message for a PDF without contents",
                  reader?.selectedTab?.url.lastPathComponent == "test-500.pdf" && emptyLabel?.isHidden == false)
            print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
            return
        }
        Preferences.tabBarAnimationDuration = 0
        await selectTab(named: "toc.pdf")
        check("starts with the panel closed", panel?.isHidden == true && pdf.maxX == W, "\(pdf)")

        // Open it.
        let sidebar = pdf.minX   // right of the sidebar's divider
        Preferences.contentsShown = true
        await pause(150)
        check("panel opens right of the sidebar, 260 wide", panel?.isHidden == false && panel?.frame == NSRect(x: sidebar, y: 0, width: 260, height: H),
              "\(panel?.frame ?? .zero)")
        check("page starts right of the panel's divider", pdf.minX == sidebar + 261 && pdf.maxX == W, "\(pdf)")
        if let rv = root, let p = panel, let bar = rv.tabStrip.superview,
           let pi = rv.subviews.firstIndex(of: p), let bi = rv.subviews.firstIndex(of: bar) {
            check("panel is layered under the sidebar (slides out from under it)", pi < bi, "panel \(pi), sidebar \(bi)")
        }
        check("switch and list start under the title bar", listStarts(below: titlebar), "\(list?.frame ?? .zero), title bar \(titlebar)")
        check("top level + Part 1's chapters (PDF marks it open) = 8 rows", rows == 8,
              "\(rows): " + (0..<max(0, rows)).map(label).joined(separator: " | "))
        check("at the start, Preface is highlighted", selected == "Preface", selected)
        let partRow = row(prefix: "Part 1")
        if let o = outline, partRow >= 0, let cell = o.view(atColumn: 0, row: partRow, makeIfNecessary: false),
           let field = find(NSTextField.self, in: cell) {
            check("long titles truncate inside the panel", cell.frame.maxX <= o.bounds.width - 10 && field.frame.maxX <= cell.bounds.width,
                  "title field \(field.frame), cell \(cell.frame), outline width \(o.bounds.width)")
        }
        if let o = outline, let cell = o.view(atColumn: 0, row: row("Chapter 2"), makeIfNecessary: false) {
            let texts = cell.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
            check("rows show the page number", texts.contains("9"), texts.joined(separator: ", "))
        }
        snapshot("toc-1-open")

        // Clicking jumps there and highlights the entry.
        await click(row: row("Chapter 2"))
        mouseCheck("clicking Chapter 2 goes to page 9", currentPage == 8, "page \(currentPage + 1)")
        mouseCheck("Chapter 2 highlighted after the click", selected == "Chapter 2", selected)
        mouseCheck("the page keeps keyboard focus", reader?.window?.firstResponder === pdfView,
              "\(String(describing: reader?.window?.firstResponder))")
        outline?.expandItem(item(atRow: row("Chapter 2")))
        await pause(100)
        await click(row: row("Section C"))
        mouseCheck("clicking Section C goes to page 11", currentPage == 10, "page \(currentPage + 1)")
        mouseCheck("Section C highlighted (it shares page 11 with Section B)", selected == "Section C", selected)

        // Scrolling moves the highlight.
        await go(page: 8, y: 640)
        check("near the top of page 9: Chapter 2", selected == "Chapter 2", selected)
        await go(page: 8, y: 410)
        check("Section A's heading near the top: Section A", selected == "Section A (heading low on the page)", selected)
        await go(page: 20, y: 792)
        check("Chapter 4 is inside collapsed Part 2: Part 2 highlighted", selected.hasPrefix("Part 2"), selected)
        outline?.expandItem(item(atRow: row(prefix: "Part 2")))
        await pause(100)
        check("expanding Part 2 moves the highlight to Chapter 4", selected == "Chapter 4", selected)
        outline?.collapseItem(item(atRow: row(prefix: "Part 2")))
        await pause(100)
        check("collapsing Part 2 moves it back to Part 2", selected.hasPrefix("Part 2"), selected)
        outline?.expandItem(item(atRow: row(prefix: "Part 2")))
        await go(page: 59, y: 792)
        check("last page: Index", selected == "Index with extra whitespace", selected)
        if let o = outline, o.selectedRow >= 0 {
            check("highlighted row scrolled into view", o.visibleRect.intersects(o.rect(ofRow: o.selectedRow)))
        }
        await go(page: 0, y: 792)
        let expandedRows = rows

        // Other tabs.
        await selectTab(named: "test-500.pdf")
        check("PDF without contents: message shown, list hidden", emptyLabel?.isHidden == false && list?.isHidden == true,
              "label hidden \(String(describing: emptyLabel?.isHidden)), list hidden \(String(describing: list?.isHidden))")
        snapshot("toc-2-empty")
        let t0 = CFAbsoluteTimeGetCurrent()
        await selectTab(named: "toc-big.pdf")
        check("big outline: 60 collapsed chapters", rows == 60, "\(rows)")
        await go(page: 44, y: 500)
        check("big outline: highlight follows to Chapter 45", selected == "Chapter 45", selected)
        if let o = outline, o.selectedRow >= 0 {
            check("big outline: highlighted row scrolled into view", o.visibleRect.contains(o.rect(ofRow: o.selectedRow)),
                  "visible \(o.visibleRect), row \(o.rect(ofRow: o.selectedRow))")
        }
        _ = t0
        await selectTab(named: "toc.pdf")
        check("back on toc.pdf: expansion kept", rows == expandedRows, "\(rows) vs \(expandedRows)")
        check("back on toc.pdf: highlight matches page 1", selected == "Preface", selected)

        // Closing stops tracking.
        Preferences.contentsShown = false
        await pause(150)
        check("closed: panel hidden, page full width", panel?.isHidden == true && pdf.maxX == W, "\(pdf)")
        let before = outline?.selectedRow
        await go(page: 20, y: 792)
        check("closed panel doesn't follow the page", outline?.selectedRow == before)
        Preferences.contentsShown = true
        await pause(150)
        check("reopened: catches up with the page", selected == "Chapter 4", selected)

        reader?.window?.orderFrontRegardless()
        await pause(200)
        if onScreen {
        // Slide animation.
        Preferences.contentsShown = false
        await pause(100)
        Preferences.tabBarAnimationDuration = 0.25
        let closedPage = pdf
        Preferences.contentsShown = true
        var samples: [(page: NSRect, panel: NSRect)] = []
        for _ in 0..<14 { await pause(20); samples.append((pdf, panel?.frame ?? .zero)) }
        await pause(200)
        let finalWidth = W - sidebar - 261
        let moving = samples.filter { $0.panel.minX > sidebar - 260 && $0.panel.minX < sidebar }
        check("opening: panel passes through in-between positions", moving.count >= 4,
              moving.map { "\(Int($0.panel.minX))" }.joined(separator: ","))
        check("opening: page keeps its final width while sliding", moving.allSatisfy { $0.page.width == finalWidth },
              moving.map { "\(Int($0.page.width))" }.joined(separator: ","))
        check("opening: page's left edge follows the panel", moving.allSatisfy { $0.page.minX == $0.panel.maxX + 1 })
        check("opening ends where an instant open does", pdf == NSRect(x: sidebar + 261, y: titlebar, width: finalWidth, height: H - titlebar), "\(pdf)")
        samples = []
        Preferences.contentsShown = false
        for _ in 0..<14 { await pause(20); samples.append((pdf, panel?.frame ?? .zero)) }
        await pause(200)
        print("      closing samples (panel x / page x / page w, visible \(reader?.window?.occlusionState.contains(.visible) == true)): " + samples.map { "\(Int($0.panel.minX))/\(Int($0.page.minX))/\(Int($0.page.width))" }.joined(separator: " "))
        let closing = samples.filter { $0.panel.minX > sidebar - 260 && $0.panel.minX < sidebar }
        check("closing: page keeps its final (wider) width and follows the panel",
              !closing.isEmpty && closing.allSatisfy { $0.page.width == closedPage.width && $0.page.minX == $0.panel.maxX + 1 },
              closing.map { "\(Int($0.page.minX))/\(Int($0.page.width))" }.joined(separator: ","))
        check("closing ends where it started", pdf == closedPage && panel?.isHidden == true, "\(pdf)")

        // Both bars at once, with a reversal.
        Preferences.contentsShown = true
        Preferences.tabsHidden = true
        await pause(120)
        Preferences.tabsHidden = false
        await pause(500)
        check("both sliding at once ends in the right place",
              pdf == NSRect(x: sidebar + 261, y: titlebar, width: finalWidth, height: H - titlebar) && panel?.frame.minX == sidebar, "\(pdf)")

        // Hiding the sidebar with the panel open: the panel rides along to the window's left edge.
        samples = []
        Preferences.tabsHidden = true
        for _ in 0..<14 { await pause(20); samples.append((pdf, panel?.frame ?? .zero)) }
        await pause(200)
        print("      sidebar-hide samples (panel x / page x / page w): " + samples.map { "\(Int($0.panel.minX))/\(Int($0.page.minX))/\(Int($0.page.width))" }.joined(separator: " "))
        let riding = samples.filter { $0.panel.minX > 0 && $0.panel.minX < sidebar }
        check("sidebar hiding: panel moves with the sidebar's edge, page follows it",
              riding.count >= 4 && riding.allSatisfy { $0.panel.width == 260 && $0.page.minX == $0.panel.maxX + 1 },
              riding.map { "\(Int($0.panel.minX))/\(Int($0.page.minX))" }.joined(separator: ","))
        check("sidebar hiding: page keeps its final width", riding.allSatisfy { $0.page.width == W - 261 },
              riding.map { "\(Int($0.page.width))" }.joined(separator: ","))
        Preferences.tabsHidden = false
        await pause(450)
        check("sidebar shown again: back to sidebar | panel | page", panel?.frame.minX == sidebar && pdf.minX == sidebar + 261, "\(pdf)")

        } else { print("SKIP  slide animation checks") }

        // Sidebar hidden: the panel moves to the window's left edge.
        Preferences.tabBarAnimationDuration = 0
        Preferences.tabsHidden = true
        await pause(150)
        check("sidebar hidden: panel at the left edge, page right of it",
              panel?.frame.minX == 0 && pdf == NSRect(x: 261, y: titlebar, width: W - 261, height: H - titlebar),
              "panel \(panel?.frame ?? .zero), page \(pdf)")
        check("sidebar hidden: switch and list start under the title bar (window buttons)", listStarts(below: titlebar))
        snapshot("toc-4-no-sidebar")
        Preferences.tabsHidden = false
        await pause(150)

        // Tabs on top: the panel sits below the bar.
        Preferences.tabBarAnimationDuration = 0
        Preferences.tabPosition = .top
        await pause(150)
        let barBottom = titlebar + ReaderContentView.topBarHeight
        check("tabs on top: panel starts below the bar", panel?.frame.minY == barBottom + 1 && pdf.minY == barBottom + 1,
              "panel \(panel?.frame ?? .zero), page \(pdf)")
        check("tabs on top: panel at the left edge, page right of it", panel?.frame.minX == 0 && pdf.minX == 261 && pdf.maxX == W,
              "panel \(panel?.frame ?? .zero), page \(pdf)")
        check("tabs on top: no title-bar gap inside the panel", listStarts(below: 0), "\(list?.frame ?? .zero)")
        snapshot("toc-3-top")
        if onScreen {
        Preferences.tabBarAnimationDuration = 0.25
        Preferences.tabsHidden = true
        await pause(120)
        let midPanel = panel?.frame.minY ?? -1
        check("top bar hiding: panel top moves up with it", midPanel > 0 && midPanel < barBottom + 1, "\(midPanel)")
        await pause(400)
        check("top bar hidden: panel runs to the top edge, list under the title bar",
              panel?.frame.minY == 0 && listStarts(below: titlebar), "\(panel?.frame ?? .zero)")
        } else { print("SKIP  top bar slide checks") }
        Preferences.tabBarAnimationDuration = 0
        Preferences.tabsHidden = false
        Preferences.tabPosition = .side
        await pause(150)

        // Dragging the panel's edge.
        if let rootView = root {
            let start = rootView.convert(NSPoint(x: sidebar + 260, y: H / 2), to: nil)   // the panel's divider
            let wider = NSPoint(x: start.x + 80, y: start.y)
            await focus()
            mouse(.leftMouseDown, at: start); mouse(.leftMouseDragged, at: wider); mouse(.leftMouseUp, at: wider)
            await pause(250)
            mouseCheck("dragging the edge widens the panel", panel?.frame.width == 340 && Preferences.contentsWidth == 340,
                  "\(panel?.frame.width ?? 0), saved \(Preferences.contentsWidth)")
            await focus()
            let far = rootView.convert(NSPoint(x: sidebar + 20, y: H / 2), to: nil)
            mouse(.leftMouseDown, at: wider); mouse(.leftMouseDragged, at: far); mouse(.leftMouseUp, at: far)
            await pause(250)
            mouseCheck("the panel can't get narrower than 160", panel?.frame.width == 160, "\(panel?.frame.width ?? 0)")
            Preferences.contentsWidth = 260
        }

        // A narrow window keeps everything on screen.
        if let window = reader?.window {
            let saved = window.frame
            window.setContentSize(NSSize(width: 400, height: 500))
            await pause(250)
            let p = panel?.frame ?? .zero
            check("narrow window: sidebar, panel and page all fit", pdf.width >= 80 && p.minX > 0 && p.width >= 160
                  && pdf.minX == p.maxX + 1 && pdf.maxX == W,
                  "W \(W), page \(pdf), panel \(p)")
            window.setFrame(saved, display: true)
            await pause(250)
        }

        // Menu title and shortcut.
        if let item = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu?.items
            .first(where: { $0.action == #selector(AppDelegate.toggleContents(_:)) }),
           let delegate = NSApp.delegate as? AppDelegate {
            _ = delegate.validateMenuItem(item)
            check("menu says Hide Table of Contents while open", item.title == "Hide Table of Contents", item.title)
            check("menu shows ⌃⌘C", item.keyEquivalent == "c" && item.keyEquivalentModifierMask == [.command, .control])
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .control], timestamp: 0,
                                            windowNumber: reader?.window?.windowNumber ?? 0, context: nil, characters: "\u{3}",
                                            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8) {
                _ = NSApp.mainMenu?.performKeyEquivalent(with: event)
                await pause(150)
                check("⌃⌘C closes the panel", Preferences.contentsShown == false && panel?.isHidden == true)
                _ = delegate.validateMenuItem(item)
                check("menu then says Show Table of Contents", item.title == "Show Table of Contents", item.title)
                _ = NSApp.mainMenu?.performKeyEquivalent(with: event)
                await pause(150)
                check("⌃⌘C opens it again", Preferences.contentsShown == true && panel?.isHidden == false)
            }
        } else {
            check("View menu has the Table of Contents item", false)
        }

        // Closing the window mid-slide.
        Preferences.tabBarAnimationDuration = 0.5
        Preferences.contentsShown = false
        await pause(60)
        weak var weakReader = reader
        weak var weakRoot = root
        weak var weakPanel = panel
        weak var weakWindow = reader?.window
        reader?.window?.close()
        await pause(500)
        if weakRoot != nil {
            print("      before an event: window \(weakWindow != nil), view \(weakRoot != nil), panel \(weakPanel != nil)")
            // AppKit drains autoreleased objects after each event; a covered, inactive app gets none.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            await pause(300)
        }
        if !visible && !NSApp.isActive {
            skips += 1; print("SKIP  release on close: a covered, inactive app tears closed windows down later (same before this change)")
        } else { check("closing mid-slide releases the window, its view and the panel", weakReader == nil && weakRoot == nil && weakPanel == nil,
              "controller \(weakReader != nil), window \(weakWindow != nil), view \(weakRoot != nil), panel \(weakPanel != nil)") }

        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = TocHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
