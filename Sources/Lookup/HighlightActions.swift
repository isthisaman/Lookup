import AppKit
import PDFKit

// Making highlights and notes, on the page view and the window: ⇧⌘H highlights the selection (or, with nothing
// selected, starts / stops marker mode, with its palette at the page's right edge); ⇧⌘N adds a note (to a selection,
// as a highlight with a note; with nothing selected, a free note at the pointer); clicks on note icons and pencils;
// the right-click menu's items; keys 1–8 and Esc in marker mode; Undo; Copy Highlights and Notes.

// MARK: - Marker mode

/// A window's marker mode: while it's on, every selection becomes a highlight; in note mode, with its note box open,
/// and a plain click on the page puts a free note there.
@MainActor
final class MarkerMode {
    private(set) var isOn = false
    private(set) var notesOn = false
    var onChange: (() -> Void)?

    func start() {
        guard !isOn else { return }
        isOn = true
        notesOn = false
        onChange?()
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        notesOn = false
        onChange?()
    }

    func toggleNotes() {
        guard isOn else { return }
        notesOn.toggle()
        onChange?()
    }

    /// Esc: note mode off first, then marker mode.
    func escape() {
        if notesOn { toggleNotes() } else { stop() }
    }

    /// Keys 1–8: the colour at that place in the list. False if there's no such colour.
    @discardableResult
    func choose(_ index: Int) -> Bool {
        let colors = Preferences.highlightColors
        guard colors.indices.contains(index) else { return false }
        if Preferences.highlightColorID != colors[index].id { Preferences.highlightColorID = colors[index].id }
        return true
    }
}

// MARK: - Making a highlight from text

@MainActor
enum HighlightMaker {
    /// Whether the selection has any text that isn't just spaces.
    static func hasText(_ selection: PDFSelection?) -> Bool {
        guard let selection else { return false }
        return CleanText.hasText(selection)
    }

    /// A highlight of `selection`: its pieces of the pages' text, one rect per line, its cleaned text.
    static func highlight(of selection: PDFSelection, in document: PDFDocument, color: String) -> Highlight? {
        var pieces: [TextPiece] = []
        for page in selection.pages {
            let index = document.index(for: page)
            guard index != NSNotFound else { continue }
            for i in 0..<selection.numberOfTextRanges(on: page) {
                let range = selection.range(at: i, on: page)
                if range.location != NSNotFound, range.length > 0 {
                    pieces.append(TextPiece(page: index, location: range.location, length: range.length))
                }
            }
        }
        let rects = lineRects(of: selection, in: document)
        guard !pieces.isEmpty, !rects.isEmpty else { return nil }
        let text = CleanText.text(of: selection) ?? CleanText.laidOutText(of: selection) ?? ""
        return Highlight(color: color, pieces: HighlightLogic.union(pieces), rects: rects, text: text)
    }

    /// The same, from pieces (highlights being joined).
    static func highlight(of pieces: [TextPiece], in document: PDFDocument, color: String) -> Highlight? {
        let selection = PDFSelection(document: document)
        for piece in pieces {
            guard let page = document.page(at: piece.page), let part = page.selection(for: piece.range) else { continue }
            selection.add(part)
        }
        return highlight(of: selection, in: document, color: color)
    }

    /// One rect per line of the selection, in page space. A line with no bounds is skipped before PDFKit is asked
    /// anything more about it (asking crashes inside PDFKit on some pages, as Copy found).
    static func lineRects(of selection: PDFSelection, in document: PDFDocument) -> [PageRect] {
        var rects: [PageRect] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard !bounds.isNull, !bounds.isInfinite, bounds.width > 0.5, bounds.height > 0.5 else { continue }
                let index = document.index(for: page)
                guard index != NSNotFound else { continue }
                rects.append(PageRect(page: index, bounds))
            }
        }
        return rects
    }
}

// MARK: - Undo

/// Undo and Redo of highlight changes: each applies the change kept for it and registers its opposite.
@MainActor
final class HighlightUndoTarget: NSObject {
    static let shared = HighlightUndoTarget()

    final class Record: NSObject {
        let change: HighlightChange
        let key: BookmarkKey
        let name: String
        /// The undo list it's on: Undo's opposite (Redo) goes on the same one.
        weak var undoManager: UndoManager?
        init(change: HighlightChange, key: BookmarkKey, name: String, undoManager: UndoManager) {
            self.change = change
            self.key = key
            self.name = name
            self.undoManager = undoManager
        }
    }

    func register(_ change: HighlightChange, key: BookmarkKey, name: String, in undoManager: UndoManager?) {
        guard !change.isEmpty, let undoManager else { return }
        let record = Record(change: change, key: key, name: name, undoManager: undoManager)
        undoManager.registerUndo(withTarget: self, selector: #selector(undoOrRedo(_:)), object: record)
        undoManager.setActionName(name)
    }

    @objc private func undoOrRedo(_ record: Record) {
        let opposite = HighlightStore.shared.apply(record.change, for: record.key)
        register(opposite, key: record.key, name: record.name, in: record.undoManager)
    }
}

/// What a click or right-click is aimed at, kept by a menu item.
final class NoteTargetBox: NSObject {
    let target: NoteTarget
    init(_ target: NoteTarget) { self.target = target }
}

/// Dragging a free note's icon or a highlight's pencil: what, on which page, where the press was (view coordinates)
/// and where the mark's corner nearest the page's origin started and is now (page space).
struct NoteDrag {
    let target: NoteTarget
    let page: Int
    let start: NSPoint
    let origin: CGPoint
    var current: CGPoint?
    var moved = false

