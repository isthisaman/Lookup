import AppKit
import PDFKit
@testable import Lookup

// UI checks for split view. The quiet part calls the code the menu items run (a quiet window can't be key);
// with HARNESS_QUIET=0 it also presses ⌘\ ⌥⌘\ ⇧⌘\ ⌃⌘\ ⌘W and clicks into the other half.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class SplitHarness {
    var failures = 0, passes = 0, skips = 0
    var focusLost = false
    let app = NSApp.delegate as! AppDelegate
    let extraPDF = ProcessInfo.processInfo.environment["EXTRA_PDF"] ?? ""

    var reader: ReaderWindowController? {
        NSApp.orderedWindows.compactMap { $0.windowController as? ReaderWindowController }.first { !$0.isClosed }
            ?? app.readerControllers.last
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var tab: ReaderTab? { reader?.selectedTab }
    var partner: ReaderTab? { reader?.splitPartner }
    var focused: NSRect { tab?.pdfView?.frame ?? .zero }
    var other: NSRect { partner?.pdfView?.frame ?? .zero }
    var titles: [String] { reader?.tabs.map(\.title) ?? [] }
    func titled(_ title: String) -> ReaderTab? { reader?.tabs.first { $0.title == title } }
    func onScreen(_ tab: ReaderTab?) -> Bool { tab?.pdfView?.superview != nil && tab?.pdfView?.superview === root }
    var focusLine: NSView? { root.flatMap { child($0, "focusLine") } }
    var tabRows: [TabItemView] { root.map { all(TabItemView.self, in: $0.tabStrip) } ?? [] }
    func row(_ title: String) -> TabItemView? { tabRows.first { $0.title == title } }

    func child<T>(_ object: Any, _ name: String) -> T? {
        var mirror: Mirror? = Mirror(reflecting: object)
        while let m = mirror {
            if let value = m.children.first(where: { $0.label == name })?.value as? T { return value }
            mirror = m.superclassMirror
        }
        return nil
    }
    func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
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
    func select(_ title: String) {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
    }
    /// Index, in the open search's candidate list, of the first one titled `title` (the current tab if `current`).
    func candidate(_ title: String) -> Int? {
        guard let search = root?.overlay,
              let candidates: [TabSearchCandidate] = child(search, "candidates") else { return nil }
        return candidates.firstIndex { $0.title == title }
    }
    func page(_ tab: ReaderTab?) -> Int { tab?.pdfView?.readingPosition?.page ?? -1 }

    /// This app's memory (phys_footprint, MB), measured by checks.sh's helper.
    func footprint(_ n: Int) async -> Double? {
        let out = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
        try? "\(getpid())".write(toFile: "\(out)/mem-ready-\(n)", atomically: true, encoding: .utf8)
        for _ in 0..<100 {
            if let text = try? String(contentsOfFile: "\(out)/mem-result-\(n)", encoding: .utf8), !text.isEmpty {
                let parts = text.split(separator: " ")   // "Footprint: 123 MB"
                guard parts.count >= 3, let value = Double(parts[1]) else { return nil }
                return parts[2] == "KB" ? value / 1024 : value
            }
            await pause(100)
        }
        return nil
    }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 8 else {
            print("ABORT  expected one window with 8 tabs, got \(titles)"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        print("tabs as opened: \(titles), selected \(tab?.title ?? "-")")
        // macOS doesn't always hand the files over in the order given (it may group them by folder and sort them by
        // name), so put the tabs in the order these checks expect and use them in that order, as opening them one by
        // one would: f current, e the tab used before it.
        let order = ["toc", "test-500", "a", "b", "c", "d", "e", "f"]
        for (index, title) in order.enumerated() {
            if let from = reader.tabs.firstIndex(where: { $0.title == title }) { reader.moveTab(from: from, to: index) }
        }
        for title in order { select(title); await pause(50) }
        await pause(300)
        guard titles == order, tab?.title == "f", let first = tab?.pdfView else {
            print("ABORT  couldn't put the tabs in order: \(titles), selected \(tab?.title ?? "-")"); failures += 1; return
        }
        let area = first.frame
        check("not split to start with", partner == nil && focusLine?.isHidden == true)
        await pause(600)
        let memoryBefore = await footprint(1)

        // ⌘\: the current tab first, the tab used before it second.
        reader.toggleSplit()
        check("⌘\\ splits with the previous tab", tab?.title == "f" && partner?.title == "e" && reader.focusedFirst,
              "\(tab?.title ?? "-") | \(partner?.title ?? "-")")
        check("both halves on screen", onScreen(tab) && onScreen(partner))
        check("side by side, filling the page area", focused.minX == area.minX && other.maxX == area.maxX
              && abs(focused.width - other.width) <= 1 && focused.height == area.height && other.height == area.height
              && other.minX == focused.maxX + SplitLayout.dividerThickness, "\(focused) | \(other) in \(area)")
        check("blue line on top of the half you're in", focusLine?.isHidden == false && focusLine?.frame.minY == area.minY
              && focusLine?.frame.minX == focused.minX && focusLine?.frame.width == focused.width
              && focusLine?.frame.height == Theme.splitFocusLineThickness, "\(focusLine?.frame ?? .zero)")
        check("the other half's tab is outlined in the list", row("e")?.isPartner == true && row("f")?.isSelected == true
              && row("f")?.isPartner == false && tabRows.filter(\.isPartner).count == 1)
        check("window title is the half you're in", reader.window?.title == "f.pdf", reader.window?.title ?? "-")
        await pause(800)   // let the second half draw its pages
        if let memoryBefore, let memoryAfter = await footprint(2) {
            print(String(format: "NOTE  memory %.1f MB before splitting, %.1f MB with both halves drawn (+%.1f MB)",
                         memoryBefore, memoryAfter, memoryAfter - memoryBefore)); fflush(stdout)
            check("a split costs one more page view's memory at most", memoryAfter - memoryBefore < 80,
                  String(format: "+%.1f MB", memoryAfter - memoryBefore))
        } else { skips += 1; print("SKIP  split memory: footprint unavailable") }

        // Moving between the halves.
        let leftFrame = focused, rightFrame = other
        select("e")
        check("choosing the other half's tab moves there", tab?.title == "e" && partner?.title == "f" && !reader.focusedFirst)
        check("the halves don't swap places", tab?.pdfView?.frame == rightFrame && partner?.pdfView?.frame == leftFrame)
        check("the blue line moves to that half", focusLine?.frame.minX == rightFrame.minX)
        if let left = titled("f")?.pdfView {
            reader.window?.makeFirstResponder(left)   // what a click into it does
            await pause()
            check("a click into the other half makes it current", tab?.title == "f" && partner?.title == "e" && reader.focusedFirst)
            check("and keys go to it", reader.window?.firstResponder === left)
        }

        // Starting to scroll the other half moves there too; scrolling the half you're in doesn't move.
        // The events go through NSApp.sendEvent, the way real ones arrive (the PDFView itself never sees a
        // scroll: its inner scroll view takes it), placed over the middle of `view` on screen.
        func scroll(_ view: NSView?, phase: Int64 = 0, momentum: Int64 = 0) {
            guard let view, let window = view.window,
                  let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -20, wheel2: 0, wheel3: 0)
            else { return }
            let screen = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
            cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            if let event = NSEvent(cgEvent: cg) { NSApp.sendEvent(event) }
        }
        let leftTab = tab, rightTab = partner
        scroll(rightTab?.pdfView, phase: 2)        // a trackpad scroll already under way (changed)
        await pause()
        check("a scroll already under way doesn't move to the other half", tab === leftTab)
        scroll(rightTab?.pdfView, momentum: 2)     // momentum still coasting
        await pause()
        check("coasting momentum doesn't move to the other half", tab === leftTab)
        scroll(leftTab?.pdfView)
        await pause()
        check("scrolling the half you're in stays there", tab === leftTab && partner === rightTab)
        scroll(rightTab?.pdfView)                  // a mouse wheel step
        await pause()
        check("a wheel step in the other half moves there", tab === rightTab && partner === leftTab && !reader.focusedFirst
              && focusLine?.frame.minX == rightFrame.minX && reader.window?.firstResponder === rightTab?.pdfView,
              "\(tab?.title ?? "-")")
        scroll(leftTab?.pdfView, phase: 1)         // a trackpad scroll starting
        await pause()
        check("starting a trackpad scroll in the other half moves there", tab === leftTab && reader.focusedFirst
              && focusLine?.frame.minX == leftFrame.minX)
        // A trackpad scroll whose first event never reaches the event watcher (the owner's log: a scroll started soon
        // after another arrived only as "changed" events): the other half's own scroll view saying a live scroll or
        // pinch started moves there.
        func liveScroll(_ view: PDFView?, pinch: Bool = false) {
            guard let scrollView = view?.documentView?.enclosingScrollView else { return }
            NotificationCenter.default.post(name: pinch ? NSScrollView.willStartLiveMagnifyNotification : NSScrollView.willStartLiveScrollNotification,
                                            object: scrollView)
        }
        scroll(rightTab?.pdfView, phase: 2)        // only "changed" events reach the watcher…
        await pause()
        check("a scroll seen only mid-way doesn't move by itself", tab === leftTab)
        liveScroll(rightTab?.pdfView)              // …but the other half's scroll view says a live scroll started
        await pause()
        check("a live scroll starting in the other half moves there", tab === rightTab && partner === leftTab && !reader.focusedFirst
              && focusLine?.frame.minX == rightFrame.minX && reader.window?.firstResponder === rightTab?.pdfView)
        liveScroll(rightTab?.pdfView)
        await pause()
        check("a live scroll in the half you're in stays there", tab === rightTab)
        liveScroll(leftTab?.pdfView, pinch: true)
        await pause()
        check("a pinch starting in the other half moves there", tab === leftTab && reader.focusedFirst && focusLine?.frame.minX == leftFrame.minX)

        // Choosing another tab puts it in the half you're in.
        select("a")
        check("another tab replaces the half you're in", tab?.title == "a" && partner?.title == "e" && reader.focusedFirst
              && focused == leftFrame && onScreen(titled("a")) && !onScreen(titled("f")))
        check("a tab change keeps the other half where it was", other == rightFrame)

        // ⌃⇥ changes only the half you're in: it never goes to the other half's tab (that would switch halves).
        if let current = tab, let right = partner {
            let partnerIndex = reader.tabs.firstIndex { $0 === right }
            check("a held ⌃⇥ walk passes over the other half's tab", (1...reader.tabs.count).allSatisfy {
                reader.tabIndex(steps: $0, from: current) != partnerIndex && reader.tabIndex(steps: -$0, from: current) != partnerIndex })
            reader.stepRecentSwitch(by: 1)   // a quick tap (from the menu: at once)
            check("a quick ⌃⇥ goes to the tab used before that isn't on screen, in the same half",
                  tab !== current && tab !== right && partner === right && reader.focusedFirst && focused == leftFrame,
                  "\(tab?.title ?? "-") | \(partner?.title ?? "-")")
            Preferences.quickTapGoesBack = false
            let before = tab
            let expected = before.flatMap { b in reader.tabs.filter { $0 !== right }.firstIndex { $0 === b } }.map { i in
                reader.tabs.filter { $0 !== right }[(i + 1) % (reader.tabs.count - 1)] }
            reader.stepRecentSwitch(by: 1)
            check("with quick taps off, ⌃⇥ goes to the next tab down, past the other half's", tab === expected && partner === right
                  && reader.focusedFirst, "\(tab?.title ?? "-") | \(partner?.title ?? "-")")
            Preferences.quickTapGoesBack = true
            select("a")
        }

        // The find bar sits in the half you're in, and goes when you move to the other half.
        reader.openFind(focus: false)
        let bar = reader.find?.bar.frame ?? .zero
        check("find bar in the top-right corner of the half you're in", bar.maxX <= focused.maxX - FindLook.margin + 0.5
              && bar.maxX >= focused.maxX - 40 && bar.minX >= focused.minX && bar.minY == focused.minY + FindLook.margin,
              "bar \(bar), half \(focused)")
        select("e")
        check("moving to the other half closes the find bar", reader.find?.isOpen == false)
        select("a")

        // The other half stays loaded, however many tabs are used meanwhile.
        for title in ["b", "c", "d", "toc", "test-500", "a"] { select(title) }
        check("the other half's tab stays loaded", partner?.title == "e" && partner?.pdfView != nil && onScreen(partner))
        check("only 3 recent tabs plus it are loaded", reader.tabs.filter { $0.pdfView != nil }.count <= 4,
              "\(reader.tabs.filter { $0.pdfView != nil }.map(\.title))")

        // Stacked.
        Preferences.splitStacked = true
        await pause()
        check("stacked: top and bottom", focused.minY == area.minY && other.maxY == area.maxY && focused.width == area.width
              && other.width == area.width && other.minY == focused.maxY + SplitLayout.dividerThickness, "\(focused) | \(other)")
        check("stacked: the blue line along the top half", focusLine?.frame.width == area.width && focusLine?.frame.minY == area.minY)
        Preferences.splitStacked = false
        await pause()
        check("back side by side", focused == leftFrame && other == rightFrame)

        // While the sidebar slides, the halves keep their final size and only move (no re-rendering).
        Preferences.tabBarAnimationDuration = 0.3
        if reader.window?.occlusionState.contains(.visible) == true {
            var sizes: [NSSize] = []
            Preferences.tabsHidden = true
            for _ in 0..<30 { sizes.append(focused.size); sizes.append(other.size); await pause(15) }
            await pause(200)
            let final = [focused.size, other.size]
            let off = sizes.filter { !final.contains($0) }.count
            check("halves keep one size during a slide", off <= 2 && focused.width > leftFrame.width,
                  "\(off) of \(sizes.count) samples off, final \(final)")
            Preferences.tabBarAnimationDuration = 0
            Preferences.tabsHidden = false
            await pause()
        } else { skips += 1; print("SKIP  slide: window covered, no animation runs") }
        Preferences.tabBarAnimationDuration = 0

        // The resize pointer shows along the whole of each resize strip, also where the strip lies over a page
        // (PDFKit sets its own pointer on every mouse move there), and the page's own pointer just past it.
        func pointer(at point: NSPoint) -> NSCursor? {   // point in the window's content view
            guard let root, let page = [tab?.pdfView, partner?.pdfView].compactMap({ $0 }).first(where: { $0.frame.contains(point) })
            else { return nil }
            NSCursor.operationNotAllowed.set()   // something neither the page nor a strip would set
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: root.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                           windowNumber: reader.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                           clickCount: 0, pressure: 0)!
            page.mouseMoved(with: event)
            return NSCursor.current
        }
        // The sidebar's strip lies over the page while the contents panel is closed, the panel's strip always does.
        for (name, label, panel) in [("resizeHandle", "sidebar", false), ("contentsResizeHandle", "contents panel", true),
                                     ("splitResizeHandle", "split divider", true)] {
            if Preferences.contentsShown != panel {
                Preferences.contentsShown = panel
                await pause(200)
            }
            guard let root, let strip: NSView = child(root, name), !strip.isHidden else {
                check("\(label) resize strip is there", false); continue
            }
            let overPage = NSPoint(x: strip.frame.maxX - 1, y: strip.frame.midY)   // the strip's right edge lies over a page
            let beyond = NSPoint(x: strip.frame.maxX + 12, y: strip.frame.midY)
            check("\(label): resize pointer where the strip lies over the page", pointer(at: overPage) == .resizeLeftRight,
                  "strip \(strip.frame)")
            check("\(label): the page's own pointer just past the strip", pointer(at: beyond).map { $0 != .resizeLeftRight } ?? false)
        }
        Preferences.splitStacked = true
        await pause()
        if let root, let strip: NSView = child(root, "splitResizeHandle") {
            check("stacked divider: up-down pointer over the page below it",
                  pointer(at: NSPoint(x: strip.frame.midX, y: strip.frame.maxY - 1)) == .resizeUpDown, "strip \(strip.frame)")
        }
        Preferences.splitStacked = false
        Preferences.contentsShown = false
        await pause()

        // Swapping the halves: the PDFs change places, the divider stays, the reader stays in the same PDF.
        if let root, let button: NSButton = child(root, "swapButton"), let divider: NSView = child(root, "splitDivider") {
            let here = tab, there = partner, hereFrame = focused, thereFrame = other
            reader.openFind(focus: false)
            reader.swapHalves()
            check("swap: the PDFs change places", tab === here && partner === there && focused == thereFrame && other == hereFrame,
                  "\(focused) | \(other)")
            check("swap: the divider stays put, the blue line goes with your PDF", divider.frame.minX == hereFrame.maxX
                  && focusLine?.frame.minX == thereFrame.minX)
            check("swap: the find bar stays open and moves along", reader.find?.isOpen == true
                  && (reader.find?.bar.frame.maxX ?? 0) <= focused.maxX && (reader.find?.bar.frame.minX ?? 0) >= focused.minX)
            reader.find?.close(restoreFocus: false)
            reader.swapHalves()
            check("swap twice: back where they were", focused == hereFrame && other == thereFrame)

            // The button shows only while the pointer is over the divider (or the button).
            check("no swap button until the pointer is on the divider", !root.isSwapButtonShown && button.isHidden)
            root.updateSwapButton(pointer: NSPoint(x: divider.frame.midX, y: divider.frame.minY + 40))
            check("hovering the divider shows the swap button", root.isSwapButtonShown && !button.isHidden)
            check("on the middle of the divider", abs(button.frame.midX - divider.frame.midX) <= 1
                  && abs(button.frame.midY - divider.frame.midY) <= 1 && button.frame.width == Theme.swapButtonSize, "\(button.frame)")
            root.updateSwapButton(pointer: NSPoint(x: button.frame.midX, y: button.frame.midY))
            check("it stays while the pointer is on it", root.isSwapButtonShown)
            check("over the button the page shows a plain arrow", root.resizeCursor(atWindowPoint:
                    root.convert(NSPoint(x: button.frame.maxX - 2, y: button.frame.midY), to: nil)) == .arrow)
            button.performClick(nil)
            check("clicking it swaps the halves", tab === here && focused == thereFrame && other == hereFrame)
            button.performClick(nil)
            root.updateSwapButton(pointer: NSPoint(x: divider.frame.midX + 80, y: divider.frame.midY))
            await pause(300)
            check("moving off the divider hides it", !root.isSwapButtonShown && button.isHidden)

            Preferences.splitStacked = true
            await pause()
            root.updateSwapButton(pointer: NSPoint(x: divider.frame.minX + 40, y: divider.frame.midY))
            check("stacked: shows on the middle of the horizontal divider", root.isSwapButtonShown
                  && abs(button.frame.midX - divider.frame.midX) <= 1 && abs(button.frame.midY - divider.frame.midY) <= 1)
            button.performClick(nil)
            check("stacked: swapping puts your PDF at the bottom", tab === here && focused.minY > other.minY)
            button.performClick(nil)
            Preferences.splitStacked = false
            root.updateSwapButton(pointer: .zero)
            await pause(300)
        } else { check("swap button and divider are there", false) }

        // ⌘\ again: un-split, both tabs stay open.
        let count = reader.tabs.count
        reader.toggleSplit()
        check("⌘\\ in a split un-splits", partner == nil && focused == area && focusLine?.isHidden == true)
        check("both tabs stay open", reader.tabs.count == count && titled("e") != nil && !onScreen(titled("e")))
        check("no tab outlined any more", tabRows.allSatisfy { !$0.isPartner })
        if let root {
            root.updateSwapButton(pointer: NSPoint(x: area.midX, y: area.midY))
            check("no swap button without a split", !root.isSwapButtonShown)
        }

        // ⇧⌘\ choosing the current PDF: the same PDF in both halves.
        select("test-500")
        if let view = tab?.pdfView, let target = view.document?.page(at: 99) { view.go(to: target) }
        reader.openSearch(forSplit: true)
        check("⇧⌘\\ opens the list to choose the other half", root?.overlay != nil
              && root?.overlay?.field.placeholderAttributedString?.string == "Open a PDF in the other half")
        if let index = candidate("test-500") {
            reader.chooseSearchResult(index)
            await pause()
            let copies = reader.tabs.filter { $0.title == "test-500" }
            check("choosing the current PDF shows it in both halves", copies.count == 2 && partner?.title == "test-500"
                  && tab?.title == "test-500" && partner !== tab, titles.joined(separator: ","))
            check("as a second tab right after it, sharing the loaded file", reader.tabs.firstIndex { $0 === partner }
                  == (reader.tabs.firstIndex { $0 === tab } ?? -9) + 1 && partner?.document === tab?.document)
            check("the second half starts where the first was", page(partner) == 99, "page \(page(partner) + 1)")
            if let view = partner?.pdfView, let target = view.document?.page(at: 299) { view.go(to: target) }
            check("each half scrolls on its own", page(partner) == 299 && page(tab) == 99)
        } else { check("the current PDF is in the list", false) }

        // ⌘W closes the half you're in; the other fills the window.
        let survivor = partner
        reader.closeTab(at: reader.selectedIndex)
        check("closing the half you're in ends the split, the other half fills the window",
              partner == nil && tab === survivor && focused == area && page(tab) == 299)

        // ⇧⌘\ with a recent PDF that isn't open.
        if !extraPDF.isEmpty {
            NSDocumentController.shared.noteNewRecentDocumentURL(URL(fileURLWithPath: extraPDF))
            reader.openSearch(forSplit: true)
            if let index = candidate("extra") {
                reader.chooseSearchResult(index)
                await pause()
                check("a recent PDF opens in the other half", partner?.title == "extra" && titled("extra") != nil && onScreen(partner))
            } else { check("the recent PDF is in the list", false) }
            // Closing the other half's tab (e.g. from the list) ends the split; you stay where you were.
            let stay = tab
            if let index = reader.tabs.firstIndex(where: { $0 === partner }) { reader.closeTab(at: index) }
            check("closing the other half ends the split", partner == nil && tab === stay && focused == area)
        }

        // Open in Split View: View menu, and the page's and a tab's right-click menus.
        let viewItem = NSApp.mainMenu?.item(withTitle: "View")?.submenu?.items
            .first { $0.action == #selector(ReaderWindowController.openInSplitView(_:)) }
        check("View ▸ Open in Split View, with no shortcut of its own", viewItem?.title == "Open in Split View"
              && viewItem?.keyEquivalent == "")
        select("a")
        if partner != nil { reader.toggleSplit() }
        if let current = tab, let strip = root?.tabStrip {
            let count = reader.tabs.count
            let pageItems = reader.pageMenuItems(for: current)
            check("the page's right-click menu offers Open in Split View, then Open in New Window",
                  pageItems.map(\.title) == ["Open in Split View", "Open in New Window"], "\(pageItems.map(\.title))")
            check("Open in Split View is offered for the PDF you're reading", pageItems.first.map(reader.validateMenuItem) == true)
            if let item = pageItems.first { reader.openTabInSplitFromMenu(item) }
            await pause()
            check("it shows the same PDF in the other half, as a second tab at the same page", partner != nil
                  && partner !== current && partner?.document === current.document && reader.tabs.count == count + 1
                  && page(partner) == page(current), "\(titles)")
            check("the half you're in stays", tab === current && onScreen(current) && onScreen(partner))
            check("then it's offered no more: the other half has that PDF already", !reader.canOpenInSplit(current)
                  && partner.map { !reader.canOpenInSplit($0) } == true)
            let copy = partner
            if let c = reader.tabs.firstIndex(where: { $0.title == "c" }),   // not "b": the next checks close "b"
               let menu = reader.tabStrip(strip, menuForTabAt: c),
               let item = menu.items.first(where: { $0.title == "Open in Split View" }) {
                check("a tab's right-click menu offers it too", reader.validateMenuItem(item))
                reader.openTabInSplitFromMenu(item)
                await pause()
                check("from a tab's menu, that tab goes beside the one you're reading", partner?.title == "c"
                      && tab === current && reader.tabs.count == count + 1, "\(titles)")
            } else {
                check("a tab's right-click menu offers it too", false, "no item")
            }
            check("the copy the other half showed stays open as a tab", reader.tabs.contains { $0 === copy })
            reader.unsplit()
            if let index = reader.tabs.firstIndex(where: { $0 === copy }) { reader.closeTab(at: index) }
            await pause()
            check("back to where it started", partner == nil && reader.tabs.count == count, "\(titles)")
        } else {
            check("Open in Split View: a tab to try it on", false)
        }

        // Typing a page number in the other half, then ⌘K: the bar stays, and the reader stays in this half.
        select("a")
        reader.toggleSplit()
        await pause()
        if let here = tab, let there = partner, let otherView = there.pdfView {
            otherView.beginPageEntry()
            await pause()
            reader.openSearch(forSplit: false)
            await pause(300)
            check("⌘K while typing a page in the other half: the bar stays and you stay in this half",
                  root?.overlay != nil && tab === here && partner === there && otherView.pageBox.isEditing == false,
                  "\(tab?.title ?? "-") / \(partner?.title ?? "-"), bar \(root?.overlay != nil)")
            root?.overlay?.onDismiss?()
            await pause()
        } else {
            check("a split to type a page in", false)
        }
        reader.unsplit()
        await pause()

        // Closing some other tab keeps the split.
        select("a")
        reader.toggleSplit()
        let pair = (tab?.title, partner?.title)
        if let index = reader.tabs.firstIndex(where: { $0.title == "b" }) { reader.closeTab(at: index) }
        check("closing an unrelated tab keeps the split", tab?.title == pair.0 && partner?.title == pair.1)

        // A split comes back with the session (⌃⇧T) and with ⇧⌘T, the same PDF twice included.
        select(partner?.title ?? "")   // in the second half now
        reader.toggleSplit()           // un-split, then split with the same PDF twice
        reader.openSearch(forSplit: true)
        if let index = candidate(tab?.title ?? "") { reader.chooseSearchResult(index) }
        select(partner?.title ?? "")   // focus the second copy, in the second half
        let savedTitles = titles, savedFocusedFirst = reader.focusedFirst
        app.saveSession()
        check("the session remembers the split", Session.saved.first?.splitPartner != nil
              && Session.saved.first?.focusedFirst == savedFocusedFirst)
        reader.window?.close()
        await pause(300)
        check("closing a split window remembers it for ⇧⌘T",
              RecentlyClosed.shared.items.last.map { if case .window(let w) = $0 { return w.splitPartner != nil } else { return false } } == true)
        app.reopenClosedTab(nil)
        await pause(300)
        check("⇧⌘T brings the window back split", partner != nil && titles == savedTitles
              && self.reader?.focusedFirst == savedFocusedFirst
              && partner?.title == tab?.title && partner !== tab, "\(titles) | \(tab?.title ?? "-")/\(partner?.title ?? "-")")
        self.reader?.window?.close()
        await pause(300)
        app.restoreLastSession(nil)
        await pause(300)
        check("⌃⇧T brings the window back split, the same PDF in both halves", partner != nil && titles == savedTitles
              && self.reader?.focusedFirst == savedFocusedFirst && partner?.title == tab?.title && partner !== tab
              && onScreen(tab) && onScreen(partner), "\(titles)")

        if !QuietMode.isOn { await keyboardChecks() } else {
            skips += 1; print("SKIP  keyboard and click checks (⌘\\ ⌥⌘\\ ⇧⌘\\ ⌃⌘\\ ⌘W, click into a half): need focus")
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
        await pause(100)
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
        guard isKey, let reader else { skips += 1; print("SKIP  keyboard checks: couldn't get focus"); return }
        focusLost = false
        if partner != nil { reader.toggleSplit() }
        select("a")
        let backslash: CGKeyCode = 42
        await press(backslash, .maskCommand)                          // ⌘\
        check("⌘\\ splits", partner != nil && tab?.title == "a")
        let before = (tab, partner)
        await press(backslash, [.maskCommand, .maskAlternate])        // ⌥⌘\
        check("⌥⌘\\ moves to the other half", tab === before.1 && partner === before.0)
        await press(backslash, [.maskCommand, .maskAlternate])
        check("⌥⌘\\ again moves back", tab === before.0)

        // A real click into the other half.
        if let view = partner?.pdfView, let window = reader.window {
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                   clickCount: 1, pressure: 1)!, atStart: false)
            }
            await pause(300)
            check("clicking into the other half makes it current", tab === before.1, tab?.title ?? "-")
        }

        await press(backslash, [.maskCommand, .maskControl])          // ⌃⌘\
        check("⌃⌘\\ stacks the halves", Preferences.splitStacked && (partner?.pdfView?.frame.minX == tab?.pdfView?.frame.minX))
        await press(backslash, [.maskCommand, .maskControl])
        check("⌃⌘\\ again puts them side by side", !Preferences.splitStacked)

        await press(backslash, [.maskCommand, .maskShift])            // ⇧⌘\
        check("⇧⌘\\ opens the list for the other half", root?.overlay != nil
              && root?.overlay?.field.placeholderAttributedString?.string == "Open a PDF in the other half")
        await press(53)                                                // Esc
        check("Esc closes it, the split stays", root?.overlay == nil && partner != nil)

        let count = reader.tabs.count, other = partner
        await press(13, .maskCommand)                                  // ⌘W
        check("⌘W closes the half you're in; the other fills the window", partner == nil && tab === other
              && reader.tabs.count == count - 1)
        await press(backslash, .maskCommand)
        await press(backslash, .maskCommand)
        check("⌘\\ twice: split, then un-split with both tabs open", partner == nil && reader.tabs.count == count - 1)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = SplitHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
