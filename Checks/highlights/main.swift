import AppKit
import PDFKit
@testable import Lookup

// UI checks for highlights and notes (quiet): ⇧⌘H on a selection (saved, on the page, drawn), overlapping highlights
// joined with their notes, recolouring, Undo / Redo, the drawn colours on Normal, Sepia and Dark with "take on the page
// colours" on and off, free notes (box, saved text, an empty one going, Undo), a highlight's note and its pencil, the
// note shown on hover, dragging a note, marker mode (palette, colours, keys 1–8, Esc, note mode, ×, a selection
// becoming a highlight, a plain click making a note), the right-click items, the Edit menu item's title, the contents
// panel's Highlights side, ⌘;, Copy Highlights and Notes, and everything read back from the file. A quiet window is
// never key, so actions guarded by `isKey` are called through what they call.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class HighlightsHarness {
    var failures = 0, passes = 0, skips = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    var root: ReaderContentView? { reader?.window?.contentView as? ReaderContentView }
    var tab: ReaderTab? { reader?.selectedTab }
    var view: ReaderView? { tab?.pdfView }
    var document: PDFDocument? { tab?.document }
    var file: AnnotatedFile? { tab.flatMap { HighlightStore.shared.file(for: $0.bookmarkKey) } }
    var highlights: [Highlight] { file?.highlights ?? [] }
    var notes: [PageNote] { file?.notes ?? [] }
    var undo: UndoManager? { reader?.window?.undoManager }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    /// Runs `action` as one undo step. For a person each action is its own event, which the undo manager groups by;
    /// a quiet test app handles no events, so the checks turn that off and group each action themselves.
    func step(_ action: () -> Void) {
        undo?.beginUndoGrouping()
        action()
        undo?.endUndoGrouping()
    }
    func select(_ title: String) async {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
        await pause(250)
    }
    func scroll(to page: Int, y: Double) async {
        view?.go(to: ReadingPosition(page: page, x: 0, y: y, scale: nil), applyingScale: false)
        await pause(200)
    }

    /// Selects the text of "Line k: …" on page `page` (0-based), from `from` characters in, `length` long.
    @discardableResult
    func selectLine(_ k: Int, on page: Int, from: Int = 0, length: Int? = nil) -> Bool {
        guard let view, let pdfPage = document?.page(at: page), let string = pdfPage.string as NSString? else { return false }
        let start = string.range(of: "Line \(k):")
        guard start.location != NSNotFound else { return false }
        let lineEnd = string.range(of: "dog.", range: NSRange(location: start.location, length: string.length - start.location))
        let total = lineEnd.location + lineEnd.length - start.location
        let range = NSRange(location: start.location + from, length: min(length ?? total - from, total - from))
        guard let selection = pdfPage.selection(for: range) else { return false }
        view.setCurrentSelection(selection, animate: false)
        return true
    }

    func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: reader?.window?.windowNumber ?? 0,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func key(_ code: UInt16, _ character: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: reader?.window?.windowNumber ?? 0,
                         context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    }
    /// A page-space point on page `page` in window coordinates.
    func windowPoint(_ point: CGPoint, on page: Int) -> NSPoint {
        guard let view, let pdfPage = document?.page(at: page) else { return .zero }
        return view.convert(view.convert(point, from: pdfPage), to: nil)
    }
    /// Types `text` into the open note box, as typing would.
    func type(_ text: String) {
        guard let editor = view?.noteEditor else { return }
        editor.textView.string = text
        editor.textView.didChangeText()
    }

    // MARK: Pixels

    /// The page drawn on white at 2× (as the reader draws it), and the colours inside `rect` (page space): the
    /// lightest (the paper between letters) and the darkest (the letters).
    func colours(of page: Int, in rect: CGRect) -> (light: [Int], dark: [Int], common: [Int])? {
        guard let pdfPage = document?.page(at: page) else { return nil }
        let box = pdfPage.bounds(for: .mediaBox), scale: CGFloat = 2
        let width = Int(box.width * scale), height = Int(box.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        pdfPage.draw(with: .mediaBox, to: context)
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var light = [0, 0, 0], dark = [255, 255, 255], lightSum = -1, darkSum = 999
        var counts: [[Int]: Int] = [:]
        let inner = rect.insetBy(dx: 2, dy: 2)
        for py in Int((inner.minY - box.minY) * scale)..<Int((inner.maxY - box.minY) * scale) {
            for px in Int((inner.minX - box.minX) * scale)..<Int((inner.maxX - box.minX) * scale) {
                let i = ((height - 1 - py) * width + px) * 4
                let rgb = [Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])]
                let sum = rgb.reduce(0, +)
                counts[rgb, default: 0] += 1
                if sum > lightSum { lightSum = sum; light = rgb }
                if sum < darkSum { darkSum = sum; dark = rgb }
            }
        }
        return (light, dark, counts.max { $0.value < $1.value }?.key ?? [])
    }

    /// `color` as a page in `theme` draws it (recoloured).
    func recoloured(_ color: ThemeColor, as theme: PageTheme) -> [Int] {
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return [] }
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        ThemedPage.recolourPixels(of: context, as: theme)
        let p = data.bindMemory(to: UInt8.self, capacity: 4)
        return [Int(p[0]), Int(p[1]), Int(p[2])]
    }

    func rgb(_ color: ThemeColor) -> [Int] { [color.r, color.g, color.b].map { Int(($0 * 255).rounded()) } }
    func near(_ a: [Int], _ b: [Int], _ tolerance: Int = 4) -> Bool { a.count == 3 && b.count == 3 && zip(a, b).allSatisfy { abs($0 - $1) <= tolerance } }

    // MARK: Run

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.contains(where: { $0.title == "toc" }) else {
            print("ABORT  expected the toc test PDF to be open"); failures += 1; return
        }
        Preferences.tabBarAnimationDuration = 0
        await select("toc")
        HighlightStore.shared.reload()
        if let tab, let file = HighlightStore.shared.file(for: tab.bookmarkKey) {   // left by an earlier run
            HighlightStore.shared.apply(HighlightChange(removedHighlights: file.highlights.map(\.id), removedNotes: file.notes.map(\.id)),
                                        for: tab.bookmarkKey)
        }
        undo?.removeAllActions()
        undo?.groupsByEvent = false   // each action is grouped by `step`
        Preferences.highlightColorID = "yellow"
        await scroll(to: 4, y: 792)

        // ⇧⌘H on a selection.
        check("the PDF's pages show no highlights to begin with", (0..<(document?.pageCount ?? 0)).allSatisfy { document?.page(at: $0)?.marks == nil })
        selectLine(3, on: 4)
        check("Edit menu item says Highlight with text selected", menuTitle() == "Highlight", menuTitle())
        let drawsBefore = ThemedPage.drawCount
        step { reader.highlightOrToggleMarker() }
        await pause(150)
        let first = highlights.first
        check("⇧⌘H highlights the selection, in the colour used last", highlights.count == 1 && first?.color == "yellow"
              && first?.text == "Line 3: the quick brown fox jumps over the lazy dog.", "\(highlights.map(\.text))")
        check("one rect for its one line, on page 5", first?.rects.count == 1 && first?.rects.first?.page == 4, "\(first?.rects ?? [])")
        check("the selection is cleared", view?.currentSelection?.string?.isEmpty ?? true)
        check("its page carries it, the others don't", document?.page(at: 4)?.marks?.highlights.count == 1
              && document?.page(at: 5)?.marks == nil)
        check("marker mode didn't start", reader.marker.isOn == false)
        check("the page was drawn again", ThemedPage.drawCount > drawsBefore, "\(drawsBefore) → \(ThemedPage.drawCount)")

        // Drawn colours.
        if let rect = first?.rects.first?.rect {
            let yellow = HighlightColor.defaults[0].color
            Preferences.pageTheme = .normal
            if let c = colours(of: 4, in: rect) {
                check("Normal: the paper under it is the highlight colour", near(c.common, rgb(yellow)), "\(c.common) vs \(rgb(yellow))")
                check("Normal: the letters stay dark", c.dark.reduce(0, +) < 150, "\(c.dark)")
            }
            if let outside = colours(of: 4, in: rect.offsetBy(dx: 0, dy: -60)) {
                check("Normal: a line without a highlight stays white", near(outside.light, [255, 255, 255]), "\(outside.light)")
            }
            Preferences.pageTheme = .sepia
            Preferences.highlightsFollowPageColors = true
            if let c = colours(of: 4, in: rect) {
                let expected = recoloured(yellow, as: .sepia)
                check("Sepia, taking on the page colours: the highlight is recoloured with the page", near(c.common, expected, 6),
                      "\(c.common) vs \(expected)")
            }
            Preferences.pageTheme = .dark
            if let c = colours(of: 4, in: rect) {
                let expected = recoloured(yellow, as: .dark)
                check("Dark, taking on the page colours: a dark tint", near(c.common, expected, 6) && c.common.reduce(0, +) < 300,
                      "\(c.common) vs \(expected)")
                check("Dark, taking on the page colours: light letters", c.light.reduce(0, +) > 600, "\(c.light)")
            }
            Preferences.highlightsFollowPageColors = false
            if let c = colours(of: 4, in: rect) {
                check("Dark, keeping their own colours: the highlight's own colour", near(c.common, rgb(yellow)), "\(c.common) vs \(rgb(yellow))")
                check("Dark, keeping their own colours: dark letters on it, like a marker on paper", c.dark.reduce(0, +) < 150, "\(c.dark)")
            }
            if let outside = colours(of: 4, in: rect.offsetBy(dx: 0, dy: -60)) {
                check("Dark: the rest of the page is still dark", outside.light.reduce(0, +) > 500 && outside.dark.reduce(0, +) < 120,
                      "light \(outside.light), dark \(outside.dark)")
            }
            Preferences.highlightsFollowPageColors = true
            Preferences.pageTheme = .normal
        } else {
            skips += 1; print("SKIP  drawn colours: no highlight")
        }

        // Overlaps join; recolouring; Undo / Redo.
        selectLine(3, on: 4, from: 20)
        if let id = first?.id {
            step {
                view?.openNoteEditor(for: .highlight(id))
                type("First note")
                view?.finishNoteEditor(view?.noteEditor?.textView.string ?? "", save: true)
            }
        }
        check("a highlight's note is saved", highlights.first?.note == "First note", "\(highlights.first?.note ?? "nil")")
        check("a highlight with a note has a pencil", document?.page(at: 4)?.marks?.highlights.first?.pencil != nil)
        selectLine(4, on: 4, length: 12)
        step { view?.highlightSelection() }
        selectLine(3, on: 4, from: 30)
        let drawsJoin = ThemedPage.drawCount
        _ = drawsJoin
        let lineFour = highlights.first { $0.text.hasPrefix("Line 4") }
        view?.setCurrentSelection(nil, animate: false)
        // A selection across lines 3 and 4 overlaps both: they join into one, keeping the note.
        if let page = document?.page(at: 4), let string = page.string as NSString? {
            let from = string.range(of: "Line 3:").location + 10
            let to = string.range(of: "Line 4:").location + 4
            if let selection = page.selection(for: NSRange(location: from, length: to - from)) {
                view?.setCurrentSelection(selection, animate: false)
                step { view?.highlightSelection(color: "green") }
            }
        }
        let joined = highlights.first
        check("two highlights before joining", lineFour != nil)
        check("a selection overlapping two highlights joins them into one", highlights.count == 1, "\(highlights.map(\.text))")
        check("joined: both lines, in the new colour, the note kept", joined?.rects.count == 2 && joined?.color == "green"
              && joined?.note == "First note" && joined?.text.contains("Line 3") == true && joined?.text.contains("Line 4") == true,
              "\(joined?.text ?? "") / \(joined?.color ?? "") / \(joined?.note ?? "nil")")
        undo?.undo()
        check("Undo splits them again", highlights.count == 2, "\(highlights.count)")
        undo?.redo()
        check("Redo joins them again", highlights.count == 1 && highlights.first?.color == "green")
        if let id = highlights.first?.id {
            step { view?.recolor(.highlight(id), to: "pink") }
            check("recolouring a highlight (and it becomes the colour used next)", highlights.first?.color == "pink"
                  && Preferences.highlightColorID == "pink")
            undo?.undo()
            check("Undo of the colour", highlights.first?.color == "green")
        }

        // Free notes.
        await scroll(to: 6, y: 792)
        let notePoint = windowPoint(CGPoint(x: 400, y: 600), on: 6)
        view?.addFreeNote(atView: view?.convert(notePoint, from: nil) ?? .zero)
        check("a free note opens its box", view?.noteEditor != nil && notes.count == 1)
        let textArea = view?.noteEditor?.textView.enclosingScrollView?.frame ?? .zero
        check("its text shows from the first letter (the text area has its size at once)", textArea.width > 200 && textArea.height > 30,
              "\(textArea)")
        type("Remember this")
        await pause(700)
        check("what's typed is saved half a second later", notes.first?.text == "Remember this", notes.first?.text ?? "nil")
        step { view?.finishNoteEditor(view?.noteEditor?.textView.string ?? "", save: true) }
        check("the note's icon is on its page", document?.page(at: 6)?.marks?.notes.count == 1)
        check("Undo's name: Add Note", undo?.undoActionName == "Add Note", undo?.undoActionName ?? "")
        undo?.undo()
        check("Undo removes the note", notes.isEmpty)
        undo?.redo()
        check("Redo brings it back, text and all", notes.first?.text == "Remember this")
        view?.addFreeNote(atView: view?.convert(windowPoint(CGPoint(x: 300, y: 300), on: 6), from: nil) ?? .zero)
        step { view?.finishNoteEditor("   ", save: true) }
        check("a free note left empty goes", notes.count == 1)

        // Pointing at notes: hover, click, drag.
        if let note = notes.first, let pageView = view {
            let iconCentre = windowPoint(CGPoint(x: note.iconRect.midX, y: note.iconRect.midY), on: 6)
            let viewPoint = pageView.convert(iconCentre, from: nil)
            check("the note's icon is found under the pointer", pageView.noteSpot(atView: viewPoint) == .note(note.id))
            pageView.pointerLocation = { iconCentre }
            pageView.noteHover(atView: viewPoint)
            await pause(UInt64(LinkPreviewLook.delay * 1000) + 250)
            check("resting on it shows the note", pageView.noteBubble?.isHidden == false && pageView.noteBubble?.text == "Remember this",
                  pageView.noteBubble?.text ?? "none")
            pageView.noteHover(atView: nil)
            check("moving away hides it", pageView.noteBubble?.isHidden != false)
            // Drag it 60pt right (in page points at the current zoom).
            let scale = pageView.scaleFactor
            pageView.mouseDown(with: mouse(.leftMouseDown, at: iconCentre))
            pageView.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: iconCentre.x + 30 * scale, y: iconCentre.y)))
            await pause(200)
            let drawsBeforeDrag = ThemedPage.drawCount
            pageView.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: iconCentre.x + 60 * scale, y: iconCentre.y)))
            await pause(200)
            check("while dragging, the page is drawn again where the icon moved", ThemedPage.drawCount > drawsBeforeDrag,
                  "\(drawsBeforeDrag) → \(ThemedPage.drawCount)")
            step { pageView.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: iconCentre.x + 60 * scale, y: iconCentre.y))) }
            let moved = notes.first
            check("dragging the icon moves the note", moved.map { abs($0.x - (note.x + 60)) < 1.5 && abs($0.y - note.y) < 1.5 } ?? false,
                  "\(note.x),\(note.y) → \(moved?.x ?? 0),\(moved?.y ?? 0)")
            check("Undo's name: Move Note", undo?.undoActionName == "Move Note", undo?.undoActionName ?? "")
            check("no note box opened by the drag", pageView.noteEditor == nil)
            if let moved {
                let click = windowPoint(CGPoint(x: moved.iconRect.midX, y: moved.iconRect.midY), on: 6)
                pageView.mouseDown(with: mouse(.leftMouseDown, at: click))
                pageView.mouseUp(with: mouse(.leftMouseUp, at: click))
                check("clicking the icon opens its box", pageView.noteEditor?.target == .note(moved.id))
                step { pageView.finishNoteEditor(pageView.noteEditor?.textView.string ?? "", save: true) }
            }
            pageView.pointerLocation = nil
        }

        // The pencil of the joined highlight opens its note.
        await scroll(to: 4, y: 792)
        if let highlight = highlights.first, let pencil = document?.page(at: 4)?.marks?.highlights.first?.pencil, let pageView = view {
            let point = windowPoint(CGPoint(x: pencil.midX, y: pencil.midY), on: 4)
            check("the pencil is found under the pointer", pageView.noteSpot(atView: pageView.convert(point, from: nil)) == .highlight(highlight.id))
            pageView.mouseDown(with: mouse(.leftMouseDown, at: point))
            pageView.mouseUp(with: mouse(.leftMouseUp, at: point))   // (a press could still become a drag)
            check("clicking the pencil opens the highlight's note", pageView.noteEditor?.target == .highlight(highlight.id)
                  && pageView.noteEditor?.textView.string == "First note")
            type("")
            step { pageView.finishNoteEditor("", save: true) }
            check("emptying a highlight's note removes the pencil, keeps the highlight", highlights.count == 1 && highlights.first?.note == nil
                  && document?.page(at: 4)?.marks?.highlights.first?.pencil == nil)
            undo?.undo()
            check("Undo puts the note back", highlights.first?.note == "First note", highlights.first?.note ?? "nil")

            // In note mode a pencil click opens its note and makes no free note.
            pageView.setCurrentSelection(nil, animate: false)
            reader.highlightOrToggleMarker()
            reader.marker.toggleNotes()
            let notesBefore = notes.count
            pageView.mouseDown(with: mouse(.leftMouseDown, at: point))
            step { pageView.mouseUp(with: mouse(.leftMouseUp, at: point)) }
            check("in note mode a pencil click opens its note and adds no free note", notes.count == notesBefore
                  && pageView.noteEditor?.target == .highlight(highlight.id), "\(notesBefore) → \(notes.count)")
            // A colour changed while the box is open stays when the note's edit is undone.
            step { pageView.recolor(.highlight(highlight.id), to: "purple") }
            type("Changed")
            step { pageView.finishNoteEditor("Changed", save: true) }
            undo?.undo()
            check("Undo of a note's edit puts back the words only (a colour changed meanwhile stays)",
                  highlights.first?.note == "First note" && highlights.first?.color == "purple",
                  "\(highlights.first?.note ?? "nil") / \(highlights.first?.color ?? "")")
            undo?.undo()
            check("the next Undo puts back the colour", highlights.first?.color == "green", highlights.first?.color ?? "")
            reader.marker.stop()

            // The pencil can be dragged anywhere on its page; a click (no move) still opens the note.
            if let pencilNow = document?.page(at: 4)?.marks?.highlights.first?.pencil {
                let from = windowPoint(CGPoint(x: pencilNow.midX, y: pencilNow.midY), on: 4)
                let scale = pageView.scaleFactor
                pageView.mouseDown(with: mouse(.leftMouseDown, at: from))
                pageView.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: from.x + 40 * scale, y: from.y)))
                pageView.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: from.x + 80 * scale, y: from.y)))
                step { pageView.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: from.x + 80 * scale, y: from.y))) }
                let placed = highlights.first?.pencil
                check("dragging the pencil moves it, and it stays there", placed.map { abs($0.x - (pencilNow.minX + 80)) < 1.5 && $0.page == 4 } ?? false
                      && document?.page(at: 4)?.marks?.highlights.first?.pencil.map { abs($0.minX - (pencilNow.minX + 80)) < 1.5 } == true,
                      "\(pencilNow.minX) → \(placed?.x ?? -1)")
                check("…without opening the note, as one undo step", pageView.noteEditor == nil && undo?.undoActionName == "Move Note")
                let at = windowPoint(CGPoint(x: (placed?.x ?? 0) + 5, y: (placed?.y ?? 0) + 5), on: 4)
                pageView.mouseDown(with: mouse(.leftMouseDown, at: at))
                pageView.mouseUp(with: mouse(.leftMouseUp, at: at))
                check("clicking the moved pencil opens the note", pageView.noteEditor?.target == .highlight(highlight.id))
                // Closed unchanged: no undo step (outside a group, as an empty one would sit on top of the list).
                pageView.finishNoteEditor(pageView.noteEditor?.textView.string ?? "", save: true)
                let undoName = undo?.undoActionName ?? ""
                undo?.undo()
                check("Undo puts the pencil back at the end of the line", highlights.first?.pencil == nil,
                      "undid \(undoName); pencil \(String(describing: highlights.first?.pencil)), \(highlights.count) highlights")
            } else {
                check("the joined highlight has a pencil to drag", false)
            }
        }

        // A note box open when its tab is switched away from: saved at once, as one undo step.
        if let reader = self.reader, let aIndex = reader.tabs.firstIndex(where: { $0.title == "a" }),
           let tocIndex = reader.tabs.firstIndex(where: { $0.title == "toc" }) {
            let aTab = reader.tabs[aIndex]
            await select("a")
            if let aView = aTab.pdfView {
                aView.addFreeNote(atView: NSPoint(x: aView.bounds.midX, y: aView.bounds.midY))
                type("Quick words")
            }
            step { reader.selectTab(at: tocIndex) }
            await pause(250)
            let aNotes = HighlightStore.shared.file(for: aTab.bookmarkKey)?.notes ?? []
            check("switching tabs with a note box open saves what's typed at once", aNotes.map(\.text) == ["Quick words"], "\(aNotes.map(\.text))")
            check("…as one undo step", undo?.undoActionName == "Add Note", undo?.undoActionName ?? "")
            check("…and the box is gone", aTab.pdfView?.noteEditor == nil)
            HighlightStore.shared.apply(HighlightChange(removedNotes: aNotes.map(\.id)), for: aTab.bookmarkKey)
            undo?.removeAllActions()
        }

        // ⇧⌘N with the pointer off the page: a note in the margin by the reading line, its box open.
        await scroll(to: 8, y: 700)
        if let pageView = view, let reading = pageView.readingLinesBelowTop.first {
            pageView.addFreeNoteAtReadingSpot()
            let made = notes.first { $0.page == reading.page }
            check("a note by the reading line, in the left margin, its box open", made != nil && (made?.x ?? 999) < 72
                  && pageView.noteEditor?.target == made.map { .note($0.id) }, "\(made.map { "\($0.x),\($0.y) p\($0.page + 1)" } ?? "none")")
            step { pageView.finishNoteEditor("", save: true) }
            check("left empty, it goes", !notes.contains { $0.page == reading.page })
        }

        // Right-click items.
        if let pageView = view, let rect = highlights.first?.rects.first?.rect {
            let onHighlight = windowPoint(CGPoint(x: rect.midX, y: rect.midY), on: 4)
            let items = pageView.highlightMenuItems(for: mouse(.rightMouseDown, at: onHighlight)).map(\.title)
            check("right-click on a highlight: note, copy, colours, remove", items.contains("Edit Note…") && items.contains("Copy Highlighted Text")
                  && items.contains("Remove Highlight") && items.count == 4, "\(items)")
            let plain = pageView.highlightMenuItems(for: mouse(.rightMouseDown, at: windowPoint(CGPoint(x: 300, y: 250), on: 4))).map(\.title)
            check("right-click on a plain spot: Add Note Here", plain == ["Add Note Here"], "\(plain)")
            selectLine(9, on: 4)
            let selected = pageView.highlightMenuItems(for: mouse(.rightMouseDown, at: windowPoint(CGPoint(x: 300, y: 250), on: 4))).map(\.title)
            check("right-click with text selected: Highlight, Add Note, colours", selected.prefix(2) == ["Highlight", "Add Note"], "\(selected)")
            pageView.setCurrentSelection(nil, animate: false)
        }

        // Marker mode.
        view?.setCurrentSelection(nil, animate: false)
        check("Edit menu item says Start Marker Mode with nothing selected", menuTitle() == "Start Marker Mode", menuTitle())
        reader.highlightOrToggleMarker()
        let palette = root?.markerPalette as? MarkerPaletteView
        check("⇧⌘H with nothing selected starts marker mode, and its palette shows", reader.marker.isOn && palette != nil
              && palette?.superview != nil)
        check("Edit menu item now says Stop Marker Mode", menuTitle() == "Stop Marker Mode", menuTitle())
        if let palette, let root, let pageView = view {
            let pageFrame = pageView.convert(pageView.bounds, to: root)
            check("the palette sits at the page's right edge", abs(palette.frame.maxX - (root.bounds.width - FindLook.margin)) < 20
                  && palette.frame.minX > pageFrame.midX, "\(palette.frame) in \(root.bounds)")
            check("halfway down the page", abs(palette.frame.midY - pageFrame.midY) < 2, "\(palette.frame.midY) vs \(pageFrame.midY)")
            let inUse = Preferences.highlightColors.firstIndex { $0.id == Preferences.highlightColorID }
            check("one swatch per colour, the one in use ringed", palette.swatchCount == 5 && palette.chosenIndex == inUse,
                  "\(palette.swatchCount) swatches, ringed \(palette.chosenIndex ?? -1), in use \(inUse ?? -1)")
            palette.choose(2)
            check("a swatch picks the colour", Preferences.highlightColorID == "blue" && palette.chosenIndex == 2)
            pageView.keyDown(with: key(21, "4"))
            check("key 4 picks the fourth", Preferences.highlightColorID == "pink" && palette.chosenIndex == 3)
            pageView.keyDown(with: key(28, "8"))
            check("a key past the colours does nothing", Preferences.highlightColorID == "pink")
            selectLine(7, on: 4)
            step { pageView.markerMouseUp(mouse(.leftMouseUp, at: windowPoint(CGPoint(x: 200, y: 584), on: 4))) }
            check("in marker mode a selection becomes a highlight when the button comes up",
                  highlights.contains { $0.text.hasPrefix("Line 7") && $0.color == "pink" }, "\(highlights.map(\.text))")
            palette.noteButton.performClick(nil)
            check("the pencil turns note mode on", reader.marker.notesOn && palette.noteButton.state == .on)
            selectLine(10, on: 4)
            step { pageView.markerMouseUp(mouse(.leftMouseUp, at: windowPoint(CGPoint(x: 200, y: 536), on: 4))) }
            check("in note mode a selection becomes a highlight with its note box open",
                  pageView.noteEditor.map { editor in highlights.contains { $0.id == editor.target.id && $0.text.hasPrefix("Line 10") } } ?? false)
            step { pageView.finishNoteEditor("A marked note", save: true) }
            let noteCount = notes.count
            let click = windowPoint(CGPoint(x: 450, y: 250), on: 4)
            pageView.pressPoint = click
            step { pageView.markerMouseUp(mouse(.leftMouseUp, at: click)) }
            check("in note mode a click waits: it may be a double-click's first", notes.count == noteCount && pageView.pendingNotePoint != nil)
            pageView.cancelPendingFreeNote()
            check("…a second press ends the wait: no note (a double-click selects a word)", notes.count == noteCount
                  && pageView.pendingNotePoint == nil)
            step { pageView.markerMouseUp(mouse(.leftMouseUp, at: click)); pageView.placePendingFreeNote() }
            check("in note mode a plain click puts a free note there", notes.count == noteCount + 1 && pageView.noteEditor != nil)
            step { pageView.finishNoteEditor("", save: true) }
            pageView.keyDown(with: key(53, "\u{1b}"))
            check("Esc ends note mode first", reader.marker.isOn && !reader.marker.notesOn)
            pageView.keyDown(with: key(53, "\u{1b}"))
            check("then marker mode, and the palette goes", !reader.marker.isOn && root.markerPalette == nil)
            reader.highlightOrToggleMarker()
            palette.closeButton.performClick(nil)
            check("× ends marker mode too", !reader.marker.isOn)
        }

        // The contents panel's Highlights side.
        Preferences.contentsShown = true
        Preferences.contentsShowsHighlights = true
        await pause(400)
        let list = root?.contentsPanel.highlightList
        check("the panel's switch shows Highlights", root?.contentsPanel.sideSwitch.selectedSegment == 2)
        let total = highlights.count + notes.count
        check("the list shows every highlight and note, in page order", list?.items.count == total
              && list?.items.map(\.page) == list?.items.map(\.page).sorted(), "\(list?.items.count ?? -1) of \(total)")
        await scroll(to: 1, y: 792)
        if let list, let row = list.items.firstIndex(where: { $0.page == 6 }) {
            tab?.history = NavigationHistory()
            list.go(to: row)
            await pause(150)
            check("clicking a row goes there; ⌘[ can come back", view?.readingPosition?.page == 6 && tab?.history.canGoBack == true,
                  "page \((view?.readingPosition?.page ?? -1) + 1)")
            check("the row at the reading line is selected", list.table.selectedRow == row)
            let before = list.items.count
            step { list.remove(row) }
            check("⌫ removes it", list.items.count == before - 1)
            undo?.undo()
            check("⌘Z brings it back", list.items.count == before)
        }
        // Hidden and shown again on the same tab, with Highlights still chosen: the list is back, not blank.
        Preferences.contentsShown = false
        await pause(200)
        Preferences.contentsShown = true
        await pause(300)
        check("the panel shown again on the same tab lists the highlights again", list?.isActive == true
              && list?.clearButton.isHidden == false && list?.items.count == total, "active \(list?.isActive ?? false)")
        Preferences.contentsShowsHighlights = false
        Preferences.contentsShown = false

        // ⌘; and Copy Highlights and Notes.
        reader.openContentsSearch()
        let listed = root?.overlay?.listed ?? []
        check("⌘; lists the highlights and notes after the bookmarks, before the contents",
              listed.contains { $0.kind == .highlight } && listed.contains { $0.kind == .note }
              && (listed.lastIndex { $0.kind == .highlight || $0.kind == .note } ?? 0) < (listed.firstIndex { $0.kind == .chapter } ?? 0))
        root?.overlay?.onDismiss?()
        if let tab, let text = reader.highlightsText(for: tab) {
            check("Copy Highlights and Notes: the title, chapters, highlighted text and notes",
                  text.hasPrefix("# toc\n") && text.contains("## Chapter 1") && text.contains("Line 7: the quick brown fox")
                  && text.contains("Note: A marked note") && text.contains("note: Remember this"), "\n" + text)
        } else {
            check("Copy Highlights and Notes has text", false)
        }

        // Read back from the file.
        let saved = file
        HighlightStore.shared.reload()
        check("everything is read back from the file", file == saved && HighlightStore.shared.hasRead)
        check("the file is this test app's own", HighlightStore.shared.fileURL.path.contains("local.lookup.test."), HighlightStore.shared.fileURL.path)

        // Clear All: highlights and notes, then bookmarks; each one undo step.
        if let tab {
            Preferences.contentsShown = true
            Preferences.contentsShowsHighlights = true
            await pause(300)
            let list = root?.contentsPanel.highlightList
            check("Clear All… shows under a list with something in it", list?.clearButton.isHidden == false)
            let before = highlights.count + notes.count
            step { reader.clearHighlights(of: tab) }
            await pause(100)
            check("Clear All Highlights and Notes deletes them all", highlights.isEmpty && notes.isEmpty
                  && (0..<(document?.pageCount ?? 0)).allSatisfy { document?.page(at: $0)?.marks == nil })
            check("…and the list's Clear All… goes with them", list?.clearButton.isHidden == true)
            check("…as one undo step", undo?.undoActionName == "Clear All Highlights and Notes", undo?.undoActionName ?? "")
            undo?.undo()
            check("Undo puts them all back", highlights.count + notes.count == before, "\(highlights.count + notes.count) of \(before)")
            await pause(200)
            // Several selected (⌘ / ⇧): ⌫ deletes them together, and the reading position leaves the selection alone.
            if let list, list.items.count >= 3 {
                list.table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
                list.updateCurrent()
                check("several rows can be selected, and following the page doesn't undo that", list.table.selectedRowIndexes == IndexSet([0, 2]))
                let count = list.items.count
                step { list.table.keyDown(with: key(51, "\u{7f}")) }
                await pause(100)
                check("⌫ deletes all the selected ones, as one undo step", list.items.count == count - 2
                      && undo?.undoActionName == "Delete Highlights and Notes", "\(count) → \(list.items.count), \(undo?.undoActionName ?? "")")
                check("…and leaves none of the others selected", list.table.selectedRowIndexes.count <= 1,
                      "\(Array(list.table.selectedRowIndexes))")
                undo?.undo()
                await pause(100)
                check("Undo puts them both back", list.items.count == count)
            }
            Preferences.contentsShowsHighlights = false
            Preferences.contentsShown = false
            BookmarkStore.shared.deleteAll(for: tab.bookmarkKey)
            await scroll(to: 2, y: 792)
            reader.addBookmarkHere()
            await scroll(to: 9, y: 792)
            reader.addBookmarkHere()
            check("(two bookmarks to clear)", tab.bookmarks.count == 2)
            step { reader.clearBookmarks(of: tab) }
            check("Clear All Bookmarks deletes them all, as one undo step", tab.bookmarks.isEmpty
                  && undo?.undoActionName == "Clear All Bookmarks", undo?.undoActionName ?? "")
            undo?.undo()
            check("Undo puts the bookmarks back", tab.bookmarks.count == 2)
            Preferences.contentsShown = true
            Preferences.contentsShowsBookmarks = true
            await pause(300)
            if let panel = root?.contentsPanel, panel.bookmarkTable.numberOfRows == 2 {
                panel.bookmarkTable.selectRowIndexes(IndexSet([0, 1]), byExtendingSelection: false)
                step { panel.bookmarkTable.keyDown(with: key(51, "\u{7f}")) }
                check("in the Bookmarks list too: ⌫ deletes all the selected ones, as one undo step", tab.bookmarks.isEmpty
                      && undo?.undoActionName == "Delete Bookmarks", undo?.undoActionName ?? "")
                undo?.undo()
                check("…and Undo puts them back", tab.bookmarks.count == 2)
            } else {
                check("the Bookmarks list shows the two bookmarks", false)
            }
            Preferences.contentsShowsBookmarks = false
            Preferences.contentsShown = false
            step { reader.clearBookmarks(of: tab) }
            check("cleared again", tab.bookmarks.isEmpty)
            let item = NSMenuItem(title: "", action: #selector(ReaderWindowController.clearAllBookmarks(_:)), keyEquivalent: "")
            check("with none, Clear All Bookmarks is greyed out", reader.validateMenuItem(item) == false)
        }

        // The marker palette's colours: right-click to change, name, add or remove.
        let paletteMenu = HighlightColorEditing.menu(for: "green", on: nil).items.map(\.title)
        check("a palette colour's right-click menu", paletteMenu == ["Change Colour…", "Name…", "", "Add a Colour", "Remove Colour…"],
              "\(paletteMenu)")
        HighlightColorEditing.rename("green", to: " Definitions ")
        check("naming a colour from the palette", Preferences.highlightColors[1].name == "Definitions")
        let newGreen = ThemeColor(hex: 0x66CC66)
        let greenOnes = highlights.filter { $0.color == "green" }.count
        HighlightColorEditing.recolor("green", to: newGreen)
        check("changing a colour changes it in place: its highlights keep it", Preferences.highlightColors[1].color == newGreen
              && highlights.filter { $0.color == "green" }.count == greenOnes && HighlightColors.current.color(for: "green") == newGreen)
        let added = HighlightColorEditing.addColor()
        check("adding a colour from the palette", added != nil && Preferences.highlightColors.count == 6)
        if let added { HighlightColorEditing.removeColor(added, asking: nil) }
        check("removing an unused one asks nothing", Preferences.highlightColors.count == 5)
        Preferences.highlightColors = HighlightColor.defaults

        // Settings ▸ Highlights ▸ Colours.
        let colorsView = HighlightColorsView()
        func field(_ tag: Int) -> NSTextField? {
            func find(_ view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable, field.tag == tag { return field }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            return find(colorsView)
        }
        if let name = field(1) {
            name.stringValue = "Question"
            colorsView.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: name))
        }
        check("Settings: naming a colour", Preferences.highlightColors[1].name == "Question")
        colorsView.addColor(nil)
        check("Settings: + adds a sixth, unnamed", Preferences.highlightColors.count == 6 && Preferences.highlightColors[5].name == nil)
        let remove = NSButton()
        remove.tag = 5
        colorsView.removeColor(remove)   // unused: no question
        check("Settings: − removes it", Preferences.highlightColors.count == 5 && Preferences.highlightColors[1].name == "Question")
        Preferences.highlightColors = HighlightColor.defaults

        // A colour removed: its highlights take the first.
        let pinkOnes = highlights.filter { $0.color == "pink" }.count
        if pinkOnes > 0 {
            HighlightStore.shared.replaceColor("pink", with: "yellow")
            Preferences.highlightColors = Preferences.highlightColors.filter { $0.id != "pink" }
            check("a removed colour's highlights take the first colour", highlights.allSatisfy { $0.color != "pink" })
            Preferences.highlightColors = HighlightColor.defaults
        }
        Preferences.highlightColorID = "yellow"
        undo?.groupsByEvent = true   // real events from here on
        if !QuietMode.isOn { await focusChecks() } else {
            skips += 1; print("SKIP  a real drag selection in marker mode: needs focus (posted mouse events reach only a key window)")
        }
        print("RESULT \(passes) passed, \(failures) failed, \(skips) skipped"); fflush(stdout)
    }

    /// Focus runs: real (posted) mouse events. In marker mode, dragging across a line selects it as PDFKit does, and
    /// letting go makes it a highlight: this checks the release reaches the page view after a drag selection.
    func focusChecks() async {
        guard let reader, let window = reader.window else { return }
        for _ in 0..<20 where !(NSApp.isActive && window.isKeyWindow) {
            NSApp.activate(); window.makeKeyAndOrderFront(nil); await pause(100)
        }
        guard NSApp.isActive, window.isKeyWindow else { skips += 1; print("SKIP  focus checks: couldn't get focus"); return }
        await scroll(to: 4, y: 792)
        view?.setCurrentSelection(nil, animate: false)
        if !reader.marker.isOn { reader.highlightOrToggleMarker() }
        // "Line 12: …" sits on y = 504 (11pt), from x = 72.
        let start = windowPoint(CGPoint(x: 73, y: 507), on: 4), end = windowPoint(CGPoint(x: 310, y: 507), on: 4)
        let points: [(NSEvent.EventType, NSPoint)] = [(.leftMouseDown, start), (.leftMouseDragged, NSPoint(x: (start.x + end.x) / 2, y: start.y)),
                                                      (.leftMouseDragged, end), (.leftMouseUp, end)]
        for (type, point) in points {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                               pressure: type == .leftMouseUp ? 0 : 1)!, atStart: false)
            await pause(60)
        }
        await pause(400)
        check("focus: in marker mode a real drag selection becomes a highlight on release",
              highlights.contains { $0.text.hasPrefix("Line 12") }, "\(highlights.map(\.text))")
        reader.marker.stop()
    }

    /// The Edit menu's highlight item's title, as validation leaves it.
    func menuTitle() -> String {
        guard let reader else { return "" }
        let item = NSMenuItem(title: "Highlight", action: #selector(ReaderWindowController.highlightOrMark(_:)), keyEquivalent: "")
        _ = reader.validateMenuItem(item)
        return item.title
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = HighlightsHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
