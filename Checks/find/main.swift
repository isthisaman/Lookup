import AppKit
import PDFKit
@testable import Lookup

// UI checks for find in the PDF (⌘F). The quiet part drives the find controller directly (a quiet window
// can't be key, so the ⌘F menu action itself is skipped); with HARNESS_QUIET=0 it also types into the bar.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class FindHarness {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0, passes = 0, skips = 0
    var focusLost = false

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var find: FindController? { reader?.find }
    var bar: FindBarView? { find?.bar }
    var barShown: Bool { bar?.superview != nil && bar?.superview === root }
    var tab: ReaderTab? { reader?.selectedTab }
    var pdfView: PDFView? { tab?.pdfView }
    var count: String { bar?.countLabel.stringValue ?? "-" }
    var highlights: [PDFSelection] { pdfView?.highlightedSelections ?? [] }
    var isKey: Bool { NSApp.isActive && reader?.window?.isKeyWindow == true }
    var fieldHasFocus: Bool {
        guard let editor = reader?.window?.firstResponder as? NSTextView else { return false }
        return (editor.delegate as? NSTextField) === bar?.field
    }
    var pageHasFocus: Bool { reader?.window?.firstResponder === pdfView }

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

    func footprint(_ n: Int) async -> Double? {
        try? "\(getpid())".write(toFile: "\(outDir)/mem-ready-\(n)", atomically: true, encoding: .utf8)
        for _ in 0..<100 {
            if let text = try? String(contentsOfFile: "\(outDir)/mem-result-\(n)", encoding: .utf8), !text.isEmpty {
                let parts = text.split(separator: " ")   // "Footprint: 123 MB"
                guard parts.count >= 3, let value = Double(parts[1]) else { return nil }
                return parts[2] == "KB" ? value / 1024 : value
            }
            await pause(100)
        }
        return nil
    }

    /// Waits until the selected tab's page text is all read; returns the time it took and the longest
    /// stall of the main thread meanwhile (ms).
    func waitForText(_ seconds: Double = 15) async -> (ms: Double, stall: Double) {
        let start = CACurrentMediaTime()
        var last = start, worst = 0.0
        while tab?.pageText.isComplete != true, CACurrentMediaTime() - start < seconds {
            await pause(4)
            let now = CACurrentMediaTime()
            worst = max(worst, now - last)
            last = now
        }
        return ((CACurrentMediaTime() - start) * 1000, worst * 1000)
    }

    /// Occurrences of `query` in every page's text with whitespace runs collapsed: an independent count.
    func expectedCount(_ query: String, in url: URL) -> Int {
        guard let document = PDFDocument(url: url) else { return -1 }
        let needle = query.lowercased()
        var total = 0
        for index in 0..<document.pageCount {
            let text = (document.page(at: index)?.string ?? "").lowercased()
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            var rest = Substring(text)
            while let range = rest.range(of: needle) { total += 1; rest = rest[range.upperBound...] }
        }
        return total
    }

    func pageIndex(of match: FindMatch?) -> Int { match?.page ?? -1 }
    var currentMatch: FindMatch? { find.flatMap { f in f.current.map { f.matches[$0] } } }
    var currentVisible: Bool {
        guard let view = pdfView, let document = view.document, let match = currentMatch else { return false }
        return view.visiblePages.contains { document.index(for: $0) == match.page }
    }
    /// Highlights are on the pages in view (or the one next to an edge), and every page in view has its own.
    var highlightsOnVisiblePages: Bool {
        guard let view = pdfView, let document = view.document else { return false }
        let visible = view.visiblePages.map { document.index(for: $0) }
        guard let first = visible.min(), let last = visible.max() else { return false }
        let pages = highlights.compactMap { $0.pages.first.map { document.index(for: $0) } }
        return pages.allSatisfy { (first - 1)...(last + 1) ~= $0 }
            && visible.allSatisfy { page in find?.matches.contains { $0.page == page } != true || pages.contains(page) }
    }
    var currentHighlights: Int { highlights.filter { $0.color == FindLook.currentColor }.count }

    func run() async {
        await pause(900)
        guard let reader, let root, reader.tabs.count == 2, let tab = reader.selectedTab else {
            print("ABORT  expected a window with 2 tabs"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        print("tabs: \(reader.tabs.map(\.title)), selected \(tab.title)")
        await pause(300)
        let before = await footprint(1)

        // Opening.
        reader.openFind(focus: false)
        check("find bar opens over the page", barShown)
        let page = pdfView?.frame ?? .zero, frame = bar?.frame ?? .zero
        check("bar in the page's top-right corner", abs(frame.minY - (page.minY + FindLook.margin)) < 0.5
              && frame.maxX <= root.bounds.width - FindLook.margin + 0.5 && frame.maxX >= root.bounds.width - 40
              && frame.minX >= page.minX, "bar \(frame), page \(page)")
        check("bar is above the page", (root.subviews.firstIndex { $0 === bar } ?? -1) > (root.subviews.firstIndex { $0 === pdfView } ?? 99))
        check("empty query: no count, no highlights", count == "" && highlights.isEmpty, "'\(count)'")
        check("page text isn't read before there's something to find", tab.pageText.pages.isEmpty)

        // A word all through the book.
        find?.setQuery("fox")
        let (readMs, stall) = await waitForText()
        print(String(format: "NOTE  read 500 pages of text in %.0f ms, longest main-thread stall %.1f ms", readMs, stall))
        check("all page text read in the background", tab.pageText.isComplete && readMs < 10_000, String(format: "%.0f ms", readMs))
        check("reading never stalls the window", stall < 100, String(format: "%.1f ms", stall))
        let total = find?.matches.count ?? 0
        check("first match current, counted", find?.current == 0 && count == "1 of \(total)" && total > 1000, "'\(count)'")
        check("matches highlighted on the pages in view only", !highlights.isEmpty && highlightsOnVisiblePages,
              "\(highlights.count) highlights")
        check("exactly one current highlight", currentHighlights == 1, "\(currentHighlights)")
        check("highlights are the matched word", highlights.allSatisfy { $0.string?.lowercased() == "fox" })
        await pause(500)
        let after = await footprint(2)
        if let before, let after {
            print(String(format: "NOTE  footprint %.1f MB before find, %.1f MB after searching every page", before, after))
            check("searching a 500-page book costs little memory", after - before < 40, String(format: "+%.1f MB", after - before))
        } else { skips += 1; print("SKIP  memory: footprint unavailable") }

        // Walking through the matches.
        find?.step(by: 1)
        check("next match", find?.current == 1 && count == "2 of \(total)", "'\(count)'")
        find?.step(by: -1); find?.step(by: -1)
        check("previous wraps to the last match", find?.current == total - 1 && count == "\(total) of \(total)", "'\(count)'")
        await pause(200)
        check("the last match is scrolled into view", currentVisible && pageIndex(of: currentMatch) == 499,
              "page \(pageIndex(of: currentMatch))")
        check("and highlighted as current", currentHighlights == 1 && highlightsOnVisiblePages,
              "\(currentHighlights) current, highlights on \(Set(highlights.compactMap { $0.pages.first.flatMap { pdfView?.document?.index(for: $0) } }).sorted()), visible \(pdfView?.visiblePages.compactMap { pdfView?.document?.index(for: $0) } ?? [])")
        find?.step(by: 1)
        await pause(200)
        check("next wraps to the first", find?.current == 0 && currentVisible)

        // The search starts from the reading position.
        if let view = pdfView, let target = view.document?.page(at: 99) { view.go(to: target) }
        await pause(200)
        find?.setQuery("Page 250")
        await pause(200)
        check("a rare phrase is found once", find?.matches.count == 1 && count == "1 of 1", "'\(count)'")
        check("it's shown", pageIndex(of: currentMatch) == 249 && currentVisible, "page \(pageIndex(of: currentMatch))")
        if let view = pdfView, let target = view.document?.page(at: 299) { view.go(to: target) }
        await pause(200)
        find?.setQuery("fox")
        await pause(100)
        check("a new search starts on the page being read", pageIndex(of: currentMatch) == 299 && currentVisible,
              "page \(pageIndex(of: currentMatch))")

        // A phrase that PDFKit's own find misses where a line breaks inside it.
        find?.setQuery("dog. Pack")
        let phrase = find?.matches.count ?? 0
        let pdfKit = tab.document.findString("dog. Pack", withOptions: .caseInsensitive).count
        let expected = expectedCount("dog. Pack", in: tab.url)
        check("phrases broken across lines are found", phrase == expected && phrase > pdfKit,
              "\(phrase) found, \(expected) expected, PDFKit finds \(pdfKit)")
        check("\"fox\" count matches an independent count", total == expectedCount("fox", in: tab.url), "\(total)")

        find?.setQuery("zzqx")
        check("no matches", find?.matches.isEmpty == true && count == "No matches" && highlights.isEmpty, "'\(count)'")
        find?.setQuery("")
        check("clearing the field clears count and highlights", count == "" && highlights.isEmpty)

        // Closing, per-tab memory.
        find?.setQuery("lazy")
        check("highlights before closing", !highlights.isEmpty)
        find?.close(restoreFocus: false)
        check("closing removes the bar and the highlights", !barShown && highlights.isEmpty && find?.isOpen == false)
        check("the tab remembers its query", tab.findQuery == "lazy", tab.findQuery)
        reader.openFind(focus: false)
        check("reopening brings the query back and searches it", bar?.field.stringValue == "lazy"
              && (find?.matches.count ?? 0) > 0 && !highlights.isEmpty, "'\(bar?.field.stringValue ?? "")'")

        let other = reader.tabs.firstIndex { $0 !== tab } ?? 0
        reader.selectTab(at: other)
        check("switching tabs closes the bar", !barShown && find?.isOpen == false)
        check("and clears the old page's highlights", tab.pdfView?.highlightedSelections?.isEmpty ?? true)
        reader.openFind(focus: false)
        check("the other tab starts with an empty query", bar?.field.stringValue == "" && count == "")
        find?.setQuery("section heading")
        await waitForText()
        check("the other tab searches its own text", (find?.matches.count ?? 0) > 0, "'\(count)'")
        reader.selectTab(at: reader.tabs.firstIndex { $0 === tab } ?? 0)
        reader.openFind(focus: false)
        check("back on the first tab, its own query", bar?.field.stringValue == "lazy")

        // ⌘G with a query remembered, or ⌘E, while the ⌘K bar is open: the find bar doesn't take the keys, so the page
        // does (they were in the search field, which goes).
        find?.close(restoreFocus: false)
        reader.openSearch(forSplit: false)
        await pause(100)
        let searchWasOpen = root.overlay != nil
        reader.openFind(focus: false)
        await pause(100)
        check("find opened over the ⌘K bar: the bar closes and the page has the keys", searchWasOpen && root.overlay == nil
              && barShown && pageHasFocus, "\(String(describing: reader.window?.firstResponder))")

        // Moving the sidebar keeps the bar in the corner.
        Preferences.tabPosition = .top
        await pause(150)
        let topPage = pdfView?.frame ?? .zero
        check("tabs on top: bar below the tab bar", abs((bar?.frame.minY ?? 0) - (topPage.minY + FindLook.margin)) < 0.5,
              "bar \(bar?.frame ?? .zero), page \(topPage)")
        Preferences.tabPosition = .side

        // Closing a tab while its text is being read.
        weak var weakText: PageText?
        do {
            reader.selectTab(at: other)
            let closing = reader.selectedTab
            reader.openFind(focus: false)
            find?.setQuery("x")
            weakText = closing?.pageText
            reader.closeTab(at: other)
        }
        await pause(800)
        check("closing a tab mid-search frees its text and bar", weakText == nil && !barShown, "text \(weakText != nil)")

        if !QuietMode.isOn { await keyboardChecks() } else {
            skips += 1; print("SKIP  keyboard checks (⌘F, typing, Return, ⇧Return, ⌘G, Esc, ⌘W): need focus")
        }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    // MARK: Keyboard (focus runs only)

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
        await pause(60)
        if !flags.isEmpty {
            let release = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: reader?.window?.windowNumber ?? 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!
            NSApp.postEvent(release, atStart: false)
            await pause(40)
        }
    }

    func type(_ text: String) async {
        let codes: [Character: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8,
                                             "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "y": 16, "t": 17, "e": 14]
        for character in text { if let code = codes[character] { await press(code) } }
        await pause(80)
    }

    func keyboardChecks() async {
        find?.close(restoreFocus: true)
        await ensureFocus()
        guard isKey else { skips += 1; print("SKIP  keyboard checks: couldn't get focus"); return }
        focusLost = false
        await press(3, .maskCommand)                    // ⌘F
        check("⌘F opens the bar with the cursor in the field", barShown && fieldHasFocus)
        check("the last query comes back selected", bar?.field.stringValue == "lazy"
              && (bar?.field.currentEditor()?.selectedRange.length ?? 0) == 4)
        await type("fox")
        let total = find?.matches.count ?? 0
        check("typing replaces it and searches", bar?.field.stringValue == "fox" && total > 0, "'\(count)'")
        let start = find?.current ?? -1
        await press(36)                                 // Return
        check("Return goes to the next match", find?.current == (start + 1) % max(total, 1) && fieldHasFocus)
        await press(36, .maskShift)                     // ⇧Return
        check("⇧Return goes back", find?.current == start)
        await press(5, .maskCommand)                    // ⌘G
        check("⌘G goes to the next match", find?.current == (start + 1) % max(total, 1))
        await press(5, [.maskCommand, .maskShift])      // ⇧⌘G
        check("⇧⌘G goes back", find?.current == start)
        await press(53)                                 // Esc
        check("Esc closes the bar, keys go back to the page", !barShown && pageHasFocus && highlights.isEmpty)
        await press(5, .maskCommand)                    // ⌘G with the bar closed
        check("⌘G with the bar closed reopens it on the last query", barShown && bar?.field.stringValue == "fox"
              && find?.current != nil)
        let tabs = reader?.tabs.count ?? 0
        await press(13, .maskCommand)                   // ⌘W
        check("⌘W closes only the bar", !barShown && reader?.tabs.count == tabs)
        if let view = pdfView, let page = view.currentPage, let selection = page.selection(for: NSRange(location: 0, length: 4)) {
            view.setCurrentSelection(selection, animate: false)
            await press(14, .maskCommand)               // ⌘E
            check("⌘E finds the selected text", barShown && bar?.field.stringValue == selection.string?
                    .trimmingCharacters(in: .whitespacesAndNewlines), "'\(bar?.field.stringValue ?? "")'")
        }
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = FindHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