    var size: CGFloat { target.isHighlight ? PageMarks.pencilSize : PageNote.iconSize }
}

/// A note box's session: what it edits and how it was, for Undo.
struct NoteSession {
    let target: NoteTarget
    let key: BookmarkKey
    let highlight: Highlight?
    let note: PageNote?
    let isNew: Bool
}

extension PageMarks {
    /// The same marks with one note's icon, or one highlight's pencil, at `rect` (while it's being dragged).
    func moving(_ target: NoteTarget, to rect: CGRect) -> PageMarks {
        switch target {
        case .note(let id):
            return PageMarks(highlights: highlights, notes: notes.map { $0.id == id ? Icon(id: $0.id, color: $0.color, rect: rect) : $0 })
        case .highlight(let id):
            return PageMarks(highlights: highlights.map { $0.id == id ? Mark(id: $0.id, color: $0.color, rects: $0.rects, pencil: rect) : $0 },
                             notes: notes)
        }
    }
}

// MARK: - The page view's side

extension ReaderView {
    /// What finds this PDF's highlights; also makes sure its pages show them.
    func highlightKeyAttaching() -> BookmarkKey? {
        guard let document, let url = document.structure.documentURL else { return nil }
        HighlightStore.shared.attach(document, url: url)
        return HighlightStore.shared.key(for: document)
    }

    var annotatedFile: AnnotatedFile? { highlightKeyAttaching().flatMap { HighlightStore.shared.file(for: $0) } }

    /// The PDF's highlights or notes changed (or the colours): draw the pages again; a shown note or note box whose
    /// highlight or note is gone goes.
    func highlightsChanged() {
        needsDisplay = true
        if let target = hoveredNote, noteContent(for: target) == nil { endNoteHover() }
        if let editor = noteEditor, noteContent(for: editor.target) == nil { finishNoteEditor(editor.textView.string, save: false) }
    }

    /// The view is leaving its window (its tab closed, unloaded, moved or switched away from) or its PDF is changing:
    /// a note box saves and closes first, while the PDF and the window (for Undo) are still there; a shown note goes.
    func endNotesBeforeLeaving() {
        endNoteHover()
        if let editor = noteEditor { finishNoteEditor(editor.textView.string, save: true) }
    }

    /// Applies a change; with a name, ⌘Z can undo it.
    func applyHighlightChange(_ change: HighlightChange, name: String?) {
        guard let key = highlightKeyAttaching() else { return }
        let undo = HighlightStore.shared.apply(change, for: key)
        if let name { HighlightUndoTarget.shared.register(undo, key: key, name: name, in: window?.undoManager) }
    }

    // MARK: Pointing

    /// The page under `point` (view coordinates), the point on it, and its marks.
    func marksHit(atView point: NSPoint) -> (page: PDFPage, index: Int, at: CGPoint, marks: PageMarks)? {
        guard let document, let page = page(for: point, nearest: false), let marks = page.marks else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        return (page, index, convert(point, to: page), marks)
    }

    /// A note icon or a highlight's pencil under `point` (view coordinates), when nothing covers the page there.
    func noteSpot(atView point: NSPoint) -> NoteTarget? {
        guard bounds.contains(point), isPointerOnPage(convert(point, to: nil)), let hit = marksHit(atView: point) else { return nil }
        if let icon = hit.marks.note(at: hit.at) { return .note(icon.id) }
        if let mark = hit.marks.pencil(at: hit.at) { return .highlight(mark.id) }
        return nil
    }

    /// The highlight under `point` (view coordinates), its pencil included.
    func highlightID(atView point: NSPoint) -> String? {
        guard let hit = marksHit(atView: point) else { return nil }
        return (hit.marks.pencil(at: hit.at) ?? hit.marks.highlight(at: hit.at))?.id
    }

    /// A note's text and where it belongs (page, page-space rect); nil if it's gone. A highlight's is its last line
    /// with the pencil, or (when that's out of view: a highlight taller than the window) its last line in view.
    func noteContent(for target: NoteTarget, in file: AnnotatedFile? = nil) -> (text: String, page: Int, rect: CGRect)? {
        guard let file = file ?? annotatedFile, let document else { return nil }
        switch target {
        case .highlight(let id):
            guard let highlight = file.highlights.first(where: { $0.id == id }), let last = highlight.lastLine else { return nil }
            if highlight.pencil != nil, let place = highlight.pencilPlace(rotation: { document.page(at: $0)?.rotation ?? 0 }) {
                return (highlight.note ?? "", place.page, place.rect)   // dragged somewhere: the box goes by it
            }
            func inView(_ line: PageRect) -> Bool {
                guard let page = document.page(at: line.page) else { return false }
                return bounds.intersects(convert(line.rect, from: page))
            }
            let line = inView(last) ? last : highlight.rects.last(where: inView) ?? last
            let rotation = document.page(at: line.page)?.rotation ?? 0
            let rect = line == last ? line.rect.union(PageMarks.pencilRect(after: line.rect, rotation: rotation)) : line.rect
            return (highlight.note ?? "", line.page, rect)
        case .note(let id):
            guard let note = file.notes.first(where: { $0.id == id }) else { return nil }
            return (note.text, note.page, note.iconRect)
        }
    }

