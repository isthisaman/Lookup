import AppKit
import PDFKit
@testable import Lookup

// UI checks (quiet) for lookup: links, handed to the app as macOS hands them (`application(_:open:)`): a PDF opens at the
// link's page and stays there once the window has drawn; one already open moves there as a jump ⌘[ undoes; the
// same PDF through a folder link and other capitals finds its tab; past the end goes to the last page; no page, page 0
// and a broken link leave the page alone; a tab that had been unloaded still lands on the page. Also that this test
// app doesn't claim lookup: links (checks.sh takes them out of its Info.plist). Launched with a.pdf; BOOK_PDF (500
// pages) is copied into "Linked Books" here, PDFS is the folder with b, c and d.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class LookupLinkHarness {
    var failures = 0, passes = 0, skips = 0
    let manager = FileManager.default
    let env = ProcessInfo.processInfo.environment
    var delegate: AppDelegate { NSApp.delegate as! AppDelegate }

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func skip(_ name: String, _ why: String) { skips += 1; print("SKIP  \(name)  — \(why)"); fflush(stdout) }
    func pause(_ ms: UInt64 = 120) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    /// lookup:///path (escaped) + `tail`, as a note's link would be written.
    func link(_ path: String, _ tail: String = "") -> URL {
        var parts = URLComponents(); parts.scheme = "lookup"; parts.host = ""; parts.path = path
        return URL(string: parts.string! + tail)!
    }
    func follow(_ url: URL) { delegate.application(NSApp, open: [url]) }
    /// The page on screen (as the page box counts it).
    func page(_ tab: ReaderTab?) -> Int { tab?.pdfView?.currentPage.flatMap { tab?.pdfView?.document?.index(for: $0) } ?? -1 }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 1, let out = env["HARNESS_OUT"], let bookPDF = env["BOOK_PDF"],
              let pdfs = env["PDFS"] else {
            print("ABORT  expected a window with a.pdf, HARNESS_OUT, BOOK_PDF and PDFS"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        let start = reader.tabs[0]
        check("this test app doesn't claim lookup: links", Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") == nil)

        // A book in a folder with a space in its name, and a folder link to it.
        let base = URL(fileURLWithPath: out)
        let folder = base.appendingPathComponent("Linked Books"), shelf = base.appendingPathComponent("Shelf")
        try? manager.removeItem(at: folder); try? manager.removeItem(at: shelf)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookURL = folder.appendingPathComponent("Book One.pdf")
        try? manager.copyItem(at: URL(fileURLWithPath: bookPDF), to: bookURL)
        try? manager.createSymbolicLink(at: shelf, withDestinationURL: folder)
        let bookPath = FileRename.realPath(bookURL.path) ?? bookURL.path

        // Not open yet: a new tab at the page.
        follow(link(bookURL.path, "#page=54"))
        guard reader.tabs.count == 2, let book = reader.selectedTab, book.url.path == bookPath else {
            print("ABORT  the link didn't open Book One as a new tab: \(reader.tabs.map(\.url.path))"); failures += 1; finish(); return
        }
        check("a new tab opens at the link's page", page(book) == 53, "page \(page(book) + 1)")
        await pause(700)
        check("…and is still there once the window has drawn", page(book) == 53, "page \(page(book) + 1)")
        check("…which isn't a jump (⌘[ has nowhere to go)", !book.history.canGoBack)

        // Already open: moves there, as a jump.
        book.pdfView?.go(to: book.document.page(at: 2)!)
        await pause(200)
        follow(link(bookURL.path, "#page=120"))
        check("open already: no second tab", reader.tabs.count == 2 && reader.selectedTab === book)
        check("…it moves to the page", page(book) == 119, "page \(page(book) + 1)")
        check("…as a jump ⌘[ undoes", book.history.back.last?.page == 2, "back to page \((book.history.back.last?.page ?? -2) + 1)")

        // Through the folder link, with other capitals: the same tab.
        let shouting = shelf.path + "/BOOK ONE.PDF"
        if manager.fileExists(atPath: shouting) {
            follow(link(shouting, "#page=10"))
            check("through a folder link, other capitals: the same tab", reader.tabs.count == 2 && reader.selectedTab === book
                  && book.url.path == bookPath, reader.tabs.map(\.url.lastPathComponent).joined(separator: ", "))
            check("…at the page", page(book) == 9, "page \(page(book) + 1)")
        } else {
            skip("through a folder link, other capitals", "this disk tells capitals apart")
        }

        // Past the end, no page, page 0, a broken link.
        follow(link(bookURL.path, "#page=9999"))
        let last = book.document.pageCount - 1
        check("past the end: the last page", page(book) == last, "page \(page(book) + 1) of \(last + 1)")
        book.pdfView?.go(to: book.document.page(at: 300)!)
        await pause(200)
        reader.selectTab(at: reader.tabs.firstIndex { $0 === start }!)
        follow(link(bookURL.path))
        check("no page: the tab comes forward, where it was", reader.selectedTab === book && page(book) == 300, "page \(page(book) + 1)")
        follow(link(bookURL.path, "#page=0"))
        check("page 0: stays where it was", page(book) == 300, "page \(page(book) + 1)")
        reader.selectTab(at: reader.tabs.firstIndex { $0 === start }!)
        follow(URL(string: "lookup:/" + bookURL.path.replacingOccurrences(of: " ", with: "%20") + "#page=5")!)   // two slashes
        check("a broken link (two slashes): nothing happens", reader.tabs.count == 2 && reader.selectedTab === start)

        // A tab that had been unloaded (more recent tabs took its place): it's put back where it was, then moves.
        delegate.open(["b", "c", "d"].map { URL(fileURLWithPath: pdfs).appendingPathComponent("\($0).pdf") }, in: reader)
        await pause(300)
        check("set up: Book One unloaded", book.pdfView == nil && reader.tabs.count == 5)
        let jumpsBefore = book.history.back.count
        follow(link(bookURL.path, "#page=200"))
        check("an unloaded tab: lands on the page", reader.selectedTab === book && page(book) == 199, "page \(page(book) + 1)")
        await pause(700)
        check("…and stays there", page(book) == 199, "page \(page(book) + 1)")
        check("…as a jump back to where it was", book.history.back.count == jumpsBefore + 1 && book.history.back.last?.page == 300,
              "back to page \((book.history.back.last?.page ?? -2) + 1)")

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
let harness = LookupLinkHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
