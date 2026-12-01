import AppKit
import PDFKit
import os

// Highlights and notes: what's saved and how. A highlight is a run of a PDF's text in one of the owner's highlight
// colours, maybe with a note; a free note sits at a spot on a page. Like bookmarks they're kept in Lookup's own file
// (highlights.json), never in the PDF, and a renamed or moved PDF finds its own (`BookmarkMatching`). Pages draw them
// (`ThemedPage`, HighlightDrawing.swift) from a small summary each page carries (`PageMarks`), because PDFKit draws
// pages on background threads; the window side (making, notes, the panel's list) is in the other Highlight files.

// MARK: - Colours

/// One of the owner's highlight colours. A name is optional.
struct HighlightColor: Codable, Equatable, Sendable {
    var id: String
    var name: String?
    var color: ThemeColor

    /// Yellow, green, blue, pink and purple, unnamed.
    static let defaults: [HighlightColor] = [
        HighlightColor(id: "yellow", name: nil, color: ThemeColor(hex: 0xF7E15A)),
        HighlightColor(id: "green", name: nil, color: ThemeColor(hex: 0xA8E6A0)),
        HighlightColor(id: "blue", name: nil, color: ThemeColor(hex: 0xA9D1FF)),
        HighlightColor(id: "pink", name: nil, color: ThemeColor(hex: 0xF7B3CF)),
        HighlightColor(id: "purple", name: nil, color: ThemeColor(hex: 0xD2BDF7)),
    ]
    /// At most this many (keys 1–8 pick them in marker mode).
    static let maxCount = 8

    /// Its name, if it has one (spaces at the ends dropped).
    var shownName: String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    /// What VoiceOver and tooltips call it: its name, else the colour ("yellow"), else "colour 3".
    func spokenName(at index: Int) -> String {
        shownName ?? Self.words[id] ?? "colour \(index + 1)"
    }

    private static let words = ["yellow": "yellow", "green": "green", "blue": "blue", "pink": "pink", "purple": "purple"]

    /// A new one (Settings ▸ Highlights ▸ +).
    static func new(_ color: ThemeColor) -> HighlightColor { HighlightColor(id: UUID().uuidString, name: nil, color: color) }
}

/// The colours and how highlights are drawn, as any thread reads them (page drawing).
struct HighlightPalette: Equatable, Sendable {
    var colors: [HighlightColor]
    /// Highlights take on the page colours (recoloured with Sepia, Dark…); off, they keep their own.
    var followsPageColors: Bool

    /// The colour with this id; one that's gone (deleted meanwhile) draws in the first.
    func color(for id: String) -> ThemeColor {
        (colors.first { $0.id == id } ?? colors.first ?? HighlightColor.defaults[0]).color
    }
}

/// Where the colours are kept in UserDefaults, read from any thread.
enum HighlightColorStorage {
    nonisolated static let colorsKey = "highlightColors", chosenKey = "highlightColor", followsKey = "highlightsFollowPageColors"

    nonisolated static func colors(in defaults: UserDefaults) -> [HighlightColor] {
        guard let data = defaults.data(forKey: colorsKey),
              let saved = try? JSONDecoder().decode([HighlightColor].self, from: data), !saved.isEmpty else { return HighlightColor.defaults }
        return saved
    }

    nonisolated static func palette(in defaults: UserDefaults) -> HighlightPalette {
        HighlightPalette(colors: colors(in: defaults), followsPageColors: defaults.object(forKey: followsKey) as? Bool ?? true)
    }
}

/// The palette page drawing reads (any thread); `Preferences.changed()` keeps it current.
enum HighlightColors {
    nonisolated static var current: HighlightPalette { store.withLock { $0 } }
    nonisolated static func use(_ palette: HighlightPalette) { store.withLock { $0 = palette } }
    private static let store = OSAllocatedUnfairLock(initialState: HighlightColorStorage.palette(in: .standard))
}

// MARK: - What's saved

/// A run of a page's text: a range of `PDFPage.string` (as ⌘F's matches are), which `page.selection(for:)` maps back.
struct TextPiece: Codable, Equatable, Hashable, Sendable {
    var page: Int
    var location: Int
    var length: Int

