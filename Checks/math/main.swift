import AppKit
import PDFKit
@testable import Lookup

// UI checks for LaTeX math in notes and bookmark names (quiet): nothing typeset at launch; a bookmark name's math
// typeset in the panel's row (a picture that fits the row), prices left as text, a formula that can't be typeset shown
// as typed and dimmer; renaming shows the source; Go ▸ Bookmarks gets pictures; ⌘; lists the source; a free note's box
// grows a typeset preview strip only while it has math; the Highlights row and the note shown on hover typeset it;
// shortcuts changing in Settings redraw the rows; the switch off shows the source everywhere; and, with a TeX
// installed, the fallback typesets what SwiftMath can't and the row updates when it's ready.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class MathHarness {
    var failures = 0, passes = 0, skips = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var panel: ContentsPanelView? { root?.contentsPanel }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var document: PDFDocument? { tab?.document }
    var notes: [PageNote] { tab.flatMap { HighlightStore.shared.file(for: $0.bookmarkKey) }?.notes ?? [] }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func skip(_ name: String, _ why: String) {
        skips += 1
        print("SKIP  \(name)  — \(why)"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func scroll(to page: Int, y: Double) async {
        view?.go(to: ReadingPosition(page: page, x: 0, y: y, scale: nil), applyingScale: false)
        await pause(250)
    }
    func windowPoint(_ point: CGPoint, on page: Int) -> NSPoint {
        guard let view, let pdfPage = document?.page(at: page) else { return .zero }
        return view.convert(view.convert(point, from: pdfPage), to: nil)
    }
    func type(_ text: String) {
        guard let editor = view?.noteEditor else { return }
        editor.textView.string = text
        editor.textView.didChangeText()
    }

    /// How many pictures (formulas) `string` holds.
    func pictures(_ string: NSAttributedString?) -> Int {
        guard let string else { return 0 }
        var count = 0
        string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, _, _ in
            if value != nil { count += 1 }
        }
        return count
    }
    /// The tallest picture in `string`, in points.
    func tallest(_ string: NSAttributedString?) -> CGFloat {
        guard let string else { return 0 }
        var height: CGFloat = 0
        string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { height = max(height, attachment.bounds.height) }
        }
        return height
    }
    func bookmarkCell(_ row: Int) -> ContentsCellView? {
        panel?.bookmarkTable.view(atColumn: 0, row: row, makeIfNecessary: true) as? ContentsCellView
    }
    func bookmarkTitle(_ row: Int) -> NSAttributedString? { bookmarkCell(row)?.textField?.attributedStringValue }

    func clearMarks() {
        guard let key = tab?.bookmarkKey else { return }
        for bookmark in BookmarkStore.shared.bookmarks(for: key) { BookmarkStore.shared.delete(bookmark.id, for: key) }
        if let file = HighlightStore.shared.file(for: key) {
            HighlightStore.shared.apply(HighlightChange(removedHighlights: file.highlights.map(\.id), removedNotes: file.notes.map(\.id)),
                                        for: key)
        }
    }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.contains(where: { $0.title == "toc" }) else {
            print("ABORT  expected the toc test PDF to be open"); failures += 1; return
        }
        check("no formula typeset at launch", MathRenderer.typesetCount == 0, "\(MathRenderer.typesetCount)")
        Preferences.tabBarAnimationDuration = 0
        Preferences.typesetsMath = true
        Preferences.mathUsesTeX = false
        Preferences.mathShortcuts = MathShortcuts.defaultText
        Preferences.texPackages = ""
        Preferences.texPath = nil
        if let index = reader.tabs.firstIndex(where: { $0.title == "toc" }) { reader.selectTab(at: index) }
        await pause(250)
        clearMarks()
        guard let key = tab?.bookmarkKey else { check("the tab's bookmark key", false); return }

        // Bookmark names.
        let gauss = "Gauss $\\oint \\mathbf{E}\\cdot d\\mathbf{A} = Q/\\varepsilon_0$"
        let prices = "Price $5 and $10"
        let bad = "Bad $\\left( a \\middle| b \\right)$"
        for (page, name) in [(4, gauss), (8, prices), (12, bad)] {
            await scroll(to: page, y: 700)
            reader.addBookmarkHere()
            if let bookmark = tab?.bookmarks.first(where: { $0.position.page == page }) {
                BookmarkStore.shared.rename(bookmark.id, to: name, for: key)
            }
        }
        check("three bookmarks named", tab?.bookmarks.map(\.name) == [gauss, prices, bad], "\(tab?.bookmarks.map(\.name) ?? [])")
        Preferences.contentsShowsHighlights = false
        Preferences.contentsShowsBookmarks = true
        Preferences.contentsShown = true
        await pause(500)
        guard let panel else { check("the contents panel", false); return }
        check("the panel shows the bookmarks", panel.bookmarkTable.numberOfRows == 3, "\(panel.bookmarkTable.numberOfRows)")
        let row0 = bookmarkTitle(0)
        check("a name's math is typeset in its row (one picture)", pictures(row0) == 1 && row0?.string.hasPrefix("Gauss ") == true,
              "\(pictures(row0)) pictures in \(row0?.string ?? "nil")")
        check("…by SwiftMath, on demand", MathRenderer.typesetCount > 0)
        check("…and it fits the row", tallest(row0) > 8 && tallest(row0) <= TabStripView.rowHeight, "\(tallest(row0))")
        check("prices stay text", pictures(bookmarkTitle(1)) == 0 && bookmarkTitle(1)?.string == prices, bookmarkTitle(1)?.string ?? "nil")
        let row2 = bookmarkTitle(2)
        let dollar = (row2?.string as NSString?)?.range(of: "$").location ?? NSNotFound
        let badColor = dollar == NSNotFound ? nil : row2?.attribute(.foregroundColor, at: dollar, effectiveRange: nil) as? NSColor
        check("a formula that can't be typeset shows as typed, dimmer", pictures(row2) == 0 && row2?.string == bad && badColor == Theme.dimText,
              "\(row2?.string ?? "nil") \(String(describing: badColor))")

        // Renaming shows the source; Esc puts the typeset name back.
        panel.beginRenaming(0)
        await pause(100)
        if let cell = bookmarkCell(0), let field = cell.textField {
            check("renaming shows the name as typed", field.stringValue == gauss, field.stringValue)
            if let editor = field.currentEditor() as? NSTextView {
                _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
            } else {
                cell.endEditing()
            }
            await pause(150)
            check("…and Esc shows it typeset again", pictures(bookmarkTitle(0)) == 1)
        } else {
            check("renaming starts", false)
        }

        // Go ▸ Bookmarks.
        BookmarksMenu.shared.reader = { [weak self] in self?.reader }
        let menu = NSMenu()
        BookmarksMenu.shared.menuNeedsUpdate(menu)
        check("Go ▸ Bookmarks: the name's math as a picture (as typed in its tooltip)", menu.items.count == 3
              && pictures(menu.items[0].attributedTitle) == 1 && menu.items[0].title.hasPrefix("Gauss ") && menu.items[0].toolTip == gauss,
              "\(menu.items.map(\.title))")
        check("…a name without math is a plain item", menu.items.count == 3 && menu.items[1].attributedTitle == nil)

        // ⌘; lists the source.
        reader.openContentsSearch()
        let listed = root?.overlay?.listed.filter { $0.kind == .bookmark }.map(\.title) ?? []
        check("⌘; lists bookmark names as typed", listed.contains(gauss), "\(listed)")
        root?.overlay?.onDismiss?()

        // A free note: the box's preview strip.
        await scroll(to: 6, y: 792)
        view?.addFreeNote(atView: view?.convert(windowPoint(CGPoint(x: 400, y: 600), on: 6), from: nil) ?? .zero)
        guard let editor = view?.noteEditor else { check("a free note opens its box", false); return }
        type("Just words")
        let plainHeight = editor.frame.height
        check("no math: no preview strip", editor.preview.isHidden)
        let noteText = "Energy $E = mc^2$, and $$\\int_0^1 x^2\\,dx = \\frac{1}{3}$$"
        type(noteText)
        check("with math: a typeset preview under the text", !editor.preview.isHidden && pictures(editor.preview.attributedStringValue) == 2,
              "\(pictures(editor.preview.attributedStringValue)) pictures")
        check("…the box grows to hold it", editor.frame.height > plainHeight + 20, "\(plainHeight) → \(editor.frame.height)")
        check("…the preview sits under the text, inside the box", editor.preview.frame.minY >= (editor.textView.enclosingScrollView?.frame.maxY ?? 0)
              && editor.preview.frame.maxY <= editor.bounds.maxY, "\(editor.preview.frame) in \(editor.bounds)")
        check("the text being typed stays as typed", editor.textView.string == noteText)
        view?.finishNoteEditor(editor.textView.string, save: true)
        await pause(100)
        check("the note is saved as typed", notes.first?.text == noteText, notes.first?.text ?? "nil")

        // The Highlights side.
        Preferences.contentsShowsHighlights = true
        await pause(400)
        let list = panel.highlightList
        let noteRow = list.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? HighlightCellView
        check("the Highlights row typesets the note (on one line)", pictures(noteRow?.textField?.attributedStringValue) == 2,
              noteRow?.textField?.attributedStringValue.string ?? "nil")
        let rowHeight = list.table.rect(ofRow: 0).height
        check("…its row is tall enough for it", rowHeight >= 28 && rowHeight >= tallest(noteRow?.textField?.attributedStringValue),
              "\(rowHeight)")

        // The note shown on hover.
        if let note = notes.first, let pageView = view {
            let icon = windowPoint(CGPoint(x: note.iconRect.midX, y: note.iconRect.midY), on: 6)
            pageView.pointerLocation = { icon }
            pageView.noteHover(atView: pageView.convert(icon, from: nil))
            await pause(UInt64(LinkPreviewLook.delay * 1000) + 250)
            let bubble = pageView.noteBubble
            check("resting on the note shows it typeset", bubble?.isHidden == false && pictures(bubble?.shown) == 2 && bubble?.text == noteText,
                  "\(pictures(bubble?.shown)) pictures, \(bubble?.text ?? "none")")
            check("…display math on a line of its own", bubble?.shown.string.contains("\n") == true)
            pageView.noteHover(atView: nil)
            pageView.pointerLocation = nil
        }

        // Shortcuts: changing them in Settings redraws.
        BookmarkStore.shared.rename(tab?.bookmarks.first?.id ?? "", to: "Size $\\abs{x}$", for: key)
        Preferences.contentsShowsHighlights = false
        await pause(300)
        check("a shortcut is expanded (\\abs)", pictures(bookmarkTitle(0)) == 1, bookmarkTitle(0)?.string ?? "nil")
        Preferences.mathShortcuts = ""
        await pause(200)
        check("…without the shortcut, it shows as typed", pictures(bookmarkTitle(0)) == 0 && bookmarkTitle(0)?.string == "Size $\\abs{x}$",
              bookmarkTitle(0)?.string ?? "nil")
        Preferences.mathShortcuts = MathShortcuts.defaultText
        await pause(200)
        check("…and typeset again when it's back", pictures(bookmarkTitle(0)) == 1)

        // The switch.
        Preferences.typesetsMath = false
        await pause(200)
        check("off: names show as typed", pictures(bookmarkTitle(0)) == 0 && bookmarkTitle(0)?.string == "Size $\\abs{x}$")
        let offMenu = NSMenu()
        BookmarksMenu.shared.menuNeedsUpdate(offMenu)
        check("off: Go ▸ Bookmarks plain", offMenu.items.first?.attributedTitle.map(pictures) ?? 0 == 0)
        Preferences.contentsShowsHighlights = true
        await pause(300)
        let offRow = list.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? HighlightCellView
        check("off: notes show as typed", pictures(offRow?.textField?.attributedStringValue) == 0
              && offRow?.textField?.stringValue.contains("$E = mc^2$") == true, offRow?.textField?.stringValue ?? "nil")
        Preferences.typesetsMath = true
        await pause(300)
        let onRow = list.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? HighlightCellView
        check("on again: typeset again", pictures(onRow?.textField?.attributedStringValue) == 2)
        Preferences.contentsShowsHighlights = false
        await pause(200)

        // The TeX fallback.
        if TeXFallback.find(chosen: nil, home: NSHomeDirectory(), exists: { FileManager.default.isExecutableFile(atPath: $0) }) != nil {
            TeXFallback.shared.lookAgain()
            TeXFallback.shared.forget()
            let requests = TeXFallback.shared.requestCount
            Preferences.mathUsesTeX = true
            var waited = 0
            while pictures(bookmarkTitle(2)) == 0, waited < 8000 {
                await pause(100)
                waited += 100
            }
            check("with TeX: a formula SwiftMath can't read is typeset by it, and the row updates", pictures(bookmarkTitle(2)) == 1,
                  "after \(waited) ms, \(TeXFallback.shared.requestCount - requests) requests")
            print("INFO  TeX fallback: the row updated after \(waited) ms"); fflush(stdout)
            Preferences.mathUsesTeX = false
        } else {
            skip("the TeX fallback", "no TeX installed")
        }

        clearMarks()
        Preferences.contentsShown = false
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = MathHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
