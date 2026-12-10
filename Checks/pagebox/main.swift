import AppKit
import PDFKit
@testable import Lookup

// UI checks for the page box ("10 / 120" at the bottom right). The quiet part drives the page view directly;
// with HARNESS_QUIET=0 it also presses ⌥⌘G, types a page, Return / Esc and ⌘[.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class PageBoxHarness {
    var failures = 0, passes = 0, skips = 0
    var focusLost = false

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var box: PageBoxView? { view?.pageBox }
    var shown: Bool { box?.isShown == true }
    var number: String { box?.field.stringValue ?? "-" }
    var detail: String { box?.detail.stringValue ?? "-" }
    var page: Int { view?.currentPage.flatMap { view?.document?.index(for: $0) } ?? -1 }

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
    func go(_ index: Int) {
        guard let view, let target = view.document?.page(at: index) else { return }
        view.go(to: target)
    }
    func scrollEvent(_ dy: Int32) -> NSEvent? {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:))
    }
    var scrollY: CGFloat { view?.documentView?.enclosingScrollView?.contentView.bounds.origin.y ?? -1 }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 2 else {
            print("ABORT  expected one window with 2 tabs"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        select("test-500")
        await pause(300)
        check("no box until the page moves", !shown && (box?.alphaValue ?? 1) == 0)

        // Scrolling shows it, with the page on screen; it fades a moment after.
        go(41)
        await pause(200)
        check("moving the page shows the box", shown && (box?.alphaValue ?? 0) > 0.9)
        check("with the page: 42 / 500", number == "42" && detail == "/ 500", "\(number) \(detail)")
        if let view, let box {
            let frame = box.frame, bounds = view.bounds
            let bottom = view.isFlipped ? bounds.maxY - frame.maxY : frame.minY
            check("bottom right of the page", abs(bottom - FindLook.margin) <= 1 && frame.maxX <= bounds.maxX - FindLook.margin + 0.5
                  && frame.maxX >= bounds.maxX - 40 && frame.height == FindLook.height, "\(frame) in \(bounds)")
            check("same look as the find bar", box.layer?.backgroundColor == Theme.searchPanel.cgColor
                  && box.layer?.cornerRadius == FindLook.cornerRadius && box.shadow?.shadowBlurRadius == 8)
            check("on top of PDFKit's views", view.subviews.last === box)
        }
        go(43)
        await pause(100)
        check("it follows the page", number == "44", number)
        await pause(1600)
        check("it fades once the page stops", !shown)

        // Hovering where it sits brings it back, and it stays while the pointer is there.
        if let box, let window = reader.window {
            let point = box.convert(NSPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil)
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.enterExitEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            }
            box.mouseEntered(with: mouse(.mouseEntered))
            await pause(1600)
            check("hovering its spot shows it and keeps it", shown && number == "44")
            box.mouseExited(with: mouse(.mouseExited))
            await pause(1000)
            check("leaving lets it fade", !shown)
        }

        // Typing a page (⌥⌘G runs beginPageEntry; Return runs goToTypedPage).
        guard let view else { return }
        view.beginPageEntry()
        await pause()
        check("⌥⌘G: the box shows, ready to type", shown && box?.isEditing == true
              && (reader.window?.firstResponder as? NSTextView)?.delegate === box?.field)
        await pause(1600)
        check("it stays while typing", shown)
        view.goToTypedPage("9999")
        check("a page that doesn't exist leaves it open to fix", box?.isEditing == true && page == 43)
        let before = page
        view.goToTypedPage("120")
        await pause()
        check("Return goes to the page typed", page == 119 && number == "120", "page \(page + 1)")
        check("and keys go back to the page", box?.isEditing == false && reader.window?.firstResponder === view)
        check("the jump can be undone", tab?.history.back.last?.page == before)
        reader.navigate(back: true)
        check("⌘[ returns to where you were", page == before, "page \(page + 1)")
        reader.navigate(back: false)
        check("⌘] goes to the typed page again", page == 119)
        view.beginPageEntry()
        view.finishPageEntry()   // Esc
        check("Esc: nothing happens, keys back to the page", page == 119 && box?.isEditing == false
              && reader.window?.firstResponder === view && number == "120")
        // A click into the number (it takes the keys) starts typing there and then, not at the first key.
        if let box, let window = reader.window {
            window.makeFirstResponder(box.field)
            check("a click into the number starts typing at once", box.isEditing)
            view.finishPageEntry()   // Esc
            check("…so Esc works before any key: keys back to the page", !box.isEditing && window.firstResponder === view)
            // The view leaving its window while a page is typed (a tab switch): typing ends with it.
            view.beginPageEntry()
            view.viewWillMove(toWindow: nil)
            check("a page view leaving its window ends the typing", !box.isEditing)
            window.makeFirstResponder(view)
        }

        // ⌘K (⌘;, ⌘L, ⇧⌘\ alike) while typing a page: the search field gets the keys, and the page box, ending, doesn't
        // pull them back.
        view.beginPageEntry()
        await pause()
        reader.openSearch(forSplit: false)
        await pause(200)
        let overlay = (reader.window?.contentView as? ReaderContentView)?.overlay
        check("⌘K while typing a page: typing ends and the search field has the keys", overlay != nil && box?.isEditing == false
              && (reader.window?.firstResponder as? NSTextView)?.delegate === overlay?.field,
              "\(String(describing: reader.window?.firstResponder))")
        overlay?.onDismiss?()
        await pause()
        check("…and closing the bar gives the page the keys", reader.window?.firstResponder === view)

        // Scrolling over the box (and over the find bar) still scrolls the page.
        view.beginPageEntry(); view.finishPageEntry()
        if let box, let event = scrollEvent(-60) {
            let y = scrollY
            box.scrollWheel(with: event)
            check("scrolling over the box scrolls the page", scrollY != y, "\(y) → \(scrollY)")
            reader.openFind(focus: false)
            let y2 = scrollY
            if let event2 = scrollEvent(-60) { reader.find?.bar.scrollWheel(with: event2) }
            check("scrolling over the find bar scrolls the page", scrollY != y2, "\(y2) → \(scrollY)")
            reader.find?.close(restoreFocus: false)
        }

        // A book's printed page numbers (i–iv, then 1, 2, 3…).
        select("labels")
        await pause(200)
        go(8)
        await pause(100)
        check("printed number first, then the file's page", number == "5" && detail == "· 9 / 60", "\(number) \(detail)")
        go(2)
        await pause(100)
        check("front matter in roman numerals", number == "iii" && detail == "· 3 / 60", "\(number) \(detail)")
        if let labelsView = self.view {
            labelsView.beginPageEntry()
            labelsView.goToTypedPage("10")
            check("typing 10 goes to the page printed 10 (the file's 14th)", page == 13 && number == "10", "page \(page + 1)")
            labelsView.beginPageEntry()
            labelsView.goToTypedPage("ii")
            check("typing ii goes to the front matter", page == 1, "page \(page + 1)")
            labelsView.beginPageEntry()
            labelsView.goToTypedPage("58")
            check("a number past the printed ones is the file's page", page == 57, "page \(page + 1)")
        }

        // Switching tabs doesn't pop the box up; each half of a split has its own.
        await pause(1600)   // let every box fade first
        select("test-500")
        await pause(300)
        check("switching tabs doesn't show the box", !shown)
        reader.toggleSplit()
        await pause(200)
        check("splitting (both pages re-fit) doesn't show the boxes", !shown && reader.splitPartner?.pdfView?.pageBox.isShown == false)
        if let other = reader.splitPartner?.pdfView, let mine = self.view {
            check("each half has its own box", other.pageBox !== mine.pageBox && other.subviews.last === other.pageBox)
            check("in its half's bottom right", other.pageBox.frame.maxX <= other.bounds.maxX && other.pageBox.frame.minX > other.bounds.midX)
            await pause(300)   // past the split's re-fit
            if let target = other.document?.page(at: 5) { other.go(to: target) }
            await pause(150)
            check("scrolling one half shows only its box", other.pageBox.isShown && !mine.pageBox.isShown)
        }
        reader.toggleSplit()

        if !QuietMode.isOn { await keyboardChecks() } else {
            skips += 1; print("SKIP  keyboard checks (⌥⌘G, typing a page, Return, Esc, ⌘[): need focus")
        }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    // MARK: Keyboard (focus runs only)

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
        guard isKey, let reader else { skips += 1; print("SKIP  keyboard checks: couldn't get focus"); return }
        focusLost = false
        select("test-500")
        go(9)
        await pause(200)
        await press(5, [.maskCommand, .maskAlternate])   // ⌥⌘G
        check("⌥⌘G opens the box for typing", box?.isEditing == true && shown)
        await press(21); await press(19)                  // 4 2
        check("typing replaces the number", box?.field.stringValue == "42", box?.field.stringValue ?? "-")
        await press(36)                                   // Return
        check("Return goes to page 42", page == 41 && box?.isEditing == false && reader.window?.firstResponder === view, "page \(page + 1)")
        await press(33, .maskCommand)                     // ⌘[
        check("⌘[ goes back to page 10", page == 9, "page \(page + 1)")
        await press(5, [.maskCommand, .maskAlternate])
        await press(25)                                   // 9
        await press(53)                                   // Esc
        check("Esc cancels", page == 9 && box?.isEditing == false)
        await press(5, .maskCommand)                      // ⌘G with no find: Find Next opens the find bar, not the box
        check("⌘G is still Find Next", reader.find?.isOpen == true && box?.isEditing == false)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = PageBoxHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