    // MARK: Making highlights and notes

    /// Highlights the selection in `color` (default: the one used last), joining any highlights it overlaps (their
    /// notes kept), and clears it. With `openingNote`, its note box opens. False if nothing's selected.
    @discardableResult
    func highlightSelection(color: String? = nil, openingNote: Bool = false) -> Bool {
        guard let selection = currentSelection, HighlightMaker.hasText(selection), let document else { return false }
        if let editor = noteEditor { finishNoteEditor(editor.textView.string, save: true) }   // its words first, joins keep them
        guard var made = HighlightMaker.highlight(of: selection, in: document, color: color ?? Preferences.highlightColorID),
              let key = highlightKeyAttaching() else { return false }
        let overlapping = (HighlightStore.shared.file(for: key)?.highlights ?? []).filter { HighlightLogic.overlaps($0.pieces, made.pieces) }
        if !overlapping.isEmpty {
            let pieces = HighlightLogic.union(overlapping.flatMap(\.pieces) + made.pieces)
            if let joined = HighlightMaker.highlight(of: pieces, in: document, color: made.color) { made = joined }
            made.note = HighlightLogic.joinNotes(overlapping.map(\.note))   // (its pencil starts at its new end)
            made.created = overlapping.map(\.created).min() ?? made.created
        }
        applyHighlightChange(HighlightChange(highlights: [made], removedHighlights: overlapping.map(\.id)), name: "Highlight")
        clearSelection()
        if openingNote { openNoteEditor(for: .highlight(made.id)) }
        return true
    }

    /// Puts a free note at `point` (view coordinates) and opens its box. Left empty, it goes again.
    @discardableResult
    func addFreeNote(atView point: NSPoint) -> Bool {
        guard let document, let page = page(for: point, nearest: true) else { return false }
        let index = document.index(for: page)
        guard index != NSNotFound else { return false }
        let at = convert(point, to: page)
        let origin = clampedNoteOrigin(CGPoint(x: at.x - PageNote.iconSize / 2, y: at.y + PageNote.iconSize / 2), on: page)
        let note = PageNote(color: Preferences.highlightColorID, page: index, x: Double(origin.x), y: Double(origin.y))
        applyHighlightChange(HighlightChange(notes: [note]), name: nil)   // Undo is registered when its box closes
        openNoteEditor(for: .note(note.id), isNew: true)
        return true
    }

    /// A free note in the page's left margin (as shown, turned or not) by the reading line (⇧⌘N with the pointer off
    /// the page).
    @discardableResult
    func addFreeNoteAtReadingSpot() -> Bool {
        guard let line = readingLinesBelowTop.first, let page = document?.page(at: line.page) else { return false }
        let shownPage = convert(page.bounds(for: displayBox), from: page)
        let reading = convert(NSPoint(x: CGFloat(line.x), y: CGFloat(line.y)), from: page)
        let iconSide = PageNote.iconSize * scaleFactor
        let below = isFlipped ? reading.y + iconSide : reading.y - iconSide
        return addFreeNote(atView: NSPoint(x: shownPage.minX + 12 * scaleFactor + iconSide / 2, y: below))
    }

    /// Keeps a note's icon on its page.
    func clampedNoteOrigin(_ origin: CGPoint, on page: PDFPage) -> CGPoint {
        let box = page.bounds(for: displayBox), size = PageNote.iconSize
        return CGPoint(x: min(max(origin.x, box.minX), box.maxX - size), y: min(max(origin.y, box.minY + size), box.maxY))
    }

    /// Whether a note box is open for a note made just now (its adding becomes undoable only when the box closes).
    private func isEditingNew(_ target: NoteTarget) -> Bool { editorSession.map { $0.target == target && $0.isNew } ?? false }

    func recolor(_ target: NoteTarget, to color: String) {
        guard let file = annotatedFile else { return }
        if Preferences.highlightColorID != color { Preferences.highlightColorID = color }
        // A note being made: no undo step of its own (it's in the one its box will register).
        let name: String? = isEditingNew(target) ? nil : "Change Colour"
        switch target {
        case .highlight(let id):
            guard var highlight = file.highlights.first(where: { $0.id == id }), highlight.color != color else { return }
            highlight.color = color
            highlight.modified = Date()
            applyHighlightChange(HighlightChange(highlights: [highlight]), name: name)
        case .note(let id):
            guard var note = file.notes.first(where: { $0.id == id }), note.color != color else { return }
            note.color = color
            note.modified = Date()
            applyHighlightChange(HighlightChange(notes: [note]), name: name)
        }
    }

    func remove(_ target: NoteTarget) {
        let new = isEditingNew(target)
        if let editor = noteEditor, editor.target == target {
            // From a right-click menu, the keys are still in the box: back to the page with them.
            finishNoteEditor(editor.textView.string, save: false, refocus: window?.firstResponder === editor.textView)
        }
        switch target {
        case .highlight(let id): applyHighlightChange(HighlightChange(removedHighlights: [id]), name: "Remove Highlight")
        case .note(let id): applyHighlightChange(HighlightChange(removedNotes: [id]), name: new ? nil : "Delete Note")
        }
    }