    var range: NSRange { NSRange(location: location, length: length) }
    var end: Int { location + length }
}

/// A rect on a page, in page space.
struct PageRect: Codable, Equatable, Sendable {
    var page: Int
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(page: Int, _ rect: CGRect) {
        self.page = page
        (x, y, width, height) = (Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height))
    }

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// A spot on a page, in page space.
struct PagePoint: Codable, Equatable, Sendable {
    var page: Int
    var x: Double
    var y: Double
}

/// A highlight: the text it covers (as pieces of the pages' text, and as one rect per line, so drawing it needs no
/// text layout), the text itself (cleaned like ⌘C), its colour, and maybe a note.
struct Highlight: Codable, Equatable, Sendable {
    var id: String
    var color: String
    var pieces: [TextPiece]
    var rects: [PageRect]
    var text: String
    var note: String?
    /// Where its note's pencil was dragged to (its corner nearest the page's origin); nil: just after its last line.
    /// Optional, so older files still load.
    var pencil: PagePoint? = nil
    var created: Date
    var modified: Date

    init(id: String = UUID().uuidString, color: String, pieces: [TextPiece], rects: [PageRect], text: String,
         note: String? = nil, created: Date = Date()) {
        self.id = id
        self.color = color
        self.pieces = pieces
        self.rects = rects
        self.text = text
        self.note = note
        self.created = created
        modified = created
    }

    /// Whether it has a note worth showing (not just spaces).
    var hasNote: Bool { HighlightLogic.cleanNote(note) != nil }

    /// The page it starts on.
    var firstPage: Int { rects.map(\.page).min() ?? pieces.map(\.page).min() ?? 0 }

    /// Where it starts: the top-left of its first line, as the page is shown (`rotation`: the first page's).
    func start(rotation: Int = 0) -> ReadingPosition {
        let first = firstPage
        let lines = rects.filter { $0.page == first }.map { line in
            // The line's corner that is top-left as shown: page space is turned by the rotation.
            switch (rotation % 360 + 360) % 360 {
            case 90: ReadingPosition(page: first, x: line.x, y: line.y, scale: nil)
            case 180: ReadingPosition(page: first, x: line.x + line.width, y: line.y, scale: nil)
            case 270: ReadingPosition(page: first, x: line.x + line.width, y: line.y + line.height, scale: nil)
            default: ReadingPosition(page: first, x: line.x, y: line.y + line.height, scale: nil)
            }
        }
        return lines.min { $0.comesBefore($1, rotation: rotation) } ?? ReadingPosition(page: first, x: 0, y: 0, scale: nil)
    }

    /// Its last line, where the pencil of a note goes. The rects are in reading order (as PDFKit gives a selection's
    /// lines), so this is right on turned pages and in a second column too.
    var lastLine: PageRect? { rects.last }

    /// Where its note's pencil is: where it was dragged to, else just after its last line as the page is shown
    /// (`rotation`: a page's rotation, by index).
    func pencilPlace(rotation: (Int) -> Int) -> (page: Int, rect: CGRect)? {
        let size = Double(PageMarks.pencilSize)
        if let pencil { return (pencil.page, CGRect(x: pencil.x, y: pencil.y, width: size, height: size)) }
        guard let last = lastLine else { return nil }
        return (last.page, PageMarks.pencilRect(after: last.rect, rotation: rotation(last.page)))
    }
}

/// A note pinned to a spot on a page, not tied to any text. `x`, `y`: the icon's top-left corner, in page space.
struct PageNote: Codable, Equatable, Sendable {
    var id: String
    var color: String
    var page: Int
    var x: Double
    var y: Double
    var text: String
    var created: Date
    var modified: Date

    init(id: String = UUID().uuidString, color: String, page: Int, x: Double, y: Double, text: String = "", created: Date = Date()) {
        self.id = id
        self.color = color
        self.page = page
        self.x = x
        self.y = y
        self.text = text
        self.created = created
        modified = created
    }

    /// The icon's size on the page, in page points (so it follows the zoom).
    static let iconSize: CGFloat = 14

