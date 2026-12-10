import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for reading a scanned book's text inside Lookup: Read Text offered only for a scanned PDF (menus, the
// find bar's offer), the reading helper started and its progress shown, the tab switched in place to the text copy at
// the same spot, Find finding words, page labels and contents from the original, a contents jump, a highlight on the
// recognised text kept under the original's key, ⇧⌘T reopening straight on the text, stopping and carrying on, and
// Forget Text. The reading helper is this executable started with --ocr-helper (so the first line of the program).
launchStart = CFAbsoluteTimeGetCurrent()
OCRHelper.runIfRequested()

@MainActor
final class OCRHarness {
    var failures = 0, passes = 0, skips = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    func tab(_ title: String) -> ReaderTab? { reader?.tabs.first { $0.title == title } }
    func select(_ title: String) {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
    }
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64 = 120) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    /// Waits up to `seconds` for `condition`; whether it came true.
    func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while !condition() { if Date() > until { return false }; await pause(50) }
        return true
    }
    func items(_ action: Selector, in menu: NSMenu? = NSApp.mainMenu) -> [NSMenuItem] {
        (menu?.items ?? []).flatMap { item in (item.action == action ? [item] : []) + items(action, in: item.submenu) }
    }
    var count: String { reader?.find?.bar.countLabel.stringValue ?? "-" }
    func page(of view: ReaderView?) -> Int { view?.currentPage.flatMap { view?.document?.index(for: $0) } ?? -1 }

    /// This app's footprint in MB, measured by checks.sh (`footprint`, phys_footprint) once it's steady.
    func footprint(_ n: Int) async -> Double? {
        guard let out = ProcessInfo.processInfo.environment["HARNESS_OUT"] else { return nil }
        await pause(2500)   // drawings become reclaimable a moment after they're made
        try? "\(getpid())".write(toFile: "\(out)/mem-ready-\(n)", atomically: true, encoding: .utf8)
        let result = "\(out)/mem-result-\(n)"
        for _ in 0..<100 {
            if let text = try? String(contentsOfFile: result, encoding: .utf8), !text.isEmpty {
                let parts = text.replacingOccurrences(of: "Footprint: ", with: "").split(separator: " ")
                guard let value = parts.first.flatMap({ Double($0) }) else { return nil }
                return parts.dropFirst().first == "KB" ? value / 1024 : value
            }
            await pause(100)
        }
        return nil
    }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 2, let scanned = tab("scanned"), let plain = tab("a") else {
            print("ABORT  expected one window with the tabs scanned and a"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        // A fresh store (this test app's own: its own bundle id). A run before this one leaves the book read, and then
        // it opens straight on its text: forget it first.
        let openedOnText = scanned.isRecognized
        if openedOnText { (NSApp.delegate as? AppDelegate)?.forgetText(forPath: scanned.url.path) }
        print("(the book \(openedOnText ? "opened on its text from an earlier run" : "had no text yet"))")
        try? FileManager.default.removeItem(at: OCRStore.shared.folder)
        OCRStore.shared.reload()
        select("scanned")
        await pause(300)

        // Offered only for a scanned PDF.
        check("a scanned PDF: Read Text is offered", reader.canReadText(scanned) && !scanned.isRecognized && scanned.isMostlyScanned)
        check("a typeset PDF: it isn't", !reader.canReadText(plain) && !plain.isMostlyScanned)
        let readItems = items(#selector(ReaderWindowController.readText(_:)))
        check("Read Text is in Edit ▸ Find and in the File menu", readItems.count == 2
              && readItems.contains { $0.menu?.title == "Find" } && readItems.contains { $0.menu?.title == "File" },
              readItems.map { $0.menu?.title ?? "?" }.joined(separator: ", "))
        check("Forget Text is in Edit ▸ Find", items(#selector(ReaderWindowController.forgetText(_:))).first?.menu?.title == "Find")
        if let item = readItems.first {
            _ = reader.validateTextItem(item)
            check("its title: Read Text", item.title == "Read Text")
        }

        // The find bar offers it when nothing is found.
        reader.openFind(focus: false)
        reader.find?.setQuery("quick")
        let offered = await wait(10) { reader.find?.bar.offerButton.isHidden == false }
        check("Find in a scanned PDF finds nothing and offers Read Text", offered && count == "No text ·", "'\(count)'")

        // Reading.
        reader.find?.close(restoreFocus: false)
        let memoryScan = await footprint(1)
        reader.openFind(focus: false)
        scanned.pdfView?.go(to: scanned.document.page(at: 2)!)
        await pause(200)
        let spotBefore = page(of: scanned.pdfView)
        reader.toggleReading(scanned)
        check("reading starts", OCRReader.shared.isReading(scanned.url))
        if let item = readItems.first {
            _ = reader.validateTextItem(item)
            check("…the menu item says Stop Reading Text", item.title == "Stop Reading Text")
        }
        let boxShown = await wait(10) { scanned.pdfView?.readingBox?.label.stringValue.hasPrefix("Reading text") == true }
        check("a progress box at the page's bottom left", boxShown && (scanned.pdfView?.readingBox?.frame.minX ?? 99) <= FindLook.margin + 1,
              scanned.pdfView?.readingBox?.label.stringValue ?? "no box")
        let done = await wait(90) { scanned.isRecognized }
        check("done: the tab shows the text copy", done && scanned.document.isTextCopy && scanned.document.structure === scanned.source)
        guard done, let view = scanned.pdfView else { finish(); return }
        await pause(400)
        check("…at the same spot", page(of: view) == spotBefore, "page \(page(of: view) + 1), was \(spotBefore + 1)")
        check("…the progress box gone", view.readingBox == nil)
        check("…the store has it, complete", OCRStore.shared.entry(for: scanned.bookmarkKey)?.complete == true)
        let found = await wait(10) { self.count == "1 of 1" }
        check("the find bar opened again on its query, and finds it", found && reader.find?.tab === scanned, "'\(count)'")
        reader.find?.close(restoreFocus: false)
        let memoryText = await footprint(2)
        if let memoryScan, let memoryText {
            check("showing the text costs little memory (Lookup never loads Vision)", memoryText - memoryScan < 15,
                  String(format: "%.0f MB with the scan, %.0f MB with its text", memoryScan, memoryText))
        } else {
            skips += 1; print("SKIP  memory: no footprint (run through checks.sh)")
        }
        reader.openFind(focus: false)
        check("page labels come from the original", view.document?.pageLabel(at: 2) == "1" && view.document?.pageLabel(at: 0) == "i")
        check("the contents are the original's", scanned.contents.root?.numberOfChildren == 3)
        if let sideways = scanned.contents.root?.child(at: 2)?.target {
            view.go(to: sideways)
            await pause(300)
            check("a contents jump lands on the copy's page", view.currentPage === scanned.document.page(at: 3), "page \(page(of: view) + 1)")
        }
        check("bookmarks and highlights go by the original", scanned.bookmarkKey.path == scanned.url.path && scanned.bookmarkKey.pageCount == 10
              && scanned.bookmarkKey.pdfID == scanned.source.permanentID)

        // Highlighting recognised text.
        view.go(to: scanned.document.page(at: 0)!)
        await pause(200)
        let first = scanned.document.page(at: 0)!
        let range = ((first.string ?? "") as NSString).range(of: "quick brown fox")
        if range.location != NSNotFound, let selection = first.selection(for: range) {
            view.setCurrentSelection(selection, animate: false)
            let made = view.highlightSelection()
            let file = HighlightStore.shared.file(for: scanned.bookmarkKey)
            check("a highlight on recognised text is kept under the original's key", made && file?.highlights.first?.text == "quick brown fox",
                  file?.highlights.first?.text ?? "none")
        } else {
            check("a highlight on recognised text is kept under the original's key", false, "phrase not found on page 1")
        }
        let all = first.selection(for: NSRange(location: 0, length: (first.string ?? "").utf16.count))
        check("copying recognised text works", (all.flatMap { CleanText.text(of: $0) } ?? "").contains("quick brown fox"))

        // ⇧⌘T: reopening goes straight to the text.
        if let index = reader.tabs.firstIndex(where: { $0 === scanned }) {
            reader.closeTab(at: index)
            await pause(300)
            (NSApp.delegate as? AppDelegate)?.reopenClosedTab(nil)
            let back = await wait(5) { self.tab("scanned") != nil }
            check("⇧⌘T reopens it straight on its text", back && tab("scanned")?.isRecognized == true)
        }

        // Forget Text: a plain scan again, the copy deleted.
        guard let again = tab("scanned") else { finish(); return }
        let copyFile = OCRStore.shared.entry(for: again.bookmarkKey).map { OCRStore.shared.files(for: $0).copy }
        (NSApp.delegate as? AppDelegate)?.forgetText(forPath: again.url.path)
        await pause(300)
        check("Forget Text: the tab shows the scan again", !again.isRecognized && again.pdfView?.document === again.source)
        check("…the entry and the copy are gone", OCRStore.shared.entry(for: again.bookmarkKey) == nil
              && copyFile.map { !FileManager.default.fileExists(atPath: $0.path) } == true)
        check("…and its highlights show on the scan (it had opened on its text)",
              again.source.page(at: 0)?.marks?.highlights.isEmpty == false)

        // Stopping and carrying on.
        select("scanned")
        reader.toggleReading(again)
        _ = await wait(20) { (OCRReader.shared.progress(for: again.url)?.done ?? 0) >= 2 }
        let finishedFirst = again.isRecognized
        reader.toggleReading(again)   // stop
        let stopped = await wait(5) { !OCRReader.shared.isReading(again.url) }
        await pause(200)
        if finishedFirst || again.isRecognized {
            skips += 1; print("SKIP  stopping mid-way: the book was read before the stop arrived")
        } else {
            let entry = OCRStore.shared.entry(for: again.bookmarkKey)
            let read = entry.map { OCRJournal.read(OCRStore.shared.files(for: $0).journal).count } ?? 0
            check("Stop ends the reading, keeping the pages read", stopped && read >= 2 && read < 10 && entry?.complete == false, "\(read) pages kept")
            var firstProgress: Int?
            let observer = NotificationCenter.default.addObserver(forName: OCRReader.progressChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { if firstProgress == nil, let p = OCRReader.shared.progress(for: again.url), p.done > 0 { firstProgress = p.done } }
            }
            reader.toggleReading(again)
            let doneAgain = await wait(60) { again.isRecognized }
            NotificationCenter.default.removeObserver(observer)
            check("Read Text again carries on where it stopped", doneAgain && (firstProgress ?? 0) >= read, "first progress \(firstProgress ?? -1), kept \(read)")
        }
        check("no reading helper left running", OCRReader.shared.current == nil)
        finish()
    }

    func finish() {
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = OCRHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