    // MARK: The note box

    /// Opens the note box for a highlight or a free note, beside it.
    func openNoteEditor(for target: NoteTarget, isNew: Bool = false) {
        if let editor = noteEditor { finishNoteEditor(editor.textView.string, save: true) }
        endNoteHover()
        endLinkPreview()
        guard let key = highlightKeyAttaching(), let file = HighlightStore.shared.file(for: key),
              let content = noteContent(for: target, in: file) else { return }
        let highlight = file.highlights.first { $0.id == target.id }
        let note = file.notes.first { $0.id == target.id }
        editorSession = NoteSession(target: target, key: key, highlight: highlight, note: note, isNew: isNew)
        let editor = NoteEditorView(target: target, text: content.text, anchor: (content.page, content.rect))
        editor.onChange = { [weak self] _ in self?.noteTyped() }
        editor.onResize = { [weak self] in self?.placeNoteEditor() }
        editor.onClose = { [weak self, weak editor] text, refocus in
            guard let self, let editor, editor === self.noteEditor else { return }
            self.finishNoteEditor(text, save: true, refocus: refocus)
        }
        noteEditor = editor
        addSubview(editor)
        placeNoteEditor(closingIfAway: false)
        editor.focus()
    }

    /// Saves what's typed half a second after the last key (and when the box closes).
    private func noteTyped() {
        placeNoteEditor()   // it grows with the text
        noteSaveTimer?.invalidate()
        noteSaveTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let editor = self.noteEditor, let session = self.editorSession else { return }
                self.saveNoteText(editor.textView.string, session: session)
            }
        }
    }

    /// Writes the box's text into its highlight or note (no undo step: that's registered when the box closes). Goes
    /// through the session's key, so it works while the view is leaving its window or PDF.
    private func saveNoteText(_ text: String, session: NoteSession) {
        guard let file = HighlightStore.shared.file(for: session.key) else { return }
        switch session.target {
        case .highlight(let id):
            guard var highlight = file.highlights.first(where: { $0.id == id }) else { return }
            let note = HighlightLogic.cleanNote(text)
            guard highlight.note != note else { return }
            highlight.note = note
            highlight.modified = Date()
            HighlightStore.shared.apply(HighlightChange(highlights: [highlight]), for: session.key)
        case .note(let id):
            guard var note = file.notes.first(where: { $0.id == id }), note.text != text else { return }
            note.text = text
            note.modified = Date()
            HighlightStore.shared.apply(HighlightChange(notes: [note]), for: session.key)
        }
    }

    /// Closes the note box. With `save`, what's typed is kept (a free note left empty goes), and ⌘Z can undo the
    /// whole edit at once: it puts back the note's words only, so a colour changed meanwhile stays. With `refocus`
    /// (Esc), the keys go back to the page; otherwise they're already going somewhere (a click elsewhere, a tab or
    /// half switch), and taking them back here would undo that.
    func finishNoteEditor(_ text: String, save: Bool, refocus: Bool = false) {
        noteSaveTimer?.invalidate()
        noteSaveTimer = nil
        guard let editor = noteEditor else { return }
        let session = editorSession
        noteEditor = nil
        editorSession = nil
        editor.close()
        if refocus { window?.makeFirstResponder(self) }
        editor.removeFromSuperview()
        guard save, let session else { return }
        saveNoteText(text, session: session)
        let undoManager = window?.undoManager
        let file = HighlightStore.shared.file(for: session.key)
        switch session.target {
        case .highlight(let id):
            if let before = session.highlight, HighlightLogic.cleanNote(before.note) != HighlightLogic.cleanNote(text),
               var now = file?.highlights.first(where: { $0.id == id }) {
                now.note = before.note
                HighlightUndoTarget.shared.register(HighlightChange(highlights: [now]), key: session.key, name: "Edit Note", in: undoManager)
            }
        case .note(let id):
            if HighlightLogic.cleanNote(text) == nil {
                // An empty free note goes; one that had words can come back with ⌘Z.
                HighlightStore.shared.apply(HighlightChange(removedNotes: [id]), for: session.key)
                if !session.isNew, let before = session.note, HighlightLogic.cleanNote(before.text) != nil {
                    HighlightUndoTarget.shared.register(HighlightChange(notes: [before]), key: session.key, name: "Delete Note", in: undoManager)
                }
            } else if session.isNew {
                HighlightUndoTarget.shared.register(HighlightChange(removedNotes: [id]), key: session.key, name: "Add Note", in: undoManager)
            } else if let before = session.note, before.text != text, var now = file?.notes.first(where: { $0.id == id }) {
                now.text = before.text
                HighlightUndoTarget.shared.register(HighlightChange(notes: [now]), key: session.key, name: "Edit Note", in: undoManager)
            }
        }
    }

    /// Puts the note box beside what it belongs to (below if there's room), inside the view. Once open, scrolling
    /// what it belongs to out of view saves and closes it.
    func placeNoteEditor(closingIfAway: Bool = true) {
        guard let editor = noteEditor, let page = document?.page(at: editor.anchor.page) else { return }
        let anchor = convert(editor.anchor.rect, from: page)
        if closingIfAway, !bounds.insetBy(dx: -40, dy: -40).intersects(anchor) {
            // Scrolled away: the keys, still in the box, go back to the page.
            finishNoteEditor(editor.textView.string, save: true, refocus: window?.firstResponder === editor.textView)
            return
        }
        let size = NSSize(width: NoteLook.editorWidth, height: editor.fittingHeight)
        editor.frame = placed(size, beside: anchor, below: true)
    }

    /// A frame of `size` beside `anchor` (view coordinates): below or above it as asked when there's room, else the
    /// other side; kept inside the view.
    func placed(_ size: NSSize, beside anchor: NSRect, below: Bool) -> NSRect {
        // Worked out with y going down, then turned back for a view that isn't flipped.
        let height = bounds.height, margin: CGFloat = 4
        let top = isFlipped ? anchor.minY : height - anchor.maxY
        let bottom = isFlipped ? anchor.maxY : height - anchor.minY
        let under = bottom + NoteLook.gap, over = top - NoteLook.gap - size.height
        let fitsUnder = under + size.height <= height - margin, fitsOver = over >= margin
        var y = below ? (fitsUnder || !fitsOver ? under : over) : (fitsOver || !fitsUnder ? over : under)
        y = min(max(margin, y), max(margin, height - size.height - margin))
        let x = min(max(margin, anchor.minX), max(margin, bounds.width - size.width - margin - 12))
        return NSRect(x: x, y: isFlipped ? y : height - y - size.height, width: size.width, height: size.height)
    }

    // MARK: A note shown while the pointer rests on it

    /// The pointer moved to `point` (view coordinates; nil: off the page): resting on a note icon or a pencil shows
    /// the note after the link preview's wait. Returns whether the pointer is on one (it shows a pointing hand).
    @discardableResult
    func noteHover(atView point: NSPoint?) -> Bool {
        let spot = point.flatMap { noteEditor == nil ? noteSpot(atView: $0) : nil }
        guard spot != hoveredNote else { return spot != nil }
        endNoteHover()
        guard let spot else { return false }
        hoveredNote = spot
        noteHoverTimer = Timer.scheduledTimer(withTimeInterval: LinkPreviewLook.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showNoteBubble() }
        }
        return true
    }

    func showNoteBubble() {
        noteHoverTimer = nil
        guard let target = hoveredNote, let window, let content = noteContent(for: target),
              let page = document?.page(at: content.page) else { return }
        let windowPoint = pointerLocation?() ?? window.mouseLocationOutsideOfEventStream
        guard noteSpot(atView: convert(windowPoint, from: nil)) == target else { endNoteHover(); return }
        let text = HighlightLogic.cleanNote(content.text) ?? "Empty note"
        let bubble = noteBubble ?? NoteBubbleView()
        noteBubble = bubble
        let size = bubble.show(text, for: target, maxWidth: bounds.width - 16)
        bubble.frame = placed(size, beside: convert(content.rect, from: page), below: false)
        bubble.isHidden = false
        if bubble.superview !== self { addSubview(bubble) }
    }

    func endNoteHover() {
        noteHoverTimer?.invalidate()
        noteHoverTimer = nil
        hoveredNote = nil
        noteBubble?.isHidden = true
        noteBubble?.clear()
    }

    // MARK: Mouse

    /// Before PDFKit sees a press: a note box elsewhere closes; a press on a note icon or a highlight's pencil starts
    /// moving it, or, let go without moving, opens its note. The whole click stays away from PDFKit and marker mode.
    /// True when the press is handled here.
    func highlightMouseDown(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        pressPoint = event.locationInWindow
        endNoteHover()
        if let editor = noteEditor, !editor.frame.contains(point) { finishNoteEditor(editor.textView.string, save: true) }
        guard let hit = marksHit(atView: point) else { return false }
        if let icon = hit.marks.note(at: hit.at) {
            noteDrag = NoteDrag(target: .note(icon.id), page: hit.index, start: point, origin: icon.rect.origin)
            return true
        }
        if let mark = hit.marks.pencil(at: hit.at), let pencil = mark.pencil {
            noteDrag = NoteDrag(target: .highlight(mark.id), page: hit.index, start: point, origin: pencil.origin)
            return true
        }
        return false
    }

    func highlightMouseDragged(_ event: NSEvent) -> Bool {
        guard var drag = noteDrag else { return false }
        let point = convert(event.locationInWindow, from: nil)
        guard drag.moved || hypot(point.x - drag.start.x, point.y - drag.start.y) >= 3,
              let page = document?.page(at: drag.page) else { return true }
        let now = convert(point, to: page), start = convert(drag.start, to: page)
        let size = drag.size, box = page.bounds(for: displayBox)
        let origin = CGPoint(x: min(max(drag.origin.x + now.x - start.x, box.minX), box.maxX - size),
                             y: min(max(drag.origin.y + now.y - start.y, box.minY), box.maxY - size))   // kept on its page
        let old = drag.current ?? drag.origin
        drag.moved = true
        drag.current = origin
        noteDrag = drag
        // Shown there at once (only the part of the page it left and the part it moved to is drawn again); the file
        // is written on release.
        if let marks = page.marks {
            let rect = CGRect(origin: origin, size: CGSize(width: size, height: size))
            page.marks = marks.moving(drag.target, to: rect)
            let changed = CGRect(origin: old, size: CGSize(width: size, height: size)).union(rect)
            setNeedsDisplay(convert(changed, from: page).insetBy(dx: -4, dy: -4))
        }
        return true
    }

    func highlightMouseUp(_ event: NSEvent) -> Bool {
        guard let drag = noteDrag else { return false }
        noteDrag = nil
        guard drag.moved else {
            openNoteEditor(for: drag.target)   // a click: its note
            return true
        }
        let file = annotatedFile
        var change = HighlightChange()
        if let origin = drag.current {
            switch drag.target {
            case .note(let id):
                if var note = file?.notes.first(where: { $0.id == id }) {
                    note.x = Double(origin.x)
                    note.y = Double(origin.y + PageNote.iconSize)
                    note.modified = Date()
                    change.notes = [note]
                }
            case .highlight(let id):
                if var highlight = file?.highlights.first(where: { $0.id == id }) {
                    highlight.pencil = PagePoint(page: drag.page, x: Double(origin.x), y: Double(origin.y))
                    highlight.modified = Date()
                    change.highlights = [highlight]
                }
            }
        }
        if change.isEmpty, let document, let key = highlightKeyAttaching() {
            HighlightMarks.show(HighlightStore.shared.file(for: key), on: document)   // gone meanwhile: as saved
        } else {
            applyHighlightChange(change, name: "Move Note")
            // The drag already showed it there in this view; every other view of this PDF (the other half of a split,
            // another window) draws it there now.
            if let document { HighlightMarks.redraw(document) }
        }
        return true
    }

    /// After PDFKit handled a release, in marker mode: a selection becomes a highlight (its note box open in note
    /// mode); in note mode, a plain click (not on a link) puts a free note there.
    func markerMouseUp(_ event: NSEvent) {
        guard let marker, marker.isOn else { return }
        if highlightSelection(openingNote: marker.notesOn) { return }
        guard marker.notesOn, let press = pressPoint, event.clickCount < 2,
              hypot(event.locationInWindow.x - press.x, event.locationInWindow.y - press.y) <= 3,
              !isLinkInsidePDF(at: event) else { return }
        // Not at once: this may be the first click of a double-click, which selects a word instead.
        pendingNotePoint = convert(event.locationInWindow, from: nil)
        perform(#selector(placePendingFreeNote), with: nil, afterDelay: NSEvent.doubleClickInterval)
    }

    /// The free note a plain click in note mode asked for, now that no second click came (checks call it at once).
    @objc func placePendingFreeNote() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(placePendingFreeNote), object: nil)
        guard let point = pendingNotePoint else { return }
        pendingNotePoint = nil
        guard marker?.notesOn == true, window != nil else { return }
        addFreeNote(atView: point)
    }

    func cancelPendingFreeNote() {
        guard pendingNotePoint != nil else { return }
        pendingNotePoint = nil
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(placePendingFreeNote), object: nil)
    }

    /// Marker mode's keys: 1–8 pick a colour, Esc ends note mode, then marker mode. True if the key was used.
    func highlightKeyDown(_ event: NSEvent) -> Bool {
        guard let marker, marker.isOn,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if event.keyCode == 53 { marker.escape(); return true }   // Esc
        if let key = event.charactersIgnoringModifiers, key.count == 1, let number = Int(key), (1...8).contains(number) {
            return marker.choose(number - 1)
        }
        return false
    }

    // MARK: Right-click menu

    /// The items for what was right-clicked: a note icon, a highlight, a selection, or a plain spot on the page.
    func highlightMenuItems(for event: NSEvent) -> [NSMenuItem] {
        let point = convert(event.locationInWindow, from: nil)
        menuPoint = point
        let colors = Preferences.highlightColors
        func item(_ title: String, _ action: Selector, _ target: NoteTarget? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = target.map(NoteTargetBox.init)
            return item
        }
        func swatches(chosen: String?, choose: @escaping (String) -> Void) -> NSMenuItem {
            let item = NSMenuItem()
            item.view = SwatchRowView(colors: colors, chosen: chosen, choose: choose)
            return item
        }
        if let hit = marksHit(atView: point), let icon = hit.marks.note(at: hit.at) {
            let target = NoteTarget.note(icon.id)
            return [item("Edit Note…", #selector(editNoteFromMenu(_:)), target),
                    swatches(chosen: icon.color) { [weak self] in self?.recolor(target, to: $0) },
                    item("Delete Note", #selector(removeFromMenu(_:)), target)]
        }
        if let id = highlightID(atView: point), let highlight = annotatedFile?.highlights.first(where: { $0.id == id }) {
            let target = NoteTarget.highlight(id)
            return [item(highlight.hasNote ? "Edit Note…" : "Add Note…", #selector(editNoteFromMenu(_:)), target),
                    item("Copy Highlighted Text", #selector(copyHighlightFromMenu(_:)), target),
                    swatches(chosen: highlight.color) { [weak self] in self?.recolor(target, to: $0) },
                    item("Remove Highlight", #selector(removeFromMenu(_:)), target)]
        }
        if HighlightMaker.hasText(currentSelection) {
            return [item("Highlight", #selector(highlightFromMenu(_:))),
                    item("Add Note", #selector(addNoteToSelectionFromMenu(_:))),
                    swatches(chosen: Preferences.highlightColorID) { [weak self] id in
                        Preferences.highlightColorID = id
                        self?.highlightSelection(color: id)
                    }]
        }
        guard page(for: point, nearest: false) != nil else { return [] }
        return [item("Add Note Here", #selector(addNoteHereFromMenu(_:)))]
    }

    private func target(of sender: Any?) -> NoteTarget? { ((sender as? NSMenuItem)?.representedObject as? NoteTargetBox)?.target }

    @objc func editNoteFromMenu(_ sender: Any?) { if let target = target(of: sender) { openNoteEditor(for: target) } }
    @objc func removeFromMenu(_ sender: Any?) { if let target = target(of: sender) { remove(target) } }
    @objc func highlightFromMenu(_ sender: Any?) { highlightSelection() }
    @objc func addNoteToSelectionFromMenu(_ sender: Any?) { highlightSelection(openingNote: true) }
    @objc func addNoteHereFromMenu(_ sender: Any?) { if let menuPoint { addFreeNote(atView: menuPoint) } }

    @objc func copyHighlightFromMenu(_ sender: Any?) {
        guard case .highlight(let id) = target(of: sender), let text = annotatedFile?.highlights.first(where: { $0.id == id })?.text else { return }
        copyPasteboard.clearContents()
        copyPasteboard.setString(text, forType: .string)
    }
}

// MARK: - The window's side

extension ReaderWindowController {
    /// ⇧⌘H: highlights the selection; with nothing selected, starts or stops marker mode.
    @objc func highlightOrMark(_ sender: Any?) {
        guard isKey else { return }
        highlightOrToggleMarker()
    }

    /// No key-window check: the checks call this.
    func highlightOrToggleMarker() {
        if let view = selectedTab?.pdfView, view.highlightSelection() { return }
        if marker.isOn { marker.stop() } else { marker.start() }
    }

    /// ⇧⌘N: a note. On a selection: highlighted, with its note box open. Otherwise at the pointer: the note of the
    /// highlight it's on, or a new free note there; with the pointer off the page, in the margin by the reading spot.
    @objc func addNote(_ sender: Any?) {
        guard isKey else { return }
        closeTabSearch(restoreFocus: true)   // the note box opens on the page, not under the ⌘K bar
        addNoteHere()
    }

    /// No key-window check: the checks call this (`pointer`: a window point in place of the real pointer).
    func addNoteHere(pointer: NSPoint? = nil) {
        guard let view = selectedTab?.pdfView, let window else { return }
        if view.highlightSelection(openingNote: true) { return }
        let windowPoint = pointer ?? view.pointerLocation?() ?? window.mouseLocationOutsideOfEventStream
        let point = view.convert(windowPoint, from: nil)
        // Only where the page shows (not under the colour palette, the page box or a peeking sidebar).
        if view.bounds.contains(point), view.isPointerOnPage(windowPoint), view.page(for: point, nearest: false) != nil {
            if let id = view.highlightID(atView: point) {
                view.openNoteEditor(for: .highlight(id))
            } else {
                view.addFreeNote(atView: point)
            }
            return
        }
        view.addFreeNoteAtReadingSpot()
    }

    /// Edit ▸ Copy Highlights and Notes.
    @objc func copyHighlightsAndNotes(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        guard let text = highlightsText(for: tab) else { NSSound.beep(); return }
        let pasteboard = tab.pdfView?.copyPasteboard ?? .general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        readerView.flashTitle("Copied the highlights and notes")
    }

    /// The tab's highlights and notes as text (grouped by contents entry, with printed page numbers); nil if none.
    func highlightsText(for tab: ReaderTab) -> String? {
        guard let file = HighlightStore.shared.file(for: tab.bookmarkKey), !file.isEmpty else { return nil }
        let document = tab.document
        func rotation(_ page: Int) -> Int { document.page(at: page)?.rotation ?? 0 }
        let items = HighlightLogic.inPageOrder(file.highlights.map(HighlightItem.highlight) + file.notes.map(HighlightItem.note),
                                               rotation: rotation)
        let entries = items.map { item -> HighlightExport.Entry in
            let position = item.position(rotation: rotation(item.page))
            let chapter = tab.contents.root == nil ? nil
                : tab.contents.index.entry(at: position)?.displayLabel
            let label = document.pageLabel(at: item.page) ?? "\(item.page + 1)"
            switch item {
            case .highlight(let highlight):
                return .init(chapter: chapter, pageLabel: label, text: highlight.text, note: HighlightLogic.cleanNote(highlight.note))
            case .note(let note):
                return .init(chapter: chapter, pageLabel: label, text: nil, note: HighlightLogic.cleanNote(note.text))
            }
        }
        return HighlightExport.text(title: tab.title, entries: entries)
    }

    // MARK: Clear All

    /// Go ▸ Clear All Bookmarks… (and the button under the panel's Bookmarks list): asks first; ⌘Z puts them back.
    @objc func clearAllBookmarks(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        let count = tab.bookmarks.count
        guard count > 0 else { NSSound.beep(); return }
        confirmClearing("Delete all \(count == 1 ? "1 bookmark" : "\(count) bookmarks") in “\(tab.title)”?") { [weak self, weak tab] in
            if let self, let tab { self.clearBookmarks(of: tab) }
        }
    }

    /// Edit ▸ Clear All Highlights and Notes… (and the button under the panel's Highlights list): asks first; ⌘Z puts
    /// them back.
    @objc func clearAllHighlights(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        guard let file = HighlightStore.shared.file(for: tab.bookmarkKey), !file.isEmpty else { NSSound.beep(); return }
        let parts = [(file.highlights.count, "highlight"), (file.notes.count, "note")].filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        confirmClearing("Delete all \(parts.joined(separator: " and ")) in “\(tab.title)”?") { [weak self, weak tab] in
            if let self, let tab { self.clearHighlights(of: tab) }
        }
    }

    /// Deletes all of the tab's bookmarks, as one undo step. No question asked: the checks call this.
    func clearBookmarks(of tab: ReaderTab) {
        let key = tab.bookmarkKey
        let removed = BookmarkStore.shared.deleteAll(for: key)
        guard !removed.isEmpty else { return }
        BookmarkClearUndo.shared.registerPuttingBack(ClearedBookmarks(removed, key: key, undoManager: window?.undoManager))
    }

    /// Deletes all of the tab's highlights and notes, as one undo step. No question asked: the checks call this.
    func clearHighlights(of tab: ReaderTab) {
        let key = tab.bookmarkKey
        guard let file = HighlightStore.shared.file(for: key), !file.isEmpty else { return }
        let undo = HighlightStore.shared.apply(HighlightChange(removedHighlights: file.highlights.map(\.id),
                                                               removedNotes: file.notes.map(\.id)), for: key)
        HighlightUndoTarget.shared.register(undo, key: key, name: "Clear All Highlights and Notes", in: window?.undoManager)
    }

    private func confirmClearing(_ question: String, then clear: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "Edit ▸ Undo puts them back."
        alert.addButton(withTitle: "Delete All")
        alert.addButton(withTitle: "Cancel")
        guard let window else {
            if alert.runModal() == .alertFirstButtonReturn { clear() }
            return
        }
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { if response == .alertFirstButtonReturn { clear() } }
        }
    }

    /// Marker mode started, stopped, or note mode changed: the palette shows it (made the first time).
    func markerChanged() {
        guard marker.isOn else {
            readerView.markerPalette = nil
            return
        }
        let palette = markerPalette ?? makeMarkerPalette()
        palette.update(colors: Preferences.highlightColors, chosen: Preferences.highlightColorID, notesOn: marker.notesOn)
        readerView.markerPalette = palette
        readerView.relayout()
    }

    private var markerPalette: MarkerPaletteView? { madePalette }

    private func makeMarkerPalette() -> MarkerPaletteView {
        let palette = MarkerPaletteView()
        palette.onChoose = { id in Preferences.highlightColorID = id }
        palette.onMenu = { [weak self] id in HighlightColorEditing.menu(for: id, on: self?.window) }
        palette.onToggleNotes = { [weak self] in self?.marker.toggleNotes() }
        palette.onClose = { [weak self] in self?.marker.stop() }
        madePalette = palette
        NotificationCenter.default.addObserver(self, selector: #selector(paletteSettingsChanged), name: Preferences.didChange, object: nil)
        return palette
    }

    /// A colour chosen (keys, menus) or the colours changed: the palette shows it.
    @objc private func paletteSettingsChanged() {
        guard marker.isOn, let palette = madePalette else { return }
        palette.update(colors: Preferences.highlightColors, chosen: Preferences.highlightColorID, notesOn: marker.notesOn)
        readerView.relayout()
    }

    /// Menu validation for the highlight items (nil: not one of them).
    func validateHighlightItem(_ item: NSMenuItem, action: Selector) -> Bool? {
        switch action {
        case #selector(highlightOrMark(_:)):
            let selected = HighlightMaker.hasText(selectedTab?.pdfView?.currentSelection)
            item.title = selected ? "Highlight" : marker.isOn ? "Stop Marker Mode" : "Start Marker Mode"
            return isKey && selectedTab != nil
        case #selector(addNote(_:)):
            return isKey && selectedTab != nil
        case #selector(copyHighlightsAndNotes(_:)), #selector(clearAllHighlights(_:)):
            guard isKey, let tab = selectedTab else { return false }
            return HighlightStore.shared.file(for: tab.bookmarkKey)?.isEmpty == false
        case #selector(clearAllBookmarks(_:)):
            guard isKey, let tab = selectedTab else { return false }
            return !tab.bookmarks.isEmpty
        default:
            return nil
        }
    }
}

// MARK: - Edit ▸ Highlight Colour

/// The colours, listed afresh each time the menu opens; the one new highlights take is ticked.
@MainActor
final class HighlightColorsMenu: NSObject, NSMenuDelegate {
    static let shared = HighlightColorsMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let chosen = Preferences.highlightColorID
        for (index, color) in Preferences.highlightColors.enumerated() {
            let item = NSMenuItem(title: color.shownName ?? "", action: #selector(choose(_:)), keyEquivalent: "")
            item.image = swatchImage(color.color, label: color.spokenName(at: index))
            item.target = self
            item.tag = index
            item.state = color.id == chosen ? .on : .off
            menu.addItem(item)
        }
    }

    @objc func choose(_ sender: NSMenuItem) {
        let colors = Preferences.highlightColors
        guard colors.indices.contains(sender.tag) else { return }
        Preferences.highlightColorID = colors[sender.tag].id
    }
}