    var iconRect: CGRect { CGRect(x: x, y: y - Double(Self.iconSize), width: Double(Self.iconSize), height: Double(Self.iconSize)) }
    var position: ReadingPosition { ReadingPosition(page: page, x: x, y: y, scale: nil) }
}

/// One PDF's highlights and notes as saved, with what finds the PDF again after a rename or move.
/// Saved as JSON: a field added later must be optional. A default value doesn't help: decoding still refuses a file
/// that lacks the field, so every older file would stop loading.
struct AnnotatedFile: Codable, Equatable, Sendable, SavedPDFEntry {
    var path: String
    var pdfID: String?
    var pageCount: Int
    var fileID: String?
    var highlights: [Highlight] = []
    var notes: [PageNote] = []

    var isEmpty: Bool { highlights.isEmpty && notes.isEmpty }

    /// `other`'s highlights and notes added to `file`'s (the same PDF kept twice), except ones it already has.
    nonisolated static func join(_ file: inout AnnotatedFile, _ other: AnnotatedFile) {
        let highlights = Set(file.highlights.map(\.id)), notes = Set(file.notes.map(\.id))
        file.highlights += other.highlights.filter { !highlights.contains($0.id) }
        file.notes += other.notes.filter { !notes.contains($0.id) }
    }
}

/// A change to a PDF's highlights and notes: what to add or replace (by id) and what to remove. Applying one returns
/// its opposite, which is what Undo applies.
struct HighlightChange: Equatable, Sendable {
    var highlights: [Highlight] = []
    var removedHighlights: [String] = []
    var notes: [PageNote] = []
    var removedNotes: [String] = []

    var isEmpty: Bool { highlights.isEmpty && removedHighlights.isEmpty && notes.isEmpty && removedNotes.isEmpty }

    /// Applies the change to `file`; returns the change that undoes it.
    nonisolated static func apply(_ change: HighlightChange, to file: inout AnnotatedFile) -> HighlightChange {
        var undo = HighlightChange()
        for id in change.removedHighlights {
            if let at = file.highlights.firstIndex(where: { $0.id == id }) { undo.highlights.append(file.highlights.remove(at: at)) }
        }
        for highlight in change.highlights {
            if let at = file.highlights.firstIndex(where: { $0.id == highlight.id }) {
                undo.highlights.append(file.highlights[at])
                file.highlights[at] = highlight
            } else {
                file.highlights.append(highlight)
                undo.removedHighlights.append(highlight.id)
            }
        }
        for id in change.removedNotes {
            if let at = file.notes.firstIndex(where: { $0.id == id }) { undo.notes.append(file.notes.remove(at: at)) }
        }
        for note in change.notes {
            if let at = file.notes.firstIndex(where: { $0.id == note.id }) {
                undo.notes.append(file.notes[at])
                file.notes[at] = note
            } else {
                file.notes.append(note)
                undo.removedNotes.append(note.id)
            }
        }
        return undo
    }
}

// MARK: - Pure logic (window-free checks)

/// A highlight or a free note, as the panel's list and ⌘; show them.
enum HighlightItem: Equatable, Sendable {
    case highlight(Highlight)
    case note(PageNote)

    var id: String {
        switch self {
        case .highlight(let highlight): highlight.id
        case .note(let note): note.id
        }
    }

    var page: Int {
        switch self {
        case .highlight(let highlight): highlight.firstPage
        case .note(let note): note.page
        }
    }

    /// Where it starts on its page.
    func position(rotation: Int = 0) -> ReadingPosition {
        switch self {
        case .highlight(let highlight): highlight.start(rotation: rotation)
        case .note(let note): note.position
        }
    }

    /// Where going to it puts the view's top-left corner: a little above its start (so what leads up to it shows
    /// too), at the page's left edge, both as the page is shown (`box`: its crop box; page space is turned).
    func jumpPosition(rotation: Int, box: CGRect) -> ReadingPosition {
        var position = position(rotation: rotation)
        let lead = 24.0
        switch (rotation % 360 + 360) % 360 {
        case 90: position.x -= lead; position.y = Double(box.minY)
        case 180: position.y -= lead; position.x = Double(box.maxX)
        case 270: position.x += lead; position.y = Double(box.maxY)
        default: position.y += lead; position.x = Double(box.minX)
        }
        return position
    }

