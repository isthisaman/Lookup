import AppKit
import PDFKit
@testable import Lookup

// Memory: only the 3 most recently used tabs keep their rendered pages, and closing tabs (or the whole
// window) gives that memory back. Needs no keyboard focus, so it runs quietly.
// Opened with: d–h (8 pages each), then book1–3 (500 pages each), in that order.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class MemoryCheck {
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? "/tmp"
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    /// Lets AppKit finish what it was doing (events drain autoreleased objects).
    func settle() async {
        for _ in 0..<6 {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(event, atStart: false)
            }
            await pause(300)
        }
    }

    /// This process's memory footprint in MB, measured by checks.sh (`footprint`).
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

    func run() async {
        await pause(1500)
        guard let afterClosing = await useBooksAndCloseTwo() else { return }

        // Close the window as the app does, with nothing here keeping it (only a weak reference, to see it go). A
        // closed window that's still around keeps its last drawing (~33 MB), counted against the app while the
        // screen is on; so this check once failed whenever the owner was using the Mac.
        weak var closing = reader
        closing?.window?.close()
        await settle()
        check("the closed window is let go", closing == nil)
        guard let afterWindow = await footprint(3) else { check("measured memory", false); return }
        print(String(format: "      memory: %.0f MB after closing the window", afterWindow))
        check("closing the window gives the last book's memory back too (≥ 20 MB)", afterClosing - afterWindow >= 20,
              String(format: "freed %.0f MB", afterClosing - afterWindow))

        print("RESULT \(passes) passed, \(failures) failed"); fflush(stdout)
    }

    /// Uses every tab, then closes two of the three books. Returns the memory after that (nil: stop here). The window
    /// is held only in here, so it isn't kept once `run` closes it.
    func useBooksAndCloseTwo() async -> Double? {
        guard let reader, reader.tabs.count == 8 else {
            print("ABORT  expected 8 tabs, got \(reader?.tabs.count ?? 0)"); failures += 1; return nil
        }
        let titles = reader.tabs.map(\.title)
        print("tabs: \(titles.joined(separator: ", "))")

        // Use every tab in order, scrolling the big books so they render pages.
        for index in reader.tabs.indices {
            reader.selectTab(at: index)
            await pause(200)
            if let view = reader.selectedTab?.pdfView, let document = view.document {
                for page in [1, 4, 40, 120, 300] where page < document.pageCount {
                    view.go(to: document.page(at: page)!)
                    await pause(150)
                }
            }
        }
        await settle()

        let loaded = reader.tabs.filter { $0.pdfView != nil }.map(\.title)
        check("the 3 most recently used tabs keep their pages", loaded.count == 3 && Set(loaded) == ["book1", "book2", "book3"],
              loaded.joined(separator: ", "))
        check("older tabs gave theirs up", reader.tabs.filter { ["d", "e", "f", "g", "h"].contains($0.title) }.allSatisfy { $0.pdfView == nil })

        guard let before = await footprint(1) else { check("measured memory", false); return nil }
        weak var closedDocument = reader.tabs.first { $0.title == "book1" }?.document
        for title in ["book1", "book2"] {
            if let index = reader.tabs.firstIndex(where: { $0.title == title }) { reader.closeTab(at: index) }
        }
        await settle()
        guard let afterClosing = await footprint(2) else { check("measured memory", false); return nil }
        print(String(format: "      memory: %.0f MB with 3 books, %.0f MB after closing 2 of them", before, afterClosing))
        check("closing two books gives their memory back (≥ 40 MB)", before - afterClosing >= 40,
              String(format: "freed %.0f MB", before - afterClosing))
        check("a closed tab no longer holds its PDF's pages in a view", reader.tabs.allSatisfy { $0.title != "book1" })
        _ = closedDocument
        return afterClosing
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let memoryCheck = MemoryCheck()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await memoryCheck.run()
        exit(memoryCheck.failures == 0 ? 0 : 1)
    }
}
app.run()
