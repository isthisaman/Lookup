import AppKit
import PDFKit
@testable import Lookup

// UI checks for Fit Page (⌘0): the whole page in view, kept fitted when the view is resized, kept when the tab
// is unloaded and reloaded, ended by any other zoom. Drives the page view directly (no keys), so it runs quietly.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class FitPageHarness {
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64 = 200) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func select(_ title: String) {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
    }
    func go(_ index: Int) {
        guard let view, let target = view.document?.page(at: index) else { return }
        view.go(to: target)
    }

    /// Where page `index` is, and the visible area, both in the page view's coordinates.
    func geometry(_ index: Int) -> (page: NSRect, visible: NSRect, scale: CGFloat)? {
        guard let view, let page = view.document?.page(at: index), let clip = view.documentView?.enclosingScrollView?.contentView
        else { return nil }
        return (view.convert(page.bounds(for: view.displayBox), from: page), view.convert(clip.bounds, from: clip), view.scaleFactor)
    }

    /// The page is all in view, centred, and fills the height or the width (less the gaps around it).
    func checkFitted(_ name: String, page index: Int) {
        guard let view, let g = geometry(index) else { check(name, false, "no view"); return }
        let gaps = view.pageBreakMargins
        let inside = g.page.minX >= g.visible.minX - 0.5 && g.page.maxX <= g.visible.maxX + 0.5
            && g.page.minY >= g.visible.minY - 0.5 && g.page.maxY <= g.visible.maxY + 0.5
        let centred = abs(g.page.midY - g.visible.midY) < 1 && abs(g.page.midX - g.visible.midX) < 1
        let fillsHeight = abs(g.page.height + (gaps.top + gaps.bottom) * g.scale - g.visible.height) < 1
        let fillsWidth = abs(g.page.width + (gaps.left + gaps.right) * g.scale - g.visible.width) < 1
        check(name, view.fitsPage && !view.autoScales && inside && centred && (fillsHeight || fillsWidth),
              "page \(g.page) in \(g.visible), scale \(g.scale), fits \(view.fitsPage)")
    }

    var menuState: NSControl.StateValue {
        let item = NSMenuItem(title: "", action: #selector(ReaderWindowController.fitPageInView(_:)), keyEquivalent: "")
        _ = reader?.validateMenuItem(item)
        return item.state
    }

    func run() async {
        await pause(900)
        guard let reader, let window = reader.window, reader.tabs.count == 4 else {
            print("ABORT  expected one window with 4 tabs"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0

        check("⌘0 by default", ShortcutStore.shared.shortcut(for: Commands.fitPage) == Shortcut("0", .command))
        check("in the View menu", ShortcutStore.shared.menuPath(for: Commands.fitPage) == "View ▸ Fit Page",
              ShortcutStore.shared.menuPath(for: Commands.fitPage) ?? "none")

        window.setContentSize(NSSize(width: 1000, height: 700))
        select("test-500")
        go(40)
        await pause()
        check("fit width to start with, unchecked", view?.autoScales == true && view?.fitsPage == false && menuState == .off)

        view?.fitPage()
        await pause()
        checkFitted("⌘0 fits the whole page in view", page: 40)
        check("menu item checked", menuState == .on)
        check("same page", view?.currentPage.flatMap { view?.document?.index(for: $0) } == 40)

        // Resizing the window fits the page again: shorter, then narrow and tall (width-limited).
        window.setContentSize(NSSize(width: 1100, height: 500))
        await pause()
        checkFitted("a shorter window: fitted again", page: 40)
        window.setContentSize(NSSize(width: 700, height: 900))
        await pause()
        checkFitted("a narrow window: fitted to the width", page: 40)
        window.setContentSize(NSSize(width: 1000, height: 700))
        await pause()

        // Hiding the sidebar makes the page area wider: still fitted.
        Preferences.tabsHidden = true
        await pause(400)
        checkFitted("hiding the sidebar: still fitted", page: 40)
        Preferences.tabsHidden = false
        await pause(400)

        // Scrolling keeps the mode; a later resize centres the page in the middle.
        go(44)
        await pause()
        check("scrolling keeps it on", view?.fitsPage == true)
        window.setContentSize(NSSize(width: 1000, height: 650))
        await pause()
        checkFitted("after scrolling, a resize fits the page in view", page: 44)

        // The tab is unloaded (3 loaded at most) and comes back fitted.
        let before = view
        check("the tab's position says fitted", tab?.position?.fitsPage == true)
        for title in ["a", "b", "c"] { select(title); await pause(150) }
        check("the tab was unloaded", reader.tabs.first { $0.title == "test-500" }?.pdfView == nil)
        select("test-500")
        await pause(400)
        check("a new page view", view != nil && view !== before)
        checkFitted("and the page is fitted again", page: 44)

        // Any other zoom ends it; a resize then leaves the zoom alone.
        view?.scaleFactor = 2
        await pause()
        check("another zoom ends it", view?.fitsPage == false && menuState == .off)
        window.setContentSize(NSSize(width: 900, height: 600))
        await pause()
        check("then a resize keeps that zoom", abs((view?.scaleFactor ?? 0) - 2) < 0.001, "\(view?.scaleFactor ?? 0)")
        check("its position no longer says fitted", tab?.position?.fitsPage == nil)
        view?.fitPage()
        await pause()
        checkFitted("⌘0 again", page: 44)
        view?.autoScales = true
        await pause()
        check("fit width ends it", view?.fitsPage == false)

        print("RESULT \(passes) passed, \(failures) failed, 0 skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = FitPageHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