    var color: String {
        switch self {
        case .highlight(let highlight): highlight.color
        case .note(let note): note.color
        }
    }

    /// The note's text (a highlight's may be nil).
    var noteText: String? {
        switch self {
        case .highlight(let highlight): HighlightLogic.cleanNote(highlight.note)
        case .note(let note): HighlightLogic.cleanNote(note.text)
        }
    }
}

enum HighlightLogic {
    /// Whether two highlights share any text: a piece of one overlaps a piece of the other on the same page.
    nonisolated static func overlaps(_ a: [TextPiece], _ b: [TextPiece]) -> Bool {
        a.contains { x in b.contains { y in x.page == y.page && x.location < y.end && y.location < x.end } }
    }

    /// The pieces joined: on each page, runs that overlap or touch become one. In page order.
    nonisolated static func union(_ pieces: [TextPiece]) -> [TextPiece] {
        var joined: [TextPiece] = []
        for piece in pieces.filter({ $0.length > 0 }).sorted(by: { ($0.page, $0.location) < ($1.page, $1.location) }) {
            if let last = joined.last, last.page == piece.page, piece.location <= last.end {
                joined[joined.count - 1].length = max(last.end, piece.end) - last.location
            } else {
                joined.append(piece)
            }
        }
        return joined
    }

    /// Notes of highlights that were joined into one: kept, in order, a blank line between. Nil if none had one.
    nonisolated static func joinNotes(_ notes: [String?]) -> String? {
        let kept = notes.compactMap(cleanNote)
        return kept.isEmpty ? nil : kept.joined(separator: "\n\n")
    }

    /// A note without spaces and blank lines at its ends; nil if nothing's left.
    nonisolated static func cleanNote(_ note: String?) -> String? {
        guard let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Highlights and notes in page order: by page, then top to bottom as each page is shown (`rotation` per page).
    nonisolated static func inPageOrder(_ items: [HighlightItem], rotation: (Int) -> Int = { _ in 0 }) -> [HighlightItem] {
        items.sorted { a, b in
            if a.page != b.page { return a.page < b.page }
            let turn = rotation(a.page)
            let (x, y) = (a.position(rotation: turn), b.position(rotation: turn))
            if x.down(rotation: turn) != y.down(rotation: turn) { return x.down(rotation: turn) < y.down(rotation: turn) }
            return x.across(rotation: turn) < y.across(rotation: turn)
        }
    }

    /// The item being read on a row of pages (`PDFView.readingLines`), by the bookmarks' rule: on a later page, the
    /// last one on that page at or above the line; else the last one at or above the line on the first page.
    nonisolated static func item(in list: [HighlightItem], at lines: [ReadingPosition], rotation: (Int) -> Int = { _ in 0 }) -> HighlightItem? {
        guard let first = lines.first else { return nil }
        for line in lines.dropFirst().reversed() {
            if let found = list.last(where: { $0.page == line.page
                && !line.comesBefore($0.position(rotation: rotation(line.page)), rotation: rotation(line.page)) }) {
                return found
            }
        }
        return list.last { !first.comesBefore($0.position(rotation: rotation($0.page)), rotation: rotation($0.page)) }
    }
}

/// Copy Highlights and Notes: everything in a PDF as text, grouped by chapter, with printed page numbers.
enum HighlightExport {
    struct Entry: Equatable, Sendable {
        var chapter: String?
        var pageLabel: String
        /// The highlighted text (nil for a free note).
        var text: String?
        var note: String?
    }

