import AppKit
import PDFKit
@testable import Lookup

// UI checks for View ▸ Page Layout (quiet): the menu and its ticks, switching layouts at the same spot, Cover Alone,
// Fit Page on a two-page spread, and each tab keeping its layout when unloaded and reopened.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class PageLayoutHarness {
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var page: Int { view?.currentPage.flatMap { view?.document?.index(for: $0) } ?? -1 }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func select(_ title: String) {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
    }
    /// View ▸ Page Layout's items, and which are ticked / enabled as validation leaves them.
    var items: [NSMenuItem] {
        NSApp.mainMenu?.items.first { $0.title == "View" }?.submenu?.items.first { $0.title == "Page Layout" }?.submenu?.items
            .filter { !$0.isSeparatorItem } ?? []
    }
    func validated() -> [(title: String, on: Bool, enabled: Bool)] {
        items.map { item in
            let enabled = reader?.validateMenuItem(item) ?? false
            return (item.title, item.state == .on, enabled)
        }
    }
    /// Whether page `index` and the one beside it are both wholly in view.
    func wholeRowInView(_ index: Int, partner: Int) -> Bool {
        guard let view, let document = view.document, let clip = view.documentView?.enclosingScrollView?.contentView else { return false }
        let visible = view.convert(clip.bounds, from: clip).insetBy(dx: -1, dy: -1)
        return [index, partner].allSatisfy { i in
            guard let p = document.page(at: i) else { return false }
            return visible.contains(view.convert(p.bounds(for: view.displayBox), from: p))
        }
    }

    func run() async {
        await pause(900)
        guard let reader, let window = reader.window, reader.tabs.count == 4 else {
            print("ABORT  expected one window with 4 tabs"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        window.setContentSize(NSSize(width: 1200, height: 800))
        select("test-500")
        await pause(200)
        guard let view, let document = view.document else { check("a page view", false); return }
        view.go(to: document.page(at: 40)!)
        await pause(200)

        // The menu.
        check("View ▸ Page Layout: the four layouts, then Cover Alone", items.map(\.title)
              == ["Single Page", "Single Page Continuous", "Two Pages", "Two Pages Continuous", "Cover Alone"], "\(items.map(\.title))")
        // A quiet window isn't key, so items read disabled here; the ticks still follow the tab.
        var states = validated()
        check("…Single Page Continuous ticked to start with", states.filter(\.on).map(\.title) == ["Single Page Continuous"])
        check("no default shortcuts; each can have one in Settings", (Commands.pageLayouts + [Commands.coverAlone]).allSatisfy {
            ShortcutStore.shared.shortcut(for: $0) == nil } && Commands.groups.first { $0.title == "View" }!.commands.contains { $0.id == "coverAlone" })

        // The page's right-click menu leaves PDFKit's layout and next / previous page items to the View menu (the owner's
        // choice, 2026-12-12).
        let click = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: click, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
           let menu = view.menu(for: event) {
            let actions = menu.items.compactMap { $0.action.map(NSStringFromSelector) }
            let separators = menu.items.map(\.isSeparatorItem)
            let tidy = separators.first == false && separators.last == false && !zip(separators, separators.dropFirst()).contains { $0 && $1 }
            check("the page's right-click menu: no page layouts, no Next / Previous Page, its other items kept, no stray separators",
                  ReaderView.droppedMenuActions.isDisjoint(with: actions) && actions.contains("zoomIn:") && tidy,
                  menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))
        } else {
            check("the page's right-click menu", false, "no menu")
        }
        let viewMenu = NSApp.mainMenu?.items.first { $0.title == "View" }?.submenu?.items ?? []
        let turn = viewMenu.filter { $0.title == "Next Page" || $0.title == "Previous Page" }
        check("View ▸ Next Page and Previous Page, no default shortcuts", turn.map(\.title) == ["Next Page", "Previous Page"]
              && turn.map(\.action) == [#selector(ReaderWindowController.nextPageInPDF(_:)), #selector(ReaderWindowController.previousPageInPDF(_:))]
              && turn.allSatisfy { $0.keyEquivalent.isEmpty }, "\(viewMenu.map(\.title))")
        let separatorsMenu = NSMenu()
        for title in ["—", "Copy", "—", "—", "Single Page", "—", "Next Page", "—"] {
            if title == "—" { separatorsMenu.addItem(.separator()); continue }
            let action: Selector = title == "Copy" ? #selector(NSText.copy(_:)) : title == "Next Page" ? NSSelectorFromString("goToNextPage:")
                : NSSelectorFromString("_setSinglePage:")
            separatorsMenu.addItem(NSMenuItem(title: title, action: action, keyEquivalent: ""))
        }
        ReaderView.dropPageItems(from: separatorsMenu)
        check("…dropping them leaves no separator at an end or doubled", separatorsMenu.items.map { $0.isSeparatorItem ? "—" : $0.title } == ["Copy"],
              separatorsMenu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " "))

        // Two Pages Continuous, at the same spot.
        view.setPageLayout(.twoPagesContinuous)
        await pause(200)
        check("Two Pages Continuous: PDFKit's two-up continuous", view.displayMode == .twoUpContinuous)
        check("…at the same page", abs(page - 40) <= 1, "page \(page + 1)")
        states = validated()
        check("…ticked in the menu", states.filter(\.on).map(\.title) == ["Two Pages Continuous"])
        check("…saved with the tab's position", tab?.position?.layout == "twoPagesContinuous")

        // Cover Alone: page 1 by itself, then 2–3 side by side.
        view.setCoverAlone(true)
        await pause(200)
        let cover = document.page(at: 0)!, second = document.page(at: 1)!, third = document.page(at: 2)!
        func docRect(_ p: PDFPage) -> NSRect { view.documentView!.convert(view.convert(p.bounds(for: view.displayBox), from: p), from: view) }
        check("Cover Alone: the first page has its row to itself", view.displaysAsBook
              && abs(docRect(second).minY - docRect(third).minY) < 1 && abs(docRect(cover).minY - docRect(second).minY) > 100,
              "\(docRect(cover)) \(docRect(second)) \(docRect(third))")
        check("…ticked, and saved", validated().first { $0.title == "Cover Alone" }?.on == true && tab?.position?.coverAlone == true)

        // Fit Page fits the whole spread: pages 42 and 43 (after the cover, even pages are on the left) in view.
        view.go(to: document.page(at: 41)!)
        await pause(200)
        view.fitPage()
        await pause(200)
        check("Fit Page with two pages: the whole spread in view", wholeRowInView(41, partner: 42),
              "page \(page + 1), scale \(view.scaleFactor)")
        check("…both its pages count as in view (Find highlights both)", view.pagesInView.map { $0.contains(41) && $0.contains(42) } == true,
              "\(String(describing: view.pagesInView))")

        // Unloaded (3 tabs at most keep a view) and shown again: the same layout, Cover Alone and fit.
        let before = view
        for title in ["a", "b", "c"] { select(title); await pause(150) }
        check("(the tab was unloaded)", reader.tabs.first { $0.title == "test-500" }?.pdfView == nil)
        select("test-500")
        await pause(400)
        check("shown again: Two Pages Continuous, Cover Alone, fitted", self.view !== before && self.view?.displayMode == .twoUpContinuous
              && self.view?.displaysAsBook == true && self.view?.fitsPage == true, "\(String(describing: self.view?.displayMode))")
        check("…at the same spread", wholeRowInView(41, partner: 42), "page \(page + 1)")

        // Closed and reopened (⇧⌘T): still laid out the same.
        if let index = reader.tabs.firstIndex(where: { $0.title == "test-500" }) { reader.closeTab(at: index) }
        await pause(200)
        (NSApp.delegate as? AppDelegate)?.reopenClosedTab(nil)
        await pause(500)
        check("⇧⌘T brings it back two pages, Cover Alone", tab?.title == "test-500" && self.view?.displayMode == .twoUpContinuous
              && self.view?.displaysAsBook == true)

        // Another tab keeps its own (Single Page Continuous); Single Page shows one page at a time.
        select("a")
        await pause(200)
        check("another tab keeps its own layout", self.view?.displayMode == .singlePageContinuous
              && validated().first { $0.title == "Cover Alone" }?.enabled == false)
        self.view?.setPageLayout(.singlePage)
        await pause(200)
        check("Single Page: one page at a time", self.view?.displayMode == .singlePage)
        if let a = self.view, let doc = a.document {
            a.go(to: doc.page(at: 3)!)
            await pause(200)
            check("…going to a page shows it", a.currentPage.map { doc.index(for: $0) } == 3)
            a.go(to: doc.page(at: 4)!)
            await pause(200)
            check("…turning the page updates the page box (the scroll position may not move)",
                  a.pageBox.field.stringValue == (doc.pageLabel(at: 4) ?? "5"), a.pageBox.field.stringValue)
            a.setPageLayout(.singlePageContinuous)
            await pause(200)
            check("back to Single Page Continuous: nothing saved for it", a.displayMode == .singlePageContinuous
                  && reader.selectedTab?.position?.layout == nil)
        }
        print("RESULT \(passes) passed, \(failures) failed, 0 skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = PageLayoutHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
