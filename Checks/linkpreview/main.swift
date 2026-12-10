import AppKit
import PDFKit
@testable import Lookup

// UI checks for link previews. Quiet: the pointer is simulated (`ReaderView.pointerLocation`, and mouseMoved called
// directly, as the peek check does), so the window needn't be key. With HARNESS_QUIET=0 it also clicks a real link
// while its preview shows.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class LinkPreviewHarness {
    var failures = 0, passes = 0, skips = 0
    var pointer = NSPoint(x: -100, y: -100)   // window coordinates

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var preview: LinkPreviewView? { view?.linkPreview }
    var shown: Bool { preview?.isShown == true }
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
    func setUpView() {
        view?.linkPreviewNeedsKeyWindow = false
        view?.pointerLocation = { [unowned self] in self.pointer }
    }

    /// Moves the (simulated) pointer to `point` on `page` (page space), as a mouse move would.
    func move(to point: NSPoint, on page: PDFPage) {
        guard let view, let window = view.window else { return }
        pointer = view.convert(view.convert(point, from: page), to: nil)
        let event = NSEvent.mouseEvent(with: .mouseMoved, location: pointer, modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        view.mouseMoved(with: event)
    }
    /// Moves the (simulated) pointer to `point` in window coordinates, as a mouse move would.
    func moveInWindow(to point: NSPoint) {
        guard let view, let window = view.window else { return }
        pointer = point
        view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 0, pressure: 0)!)
    }
    /// A trackpad scroll over the preview: `down` points further down the page.
    func scroll(down: Int32) {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -down, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return }
        preview?.scrollWheel(with: event)
    }
    /// A link's rect in window coordinates (y up).
    func windowRect(_ link: PDFAnnotation) -> NSRect {
        guard let view, let page = link.page else { return .zero }
        return view.convert(view.convert(link.bounds, from: page), to: nil)
    }
    var previewRect: NSRect { preview.map { $0.convert($0.bounds, to: nil) } ?? .zero }

    func pixels(_ image: CGImage?) -> Data? { image?.dataProvider?.data as Data? }

    func run() async {
        await pause(900)
        guard let reader, let window = reader.window, reader.tabs.count == 2 else {
            print("ABORT  expected one window with 2 tabs"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        window.setContentSize(NSSize(width: 1000, height: 800))
        select("test-500")
        await pause(200)
        guard let view, let document = view.document, let shown10 = document.page(at: 9),
              let target = document.page(at: 400), let other = document.page(at: 300) else {
            print("ABORT  no test-500"); failures += 1; return
        }
        setUpView()
        check("nothing made at launch (no cost until a link is hovered)", view.linkPreview == nil)

        // Links on page 10: to page 401 (a destination), to page 301 (a go-to action), a web link, and one near
        // the page's top (no room above).
        let toPage = PDFAnnotation(bounds: NSRect(x: 72, y: 300, width: 200, height: 20), forType: .link, withProperties: nil)
        toPage.destination = PDFDestination(page: target, at: NSPoint(x: 72, y: 740))
        let goTo = PDFAnnotation(bounds: NSRect(x: 72, y: 200, width: 200, height: 20), forType: .link, withProperties: nil)
        goTo.action = PDFActionGoTo(destination: PDFDestination(page: other, at: NSPoint(x: 72, y: 740)))
        let web = PDFAnnotation(bounds: NSRect(x: 350, y: 300, width: 150, height: 20), forType: .link, withProperties: nil)
        web.url = URL(string: "https://example.com")
        let urlAction = PDFAnnotation(bounds: NSRect(x: 350, y: 200, width: 150, height: 20), forType: .link, withProperties: nil)
        urlAction.action = PDFActionURL(url: URL(string: "https://arxiv.org/abs/2301.01234")!)
        let longWeb = PDFAnnotation(bounds: NSRect(x: 350, y: 400, width: 150, height: 20), forType: .link, withProperties: nil)
        longWeb.url = URL(string: "https://example.com/" + String(repeating: "a-very-long-path/", count: 30) + "end")
        let high = PDFAnnotation(bounds: NSRect(x: 72, y: 770, width: 200, height: 16), forType: .link, withProperties: nil)
        high.destination = PDFDestination(page: target, at: NSPoint(x: 72, y: 740))
        [toPage, goTo, web, urlAction, longWeb, high].forEach(shown10.addAnnotation)
        let onLink = NSPoint(x: 150, y: 310), plainText = NSPoint(x: 150, y: 255)   // between two links, below the panel
        func show() { view.go(to: PDFDestination(page: shown10, at: NSPoint(x: 0, y: 792))) }
        show()
        await pause(300)

        // Resting on a link.
        move(to: onLink, on: shown10)
        await pause(200)
        check("not before the pointer has rested a moment", !shown)
        await pause(400)
        check("then the preview shows", shown && preview?.image != nil)
        let linkRect = windowRect(toPage), frame = previewRect
        check("above the link", frame.minY >= linkRect.maxY + LinkPreviewLook.gap - 0.5, "preview \(frame), link \(linkRect)")
        check("inside the page view", preview.map { view.bounds.contains($0.frame) } == true, "\(String(describing: preview?.frame))")
        check("at most 600 × 240", frame.width <= 600 && frame.height <= 240, "\(frame.size)")
        check("on top of PDFKit's views and the page box", view.subviews.last === preview)
        let scale = window.backingScaleFactor
        if let image = preview?.image {
            let content = frame.insetBy(dx: LinkPreviewLook.inset, dy: LinkPreviewLook.inset).size
            check("a sharp image (screen pixels)", abs(CGFloat(image.width) - content.width * scale) <= 2
                  && abs(CGFloat(image.height) - content.height * scale) <= 2, "\(image.width)×\(image.height) for \(content) @\(scale)x")
            // It starts at the target: page 401, 10pt above and 12pt left of (72, 740). Drawn again from there, it
            // matches; drawn from page 400, it doesn't.
            let shownContent = preview?.content
            let box = target.bounds(for: view.displayBox)
            check("it starts at the link's target (page 401)", shownContent?.position == LinkPreviewPosition(
                page: 400, down: box.maxY - 740 - LinkPreviewLook.contextAbove, left: 72 - LinkPreviewLook.contextLeft - box.minX),
                  "\(String(describing: shownContent?.position))")
            if let shownContent {
                let expected = LinkPreview.image(of: document, at: shownContent.position, size: shownContent.size, zoom: shownContent.zoom,
                                                 scale: scale, box: shownContent.box)
                var earlier = shownContent.position
                earlier.page = 399
                let wrong = LinkPreview.image(of: document, at: earlier, size: shownContent.size, zoom: shownContent.zoom, scale: scale,
                                              box: shownContent.box)
                check("it shows that spot", pixels(image) == pixels(expected) && pixels(image) != pixels(wrong))
            }
        }
        check("the page didn't move", page == 9, "page \(page + 1)")

        // Into the preview: it stays, takes scrolls (the page stays put) and clicks.
        let middle = NSPoint(x: frame.midX, y: frame.midY)
        moveInWindow(to: NSPoint(x: linkRect.midX, y: linkRect.maxY + 3))   // the gap between link and panel
        moveInWindow(to: middle)
        await pause(400)
        check("moving the pointer into the preview keeps it", shown)
        check("…and it takes scrolls and clicks there", window.contentView.map {
            $0.hitTest($0.superview?.convert(middle, from: nil) ?? middle) } == preview)
        let start = preview?.content?.position, before = pixels(preview?.image)
        let clipBefore = view.documentView?.enclosingScrollView?.contentView.bounds.origin
        scroll(down: 120)
        let zoom = preview?.content?.zoom ?? 1
        check("scrolling in it moves what it shows", preview?.content.map { abs($0.position.down - (start?.down ?? 0) - 120 / zoom) < 0.01 } == true
              && pixels(preview?.image) != before, "\(String(describing: preview?.content?.position))")
        check("…not the page", page == 9 && view.documentView?.enclosingScrollView?.contentView.bounds.origin == clipBefore)
        for _ in 0..<12 { scroll(down: 100) }
        check("scrolling on past the page's end: the next page", preview?.content?.position.page == 401,
              "\(String(describing: preview?.content?.position))")
        let onNext = preview?.content?.position.down ?? 0   // how far into page 402
        scroll(down: -Int32(((onNext + LinkPreviewLook.pageGap + 50) * zoom).rounded()))
        check("scrolling back up past its top: the page before", preview?.content?.position.page == 400,
              "\(String(describing: preview?.content?.position))")
        for _ in 0..<12 { scroll(down: 100) }
        let there = preview?.content?.position
        let backBefore = tab?.history.back.count ?? 0
        if let preview, let event = NSEvent.mouseEvent(with: .leftMouseDown, location: middle, modifierFlags: [], timestamp: 0,
                                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                       clickCount: 1, pressure: 1) {
            preview.mouseDown(with: event)
        }
        await pause(150)
        let at = view.currentDestination
        check("clicking it goes there", !shown && there.map { $0.page == page } == true
              && at.map { abs(($0.page?.bounds(for: view.displayBox).maxY ?? 0) - (there?.down ?? 0) - $0.point.y) < 2 } == true,
              "page \(page + 1), at \(String(describing: at?.point)), preview was at \(String(describing: there))")
        check("…as a jump ⌘[ can undo", (tab?.history.back.count ?? 0) == backBefore + 1 && tab?.history.back.last?.page == 9)
        show()
        await pause(200)

        // Leaving.
        move(to: onLink, on: shown10)
        await pause(600)
        move(to: plainText, on: shown10)
        check("moving off the link: it stays a moment (on the way to the panel)", shown)
        await pause(250)
        check("then it hides", !shown)
        check("and lets the image go", preview?.image == nil)
        move(to: onLink, on: shown10)
        await pause(600)
        moveInWindow(to: middle)
        await pause(100)
        moveInWindow(to: NSPoint(x: middle.x, y: middle.y + 400))   // out the top of the panel
        await pause(250)
        check("leaving the panel hides it", !shown)
        move(to: onLink, on: shown10)
        await pause(600)
        pointer = NSPoint(x: -50, y: -50)   // out of the window, with no mouse move to say so
        await pause(600)   // noticed at the next resting check (0.25 s), then the leave grace (0.15 s)
        check("the pointer leaving the window hides it", !shown)

        // Other kinds of links.
        move(to: NSPoint(x: 150, y: 210), on: shown10)
        await pause(600)
        check("a go-to action link: preview", shown)
        moveInWindow(to: NSPoint(x: -50, y: -50))   // away, so the preview goes (the web link is under where it was)
        await pause(300)
        move(to: NSPoint(x: 420, y: 310), on: shown10)
        await pause(200)
        check("a web link: nothing before the wait", view.linkAddress?.isShown != true)
        await pause(400)
        let address = view.linkAddress, webRect = windowRect(web)
        let addressRect = address.map { $0.convert($0.bounds, to: nil) } ?? .zero
        check("a web link: its address, without https://", address?.isShown == true && address?.text == "example.com" && !shown,
              "\(String(describing: address?.text))")
        check("…in a box above the link", addressRect.minY >= webRect.maxY + LinkPreviewLook.gap - 0.5
              && addressRect.height == LinkPreviewLook.addressHeight && addressRect.width < 200, "\(addressRect), link \(webRect)")
        check("…that never takes clicks", address.map { $0.hitTest(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) == nil } == true)
        move(to: plainText, on: shown10)
        check("moving off a web link hides it at once", view.linkAddress?.isShown != true)
        move(to: NSPoint(x: 420, y: 210), on: shown10)
        await pause(600)
        check("a link with a web address action: its address", view.linkAddress?.isShown == true
              && view.linkAddress?.text == "arxiv.org/abs/2301.01234", "\(String(describing: view.linkAddress?.text))")
        move(to: plainText, on: shown10)
        move(to: NSPoint(x: 420, y: 410), on: shown10)
        await pause(600)
        let longFrame = view.linkAddress?.frame ?? .zero
        check("a long address: as wide as the preview may be, cut short in the middle", view.linkAddress?.isShown == true
              && longFrame.width == CGFloat(Preferences.linkPreviewWidth) && view.linkAddress?.isCutInMiddle == true,
              "\(longFrame)")
        move(to: plainText, on: shown10)
        move(to: onLink, on: shown10)
        await pause(600)
        check("an address box and a preview never show together", shown && view.linkAddress?.isShown != true)
        moveInWindow(to: NSPoint(x: -50, y: -50))
        await pause(300)

        // No room above: below.
        view.go(to: PDFDestination(page: shown10, at: NSPoint(x: 0, y: 792)))
        await pause(200)
        move(to: NSPoint(x: 150, y: 778), on: shown10)
        await pause(600)
        let highRect = windowRect(high), lowFrame = previewRect
        check("a link at the top of the view: preview below it", shown && lowFrame.maxY <= highRect.minY - LinkPreviewLook.gap + 0.5,
              "preview \(lowFrame), link \(highRect)")

        // Things that end it.
        move(to: onLink, on: shown10)
        await pause(600)
        check("(shown again)", shown)
        view.go(to: document.page(at: 30)!)
        await pause(100)
        check("scrolling hides it", !shown)
        show(); await pause(200)
        move(to: onLink, on: shown10)
        await pause(600)
        check("(shown before zooming)", shown)
        view.scaleFactor *= 1.2
        await pause(100)
        check("zooming hides it", !shown)
        view.autoScales = true
        show(); await pause(300)
        move(to: onLink, on: shown10)
        await pause(600)
        let viewBefore = view
        check("(shown before switching tabs)", shown)
        select("a")
        await pause(200)
        check("switching tabs hides it", viewBefore.linkPreview?.isShown != true && viewBefore.linkPreview?.image == nil)
        select("test-500")
        await pause(300)
        setUpView()
        show(); await pause(200)
        Preferences.showsLinkPreviews = false
        move(to: onLink, on: shown10)
        await pause(600)
        check("turned off in Settings: none", !shown)
        move(to: NSPoint(x: 420, y: 310), on: shown10)
        await pause(600)
        check("…and no web address either", view.linkAddress?.isShown != true)
        Preferences.showsLinkPreviews = true

        // Settings ▸ General: the largest size and the wait.
        Preferences.linkPreviewWidth = 400
        Preferences.linkPreviewHeight = 160
        move(to: plainText, on: shown10)
        move(to: onLink, on: shown10)
        await pause(600)
        check("a smaller size in Settings: a smaller panel", shown && previewRect.width == 400 && previewRect.height == 160,
              "\(previewRect.size)")
        Preferences.linkPreviewWidth = 600
        Preferences.linkPreviewHeight = 240
        Preferences.linkPreviewDelay = 1000
        move(to: plainText, on: shown10)
        await pause(250)
        move(to: onLink, on: shown10)
        await pause(700)
        check("a longer wait in Settings: not yet after 0.7 s", !shown)
        await pause(500)
        check("…shown after 1 s", shown)
        Preferences.linkPreviewDelay = 400
        move(to: plainText, on: shown10)
        Preferences.linkPreviewDelay = 10
        Preferences.linkPreviewWidth = 5000
        Preferences.linkPreviewHeight = 20
        check("kept within 100…2000 ms, 200…1200 and 100…800 pt", Preferences.linkPreviewDelay == 100
              && Preferences.linkPreviewWidth == 1200 && Preferences.linkPreviewHeight == 100)
        for key in ["linkPreviewDelay", "linkPreviewWidth", "linkPreviewHeight"] { UserDefaults.standard.removeObject(forKey: key) }
        check("defaults: 400 ms, 600 × 240 pt", Preferences.linkPreviewDelay == 400 && Preferences.linkPreviewWidth == 600
              && Preferences.linkPreviewHeight == 240)
        if let settings = SettingsWindowController.shared.window?.contentViewController?.view {
            func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
                (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { all(type, in: $0) }
            }
            func field(_ label: String) -> NSTextField? {
                all(NSTextField.self, in: settings).first { $0.accessibilityLabel() == label }
            }
            let fields = ["Link preview delay in milliseconds", "Link preview width in points", "Link preview height in points"].map(field)
            check("Settings ▸ General shows the wait and the size", fields.map { $0?.integerValue } == [400, 600, 240],
                  "\(fields.map { $0?.integerValue })")
            Preferences.showsLinkPreviews = false
            check("…greyed out while previews are off", fields.allSatisfy { $0?.isEnabled == false })
            Preferences.showsLinkPreviews = true
            check("…and back on", fields.allSatisfy { $0?.isEnabled == true })
        } else {
            check("Settings window builds", false)
        }

        await splitChecks()

        if !QuietMode.isOn { await clickChecks(onLink, on: shown10) } else {
            skips += 1; print("SKIP  clicking a link while its preview shows: needs focus")
        }
        shown10.annotations.forEach(shown10.removeAnnotation)
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    /// In a split, clicking a preview in the other half makes that half current, so ⌘[ undoes the jump there.
    func splitChecks() async {
        guard let reader else { return }
        select("a")
        await pause(150)
        select("test-500")
        await pause(150)
        reader.toggleSplit()   // test-500 here, "a" in the other half
        await pause(400)
        guard let partner = reader.splitPartner, partner.title == "a", let other = partner.pdfView, let otherDoc = other.document,
              let first = otherDoc.page(at: 0), let third = otherDoc.page(at: 2) else {
            check("split with a.pdf", false, "partner \(reader.splitPartner?.title ?? "none")"); return
        }
        other.linkPreviewNeedsKeyWindow = false
        other.pointerLocation = { [unowned self] in self.pointer }
        let link = PDFAnnotation(bounds: NSRect(x: 72, y: 300, width: 200, height: 20), forType: .link, withProperties: nil)
        link.destination = PDFDestination(page: third, at: NSPoint(x: 72, y: 700))
        first.addAnnotation(link)
        defer { first.removeAnnotation(link) }
        other.go(to: PDFDestination(page: first, at: NSPoint(x: 0, y: 792)))
        await pause(300)
        let onIt = other.convert(other.convert(NSPoint(x: 150, y: 310), from: first), to: nil)
        pointer = onIt
        other.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: onIt, modifierFlags: [], timestamp: 0,
                                                  windowNumber: reader.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                                  clickCount: 0, pressure: 0)!)
        await pause(600)
        check("split: a preview in the other half", other.linkPreview?.isShown == true && reader.selectedTab?.title == "test-500")
        if let preview = other.linkPreview, let event = NSEvent.mouseEvent(with: .leftMouseDown, location: onIt, modifierFlags: [],
                                                                           timestamp: 0, windowNumber: reader.window?.windowNumber ?? 0,
                                                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            preview.mouseDown(with: event)
        }
        await pause(300)
        let otherPage = other.currentPage.flatMap { otherDoc.index(for: $0) } ?? -1
        check("split: clicking it jumps that half and makes it the current one", otherPage == 2 && reader.selectedTab === partner,
              "page \(otherPage + 1), current \(reader.selectedTab?.title ?? "-")")
        reader.navigate(back: true)
        let backPage = other.currentPage.flatMap { otherDoc.index(for: $0) } ?? -1
        check("split: ⌘[ then goes back in that half", backPage == 0, "page \(backPage + 1)")
        reader.toggleSplit()
        await pause(300)
        select("test-500")
        await pause(200)
        setUpView()
    }

    /// Focus runs: a real click on the link while its preview shows hides it and still follows the link (and ⌘[ can
    /// go back).
    func clickChecks(_ point: NSPoint, on page: PDFPage) async {
        guard let reader, let view, let window = view.window else { return }
        for _ in 0..<20 where !(NSApp.isActive && window.isKeyWindow) {
            NSApp.activate(); window.makeKeyAndOrderFront(nil); await pause(100)
        }
        guard NSApp.isActive, window.isKeyWindow else { skips += 1; print("SKIP  click checks: couldn't get focus"); return }
        view.linkPreviewNeedsKeyWindow = true
        view.go(to: PDFDestination(page: page, at: NSPoint(x: 0, y: 792)))
        await pause(200)
        move(to: point, on: page)
        await pause(600)
        check("focus: preview in the key window", shown)
        // A fresh history: Back keeps one entry per spot, and earlier checks already left one from this spot.
        reader.selectedTab?.history = NavigationHistory()
        let before = reader.selectedTab?.history.back.count ?? 0
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: pointer, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                               clickCount: 1, pressure: 1)!, atStart: false)
            if type == .leftMouseDown { await pause(100) }
        }
        await pause(400)
        let backCount = reader.selectedTab?.history.back.count ?? 0
        check("focus: clicking hides the preview and follows the link (Back remembers page 10)", !shown && self.page == 400
              && backCount == before + 1 && reader.selectedTab?.history.back.last?.page == 9,
              "page \(self.page + 1), preview shown \(shown), back list \(before) → \(backCount)")
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = LinkPreviewHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