    /// "# Title", then for each chapter (in order, as entries come) "## Chapter" and its entries:
    /// `- p. 16: "text"` with `  Note: …` under it, or `- p. 16, note: …` for a free note.
    nonisolated static func text(title: String, entries: [Entry]) -> String {
        var lines = ["# \(title)"]
        var group: String?? = .none   // the chapter of the entries so far (.none before the first)
        for entry in entries {
            if group == nil || group! != entry.chapter {
                group = .some(entry.chapter)
                lines.append("")
                if let name = entry.chapter { lines.append("## \(name)") }
            }
            let note = entry.note.map(oneLine)
            if let text = entry.text {
                lines.append("- p. \(entry.pageLabel): \u{201C}\(oneLine(text))\u{201D}")
                if let note { lines.append("  Note: \(note)") }
            } else {
                lines.append("- p. \(entry.pageLabel), note: \(note ?? "")")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Line breaks and runs of spaces as single spaces (a note's paragraphs stay apart as " / ").
    nonisolated static func oneLine(_ text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n\n").map { paragraph in
            paragraph.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { !$0.isEmpty }
        return paragraphs.joined(separator: " / ")
    }
}

// MARK: - The store

/// Every PDF's highlights and notes, in Application Support/<bundle id>/highlights.json (test apps have their own).
/// Read the first time a PDF is opened (after its window has drawn); written after every change.
@MainActor
final class HighlightStore {
    static let shared = HighlightStore()
    /// Posted after any change; userInfo["path"]: the PDF's path.
    static let didChange = Notification.Name("LookupHighlightsDidChange")

    private var loaded: [AnnotatedFile]?

    let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.lookup.reader")
            .appendingPathComponent("highlights.json")
    }()

    private var files: [AnnotatedFile] {
        get {
            if let loaded { return loaded }
            var read: [AnnotatedFile] = []
            if let data = try? Data(contentsOf: fileURL) {
                if let decoded = try? JSONDecoder().decode([AnnotatedFile].self, from: data) {
                    read = decoded
                } else {
                    // Unreadable (damaged, or from a newer Lookup): kept aside, never written over.
                    let aside = fileURL.deletingLastPathComponent()
                        .appendingPathComponent("highlights-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                    try? FileManager.default.moveItem(at: fileURL, to: aside)
                }
            }
            loaded = read
            return read
        }
        set {
            loaded = newValue
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(newValue) { try? data.write(to: fileURL, options: .atomic) }
        }
    }

    /// Forgets what was read, so the next use reads the file again (checks).
    func reload() { loaded = nil }

    /// Whether the file has been read since launch (or `reload`).
    var hasRead: Bool { loaded != nil }

    /// The saved entry for this PDF; a renamed or moved one's saved path (and file number) is brought up to date.
    private func entry(for key: BookmarkKey) -> Int? {
        var all = files
        guard let index = BookmarkMatching.index(in: all, path: key.path, pdfID: key.pdfID, pageCount: key.pageCount,
                                                 fileID: key.fileID, exists: { FileManager.default.fileExists(atPath: $0) })
        else { return nil }
        // Brought up to date only when the PDF was renamed or moved, or its file number was never saved: callers may
        // know the file by different numbers after it was replaced on disk, and the file mustn't be rewritten for that.
        if all[index].path != key.path || (key.fileID != nil && all[index].fileID == nil) {
            all[index].path = key.path
            all[index].fileID = key.fileID ?? all[index].fileID
            files = all
        }
        return index
    }

    /// This PDF's highlights and notes (nil: none saved).
    func file(for key: BookmarkKey) -> AnnotatedFile? {
        entry(for: key).map { files[$0] }
    }

    /// Applies `change` to this PDF's; returns what undoes it (empty if nothing changed).
    @discardableResult
    func apply(_ change: HighlightChange, for key: BookmarkKey) -> HighlightChange {
        guard !change.isEmpty else { return HighlightChange() }
        var all = files
        let index = entry(for: key)
        if index != nil { all = files }   // (the entry may have just been brought up to date)
        var file = index.map { all[$0] } ?? AnnotatedFile(path: key.path, pdfID: key.pdfID, pageCount: key.pageCount, fileID: key.fileID)
        let undo = HighlightChange.apply(change, to: &file)
        guard file != (index.map { all[$0] }) else { return HighlightChange() }
        if let index {
            if file.isEmpty { all.remove(at: index) } else { all[index] = file }
        } else if !file.isEmpty {
            all.append(file)
        }
        files = all
        NotificationCenter.default.post(name: Self.didChange, object: nil, userInfo: ["path": key.path])
        return undo
    }

    /// The PDF `key` names was kept as `path` (Save a Copy of a PDF in a temporary folder): its highlights and notes
    /// go along, joining any already saved for a copy there.
    func move(_ key: BookmarkKey, to path: String) {
        guard let index = entry(for: key) else { return }
        files = BookmarkMatching.moving(files, at: index, to: path, fileID: BookmarkKey.fileID(of: path), merge: AnnotatedFile.join)
        NotificationCenter.default.post(name: Self.didChange, object: nil, userInfo: ["path": path])
    }

    /// How many highlights and notes, in every PDF, use this colour.
    func count(usingColor id: String) -> Int {
        files.reduce(0) { sum, file in
            sum + file.highlights.filter { $0.color == id }.count + file.notes.filter { $0.color == id }.count
        }
    }

    /// Every highlight and note in colour `old` takes colour `new` (a colour was deleted).
    func replaceColor(_ old: String, with new: String) {
        var all = files
        var changed = false
        for f in all.indices {
            for h in all[f].highlights.indices where all[f].highlights[h].color == old { all[f].highlights[h].color = new; changed = true }
            for n in all[f].notes.indices where all[f].notes[n].color == old { all[f].notes[n].color = new; changed = true }
        }
        guard changed else { return }
        files = all
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    // MARK: Open PDFs

    /// The PDFs whose pages show their highlights (weakly held), with what finds their entry.
    private var attached: [(document: WeakDocument, key: BookmarkKey)] = []

    final class WeakDocument {
        weak var document: PDFDocument?
        init(_ document: PDFDocument) { self.document = document }
    }

    /// Shows this PDF's highlights and notes on its pages, and keeps them up to date. Called for each PDF opened,
    /// once its window has drawn (the file is read then, never at launch).
    func attach(_ document: PDFDocument, url: URL) {
        attached.removeAll { $0.document.document == nil }
        guard !attached.contains(where: { $0.document.document === document }) else { return }
        let key = BookmarkKey(document: document.structure, url: url)   // a text copy goes by its original
        attached.append((WeakDocument(document), key))
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: Self.didChange, object: nil)
        }
        HighlightMarks.show(file(for: key), on: document)
    }

    /// The key a PDF was attached with (nil if it wasn't).
    func key(for document: PDFDocument) -> BookmarkKey? {
        attached.first { $0.document.document === document }?.key
    }

    private var observing = false

    /// A PDF's highlights changed (or, without a path, colours were replaced in all of them): its pages show it.
    /// (A colour itself changing only needs a redraw: `ReaderView.settingsChanged`.)
    @objc private func changed(_ notification: Notification) {
        attached.removeAll { $0.document.document == nil }
        let path = notification.userInfo?["path"] as? String
        for (box, key) in attached where path == nil || key.path == path {
            guard let document = box.document else { continue }
            HighlightMarks.show(file(for: key), on: document)
        }
    }
}

// MARK: - What each page draws

/// A page's highlights and notes as drawing and pointing need them: rects in page space, colour ids. Never changed
/// once made, so page drawing on any thread can read it.
final class PageMarks: NSObject, @unchecked Sendable {
    struct Mark: Equatable {
        let id: String
        let color: String
        let rects: [CGRect]
        /// Where a note's pencil goes (the end of the highlight's last line), if it has a note and ends on this page.
        let pencil: CGRect?
    }

    struct Icon: Equatable {
        let id: String
        let color: String
        let rect: CGRect
    }

    let highlights: [Mark]
    let notes: [Icon]

    init(highlights: [Mark], notes: [Icon]) {
        self.highlights = highlights
        self.notes = notes
    }

    /// The pencil's size, in page points.
    static let pencilSize: CGFloat = 10

    /// Where a note's pencil goes: just after the end of `line` as the page is shown (`rotation`: the page's; on a
    /// page turned a quarter, a line shown left to right runs along page y).
    nonisolated static func pencilRect(after line: CGRect, rotation: Int) -> CGRect {
        let size = pencilSize
        switch (rotation % 360 + 360) % 360 {
        case 90: return CGRect(x: line.midX - size / 2, y: line.maxY + 1, width: size, height: size)
        case 180: return CGRect(x: line.minX - 1 - size, y: line.midY - size / 2, width: size, height: size)
        case 270: return CGRect(x: line.midX - size / 2, y: line.minY - 1 - size, width: size, height: size)
        default: return CGRect(x: line.maxX + 1, y: line.midY - size / 2, width: size, height: size)
        }
    }

    func same(as other: PageMarks?) -> Bool { other.map { $0.highlights == highlights && $0.notes == notes } ?? false }

    /// What's at `point` (page space): a note icon or pencil first (they're on top), then a highlight.
    func note(at point: CGPoint) -> Icon? { notes.last { $0.rect.insetBy(dx: -2, dy: -2).contains(point) } }
    func pencil(at point: CGPoint) -> Mark? { highlights.last { $0.pencil?.insetBy(dx: -2, dy: -2).contains(point) == true } }
    func highlight(at point: CGPoint) -> Mark? { highlights.last { $0.rects.contains { $0.contains(point) } } }
}

extension PDFPage {
    /// The page's highlights and notes to draw (nil: none). Set on the main thread, read by drawing on any.
    nonisolated var marks: PageMarks? {
        get { objc_getAssociatedObject(self, PDFPage.marksKey) as? PageMarks }
        set { objc_setAssociatedObject(self, PDFPage.marksKey, newValue, .OBJC_ASSOCIATION_RETAIN) }
    }

    nonisolated(unsafe) static let marksKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))
}

@MainActor
enum HighlightMarks {
    /// Puts `file`'s highlights and notes on `document`'s pages (taking them off pages that no longer have any) and
    /// redraws the page views showing a page that changed.
    static func show(_ file: AnnotatedFile?, on document: PDFDocument) {
        var byPage: [Int: (highlights: [PageMarks.Mark], notes: [PageMarks.Icon])] = [:]
        for highlight in file?.highlights ?? [] {
            let place = highlight.hasNote ? highlight.pencilPlace { document.page(at: $0)?.rotation ?? 0 } : nil
            let pages = Set(highlight.rects.map(\.page)).union(place.map { [$0.page] } ?? [])
            for page in pages.sorted() {
                let pencil = place?.page == page ? place?.rect : nil
                byPage[page, default: ([], [])].highlights.append(PageMarks.Mark(
                    id: highlight.id, color: highlight.color, rects: highlight.rects.filter { $0.page == page }.map(\.rect), pencil: pencil))
            }
        }
        for note in file?.notes ?? [] {
            byPage[note.page, default: ([], [])].notes.append(PageMarks.Icon(id: note.id, color: note.color, rect: note.iconRect))
        }
        var changed = false
        let had = markedPages(of: document)
        for index in had.union(byPage.keys) where index >= 0 && index < document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let marks = byPage[index].map { PageMarks(highlights: $0.highlights, notes: $0.notes) }
            if marks == nil, page.marks == nil { continue }
            if let marks, marks.same(as: page.marks) { continue }
            page.marks = marks
            changed = true
        }
        setMarkedPages(Set(byPage.keys), of: document)
        guard changed else { return }
        redraw(document)
    }

    /// Redraws every page view showing `document` (the colours changed, or its marks).
    static func redraw(_ document: PDFDocument) {
        for reader in (NSApp.delegate as? AppDelegate)?.readerControllers ?? [] {
            for tab in reader.tabs where tab.document === document {
                tab.pdfView?.highlightsChanged()
            }
        }
    }

    /// Whether any of the PDF's pages has highlights or notes.
    static func hasMarks(_ document: PDFDocument) -> Bool { !markedPages(of: document).isEmpty }

    private static func markedPages(of document: PDFDocument) -> Set<Int> {
        (objc_getAssociatedObject(document, markedKey) as? MarkedPages)?.pages ?? []
    }

    private static func setMarkedPages(_ pages: Set<Int>, of document: PDFDocument) {
        objc_setAssociatedObject(document, markedKey, MarkedPages(pages), .OBJC_ASSOCIATION_RETAIN)
    }

    private final class MarkedPages: NSObject {
        let pages: Set<Int>
        init(_ pages: Set<Int>) { self.pages = pages }
    }

    private nonisolated(unsafe) static let markedKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))
}
