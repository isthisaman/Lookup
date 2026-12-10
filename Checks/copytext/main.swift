import AppKit
import CoreText
import PDFKit
@testable import Lookup

// UI checks for clean copying (quiet): a PDF with known paragraphs, all of a page selected, ⌘C's own path (into a
// private pasteboard, so the owner's clipboard is left alone), Copy As Laid Out, the menu item and the setting.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class CopyTextHarness {
    var failures = 0, passes = 0
    let outDir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? NSTemporaryDirectory()

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    /// A page of text: (line, x, y) in page points, 11pt Times.
    let lines: [(String, CGFloat, CGFloat)] = [
        ("The relativistic hy-", 72, 700),
        ("drodynamic equations are well-", 72, 686),
        ("known and describe the Navier-", 72, 672),
        ("Stokes flow of a fluid with \u{FB01}nite viscosity, given on one long line.", 72, 658),
        ("A second paragraph starts here and", 90, 644),
        ("ends on this line.", 72, 630),
        ("Results", 72, 600),
        ("Text after a heading.", 72, 570),
    ]
    let expected = "The relativistic hydrodynamic equations are well-known and describe the Navier-Stokes flow of a fluid with "
        + "finite viscosity, given on one long line.\n\nA second paragraph starts here and ends on this line.\n\nResults\n\n"
        + "Text after a heading."

    func makePDF() -> URL {
        let url = URL(fileURLWithPath: outDir).appendingPathComponent("copytext.pdf")
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(url as CFURL, mediaBox: &media, nil)!
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Times New Roman" as CFString, 11, nil)
        for (text, x, y) in lines {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, context)
        }
        context.endPDFPage()
        context.closePDF()
        return url
    }

    func run() async {
        await pause(900)
        guard let reader, let appDelegate = NSApp.delegate as? AppDelegate else { print("ABORT  no window"); failures += 1; return }
        appDelegate.open([makePDF()], in: reader)
        await pause(400)
        guard let view = reader.selectedTab?.pdfView, reader.selectedTab?.title == "copytext", let page = view.document?.page(at: 0) else {
            check("the made-up PDF opens", false); return
        }
        let mine = NSPasteboard(name: NSPasteboard.Name("local.lookup.test.copytext"))
        mine.clearContents()
        view.copyPasteboard = mine
        let clipboard = NSPasteboard.general.changeCount
        view.currentSelection = page.selection(for: page.bounds(for: .cropBox))
        check("(the page's text is selected)", view.currentSelection?.string?.contains("hy-") == true)

        // ⌘C: clean paragraphs.
        view.copy(nil)
        let copied = mine.string(forType: .string) ?? ""
        check("Copy: clean paragraphs (hyphens mended or kept, ligature spelled out, paragraphs apart)", copied == expected,
              copied.debugDescription)
        // Copy As Laid Out: the lines as PDFKit gives them.
        mine.clearContents()
        view.copyAsLaidOut(nil)
        let laidOut = mine.string(forType: .string) ?? ""
        check("Copy As Laid Out: line breaks and hyphens as in the PDF", laidOut.contains("hy-\ndrodynamic") && laidOut.contains("well-\nknown"),
              laidOut.prefix(80).debugDescription)
        check("Edit ▸ Copy As Laid Out, ⌥⌘C", ShortcutStore.shared.menuPath(for: Commands.copyAsLaidOut) == "Edit ▸ Copy As Laid Out"
              && ShortcutStore.shared.shortcut(for: Commands.copyAsLaidOut) == Shortcut("c", [.command, .option]))

        // The setting (on by default), in Settings ▸ General.
        check("clean copying is on by default", Preferences.copiesCleanText)
        if let general = SettingsWindowController.shared.view(of: .general) {
            func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
                ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
            }
            let box = all(NSButton.self, in: general).first { $0.title.hasPrefix("Copy joins lines") }
            box?.performClick(nil)
            check("Settings ▸ General ▸ Copying turns it off", box != nil && !Preferences.copiesCleanText)
            box?.performClick(nil)
            check("…and on again", Preferences.copiesCleanText)
        }

        // Nothing selected: nothing copied, and the owner's clipboard was never touched.
        mine.clearContents()
        view.currentSelection = nil
        view.copyAsLaidOut(nil)
        check("nothing selected: nothing copied", mine.string(forType: .string) == nil)
        check("the real clipboard was never touched", NSPasteboard.general.changeCount == clipboard)
        mine.releaseGlobally()
        print("RESULT \(passes) passed, \(failures) failed, 0 skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = CopyTextHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
