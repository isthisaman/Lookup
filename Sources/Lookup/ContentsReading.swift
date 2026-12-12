import Foundation
import PDFKit

// Reading a book for a table of contents made from its printed Contents page (the rules are in ContentsBuilder.swift),
// or, when it has none Lookup can read and no table of contents of its own worth keeping, from its headings (the rules
// in HeadingFinder.swift): off the main thread, from a throwaway PDFDocument of the file, opened again after every 20
// pages looked at closely (PDFKit keeps each page's text layout until its document goes). Rows come from
// `selectionsByLine()`, their text from `page.string` through the line's ranges (never `PDFSelection.string`: it
// crashed inside PDFKit on some pages), their type from `page.attributedString` (the same text), places from
// selection bounds.

enum ContentsReading {
    /// How many of the first pages are searched for the Contents.
    static let searchedPages = 45
    /// How far either side of the page the mapping gives a heading is looked for, then (by its title in the text) how
    /// far for a page whose offset changed part-way (inserted plates).
    static let near = 3
    static let far = 20
    /// Without page numbers, how many pages on from the last heading the next one is looked for.
    static let unpagedReach = 120
    /// How many pages (spread through the book) give its words when a Contents row's words ran together.
    static let wordPages = 300
    /// How many pages after the Contents front matter (Preface, Acknowledgements) is looked for in, at most.
    static let frontReach = 60

    struct Result: Sendable, Codable {
        /// What was made from the printed Contents, in order.
        var made: [MadeEntry]
        /// The Contents pages it was read from (file pages from 0) and their printed numbers.
        var contentsPages: [Int]
        var contentsLabels: [String]
        /// The PDF's own table of contents merged with it; nil when the PDF has none (then `made` is the table).
        var merged: MergedContents?
        var seconds: Double
        /// Each Contents row turned into a link to its entry's place (not where the PDF has a link of its own).
        var rowLinks: [ReferenceLink] = []
        /// Made from the headings: the PDF has no printed Contents page Lookup could read.
        var fromHeadings: Bool?

        var found: Int { made.filter(\.found).count }
    }

    /// Reads the PDF at `url`: nil if it can't be read, or it has no Contents page and either a table of contents of
    /// its own worth keeping (the owner's choice) or no headings. `firstPage`: the page in view, looked at first for the
    /// Contents. `stop` is asked between pages. Pages in `skipping` are never asked about (PDFKit stopped the
    /// reading there before: `ContentsHelper`); `looking` hears of each page before PDFKit is asked about it.
    nonisolated static func read(_ url: URL, firstPage: Int? = nil, skipping: Set<Int> = [], looking: @escaping (Int) -> Void = { _ in },
                                 stop: () -> Bool = { false }) -> Result? {
        let start = Date()
        let reader = Reader(url: url, skipping: skipping, looking: looking)
        guard let count = reader.pageCount, count > 0 else { return nil }
        // 1. The Contents pages among the first pages (and the page in view).
        var looked: [Int] = Array(0..<min(searchedPages, count))
        if let firstPage, firstPage >= 0, firstPage < count, !looked.contains(firstPage) { looked.append(firstPage) }
        var pages: [(index: Int, rows: [ContentsRow])] = []
        for index in looked.sorted() {
            if stop() { return nil }
            pages.append((index, reader.rows(of: index)))
        }
        let contents = ContentsBuilder.contentsPages(pages, first: firstPage)
        guard !contents.isEmpty else { return fromHeadings(reader, count: count, start: start, stop: stop) }
        var contentsRows = pages.filter { contents.contains($0.index) }
        // Words PDFKit ran together (a condensed font's narrow gaps): split by the book's own words, from its pages.
        if contentsRows.contains(where: { $0.rows.contains { ContentsBuilder.looksRunTogether($0.text) } }) {
            var words = BookWords()
            for index in stride(from: 0, to: count, by: max(1, count / wordPages)) {
                if stop() { return nil }
                words.add(reader.text(of: index))
            }
            for (_, rows) in contentsRows { for row in rows where !ContentsBuilder.looksRunTogether(row.text) { words.add(row.text) } }
            words.prune()
            contentsRows = contentsRows.map { page in
                (page.index, page.rows.map { row in
                    ContentsBuilder.looksRunTogether(row.text) ? ContentsRow(text: ContentsBuilder.spaced(row.text, words: words), rect: row.rect) : row
                })
            }
        }
        let entries = ContentsBuilder.entries(from: contentsRows)
        guard !entries.isEmpty else { return fromHeadings(reader, count: count, start: start, stop: stop) }
        // 2. Printed pages → file pages, by the titles in the pages' text.
        let labels = (0..<count).map { reader.label(of: $0) }
        var folded: [Int: String] = [:]
        func foldedText(_ index: Int) -> String {
            if let known = folded[index] { return known }
            let text = ContentsBuilder.fold(reader.text(of: index))
            folded[index] = text
            return text
        }
        let paged = ContentsBuilder.hasPageNumbers(entries)
        let mapped = paged ? ContentsBuilder.filePages(entries, labels: labels, pageCount: count, foldedText: foldedText)
            : Array(repeating: nil, count: entries.count)
        let afterContents = (contents.max() ?? 0) + 1
        // 3. Each entry's heading near its page; without page numbers, in order through the book.
        var made: [MadeEntry] = []
        var cursor = afterContents
        // Front matter with roman pages the PDF's labels don't know (Preface xv): its heading between the Contents and
        // the first chapter, in order, else before the Contents.
        let firstBody = min(zip(entries, mapped).first { !$0.0.pageOptions.isEmpty && $0.1 != nil }?.1 ?? count,
                            afterContents + frontReach)
        var frontCursor = afterContents
        var drift = 0   // how far from its mapped page the last heading was found
        for (position, (entry, page)) in zip(entries, mapped).enumerated() {
            if !paged {
                if stop() { return nil }
                var result = MadeEntry(title: entry.label, level: entry.level, page: nil, point: nil, found: false)
                let key = ContentsBuilder.key(entry.title)
                for candidate in cursor..<min(count, cursor + unpagedReach) where key.count >= 4 && foldedText(candidate).contains(key) {
                    let box = reader.box(of: candidate)
                    if let row = ContentsBuilder.heading(of: entry, in: reader.rows(of: candidate), box: box) {
                        result.page = candidate
                        result.point = CGPoint(x: max(box.minX, row.rect.minX - 4), y: min(box.maxY, row.rect.maxY + 4))
                        result.found = true
                        cursor = candidate
                        break
                    }
                }
                made.append(result)
                continue
            }
            if stop() { return nil }
            var result = MadeEntry(title: entry.label, level: entry.level, page: page, point: nil, found: false)
            if let page {
                // Where the last heading found says it should be first (pages left out of the PDF make the offset
                // drift: Arfken's goes from 13 to 2), then where the mapping says.
                var tried: [Int] = []
                for center in [page + drift, page] {
                    for distance in 0...near {
                        for candidate in Set([center - distance, center + distance]).sorted()
                        where candidate >= 0 && candidate < count && !tried.contains(candidate) {
                            tried.append(candidate)
                        }
                    }
                }
                let key = ContentsBuilder.key(entry.title)
                // Farther, by the title in the text: after the Contents for the body (a brief Contents or a Preface
                // mentions the titles too), anywhere for the front matter.
                // Not before the last heading found, nor far past the next entry's page ("Problems" would find the next
                // chapter's).
                let before = made.last(where: \.found)?.page ?? 0
                let after = mapped[(position + 1)...].first { $0 != nil }.flatMap { $0 }.map { $0 + max(drift, 0) + far / 2 } ?? count - 1
                let from = max(entry.romanPage == nil ? max(afterContents, page - far) : max(0, page - far), before)
                let to = min(count - 1, page + far, after)
                let farther = from <= to
                    ? (from...to).filter { !tried.contains($0) && key.count >= 6 && foldedText($0).contains(key) }
                    : []
                // Near it, the first strong heading (its number, the title alone) on any of these pages, else the first
                // weaker one; farther, the first heading.
                var chosen: (page: Int, row: ContentsRow, box: CGRect)?
                for candidate in tried where !contents.contains(candidate) {   // not its own row on the Contents
                    let box = reader.box(of: candidate)
                    guard let row = ContentsBuilder.heading(of: entry, in: reader.rows(of: candidate), box: box) else { continue }
                    if ContentsBuilder.isStrong(row, of: entry, box: box) { chosen = (candidate, row, box); break }
                    if chosen == nil { chosen = (candidate, row, box) }
                }
                if chosen == nil {
                    for candidate in farther where !contents.contains(candidate) {
                        let box = reader.box(of: candidate)
                        if let row = ContentsBuilder.heading(of: entry, in: reader.rows(of: candidate), box: box) {
                            chosen = (candidate, row, box)
                            break
                        }
                    }
                }
                if let (candidate, row, box) = chosen {
                    result.page = candidate
                    result.point = CGPoint(x: max(box.minX, row.rect.minX - 4), y: min(box.maxY, row.rect.maxY + 4))
                    result.found = true
                    if entry.romanPage == nil { drift = candidate - page }
                }
            } else if entry.romanPage != nil {
                let front = Array(frontCursor..<max(frontCursor, firstBody)) + Array(0..<(contents.min() ?? 0))
                for candidate in front where !contents.contains(candidate) {
                    let box = reader.box(of: candidate)
                    if let row = ContentsBuilder.heading(of: entry, in: reader.rows(of: candidate), box: box) {
                        result.page = candidate
                        result.point = CGPoint(x: max(box.minX, row.rect.minX - 4), y: min(box.maxY, row.rect.maxY + 4))
                        result.found = true
                        if candidate >= frontCursor { frontCursor = candidate }
                        break
                    }
                }
            }
            made.append(result)
        }
        // Front matter whose heading wasn't found ("Foreword by David Gross" over a page headed "Foreword"): as far from
        // the nearest one found as their roman pages are apart.
        let foundFront = made.indices.filter { made[$0].found && entries[$0].romanPage != nil && made[$0].page != nil }
        for index in made.indices where made[index].page == nil {
            guard let roman = entries[index].romanPage.flatMap(ContentsBuilder.romanValue),
                  let near = foundFront.min(by: { abs($0 - index) < abs($1 - index) }),
                  let nearRoman = entries[near].romanPage.flatMap(ContentsBuilder.romanValue), let nearPage = made[near].page else { continue }
            let page = nearPage + roman - nearRoman
            if page >= 0, page < firstBody, !contents.contains(page) { made[index].page = page }
        }
        // A row without a printed page (a Part heading) goes where the next entry with one goes; a row whose printed
        // page couldn't be placed, or with nothing after it (the next volume's chapters), is left out.
        var next: MadeEntry?
        for index in made.indices.reversed() {
            let printed = !entries[index].pageOptions.isEmpty || entries[index].romanPage != nil
            if made[index].page == nil, !printed, let next { made[index].page = next.page; made[index].point = next.point }
            if made[index].page != nil { next = made[index] }
        }
        // The Contents rows become links to where their entries go (a row the PDF links itself keeps its own link).
        var rowLinks: [ReferenceLink] = []
        let ownLinks = contents.reduce(into: [Int: [CGRect]]()) { found, page in found[page] = reader.linkRects(on: page) }
        for (entry, place) in zip(entries, made) {
            guard let target = place.page, !entry.rect.isEmpty else { continue }
            let rect = entry.rect.insetBy(dx: -2, dy: -1)
            if ownLinks[entry.contentsPage]?.contains(where: { $0.intersects(rect) }) == true { continue }
            let box = reader.box(of: target)
            rowLinks.append(ReferenceLink(page: entry.contentsPage, rect: rect, kind: .section, targetPage: target,
                                          targetPoint: place.point ?? CGPoint(x: box.minX, y: box.maxY)))
        }
        made.removeAll { $0.page == nil }
        // 4. Merged with the PDF's own, if it has one.
        let own = reader.ownContents()
        // An own entry whose page holds its title (in its text) is right.
        let merged = own.isEmpty ? nil : ContentsBuilder.merge(made: made, own: own) { entry in
            guard let page = entry.page, !contents.contains(page) else { return false }
            var key = ContentsBuilder.fold(entry.title)
            while let first = key.first, first.isNumber { key.removeFirst() }
            key = String(key.prefix(ContentsBuilder.titleKey))
            return key.count >= 4 && foldedText(page).contains(key)
        }
        return Result(made: made, contentsPages: contents, contentsLabels: contents.map { labels[$0] ?? "\($0 + 1)" },
                      merged: merged, seconds: Date().timeIntervalSince(start), rowLinks: rowLinks)
    }

    /// No printed Contents page: a table of contents from the headings, unless the PDF has one of its own worth
    /// keeping (most of its titles real ones, not "CBO9780511721700.003"). Every page is read.
    private static func fromHeadings(_ reader: Reader, count: Int, start: Date, stop: () -> Bool) -> Result? {
        guard !ContentsBuilder.isUsableOwn(reader.ownContents()) else { return nil }
        var pages: [HeadingPage] = []
        for index in 0..<count {
            if stop() { return nil }
            pages.append(reader.headingPage(index))
        }
        let made = HeadingFinder.entries(in: pages)
        guard !made.isEmpty else { return nil }
        return Result(made: made, contentsPages: [], contentsLabels: [], merged: nil, seconds: Date().timeIntervalSince(start),
                      rowLinks: [], fromHeadings: true)
    }

    /// Pages of a throwaway document, opened again after every 20 pages whose rows or text were read. A page in
    /// `skipping` has no text and no rows; `looking` hears of a page before its text or rows are asked for.
    private final class Reader {
        let url: URL
        private var document: PDFDocument?
        private var closeLooks = 0
        private var rowCache: [Int: [ContentsRow]] = [:]
        private let skipping: Set<Int>
        private let looking: (Int) -> Void

        init(url: URL, skipping: Set<Int>, looking: @escaping (Int) -> Void) {
            self.url = url
            self.skipping = skipping
            self.looking = looking
            document = PDFDocument(url: url)
        }

        var pageCount: Int? { document?.pageCount }

        func label(of index: Int) -> String? { document?.page(at: index)?.label }
        /// A page's text; reading it counts as a close look (PDFKit keeps the page's text layout until the document goes).
        func text(of index: Int) -> String {
            guard !skipping.contains(index) else { return "" }
            look(at: index)
            return autoreleasepool { document?.page(at: index)?.string ?? "" }
        }
        func box(of index: Int) -> CGRect { document?.page(at: index)?.bounds(for: .cropBox) ?? .zero }

        private func look(at index: Int) {
            looking(index)
            closeLooks += 1
            if closeLooks % ReferenceReading.reopenEvery == 0, let again = autoreleasepool(invoking: { PDFDocument(url: url) }) {
                document = again
            }
        }

        func rows(of index: Int) -> [ContentsRow] {
            if let known = rowCache[index] { return known }
            guard !skipping.contains(index) else { return [] }
            look(at: index)
            let rows: [ContentsRow] = autoreleasepool {
                guard let page = document?.page(at: index) else { return [] }
                return ContentsBuilder.rows(from: ContentsReading.pieces(of: page))
            }
            rowCache[index] = rows
            return rows
        }

        /// A page's line pieces with their type, for its headings.
        func headingPage(_ index: Int) -> HeadingPage {
            let page = document?.page(at: index)
            let box = page?.bounds(for: .cropBox) ?? .zero
            guard !skipping.contains(index) else { return HeadingPage(index: index, box: box, label: page?.label, pieces: []) }
            look(at: index)
            return autoreleasepool {
                guard let page = document?.page(at: index) else { return HeadingPage(index: index, box: box, label: nil, pieces: []) }
                return HeadingPage(index: index, box: page.bounds(for: .cropBox), label: page.label,
                                   pieces: ContentsReading.headingPieces(of: page))
            }
        }

        /// Where the page's own links are (page space).
        func linkRects(on index: Int) -> [CGRect] {
            guard let page = document?.page(at: index) else { return [] }
            return page.annotations.filter { $0.type == "Link" }.map(\.bounds)
        }

        func ownContents() -> [OwnEntry] {
            guard let document else { return [] }
            return ContentsReading.ownContents(of: document)
        }
    }

    /// A page's lines as PDFKit gives them: the text of each (through its ranges into `page.string`) and its rect.
    nonisolated static func pieces(of page: PDFPage) -> [ContentsPiece] {
        guard let all = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        let text = (page.string ?? "") as NSString
        var pieces: [ContentsPiece] = []
        for line in all.selectionsByLine() {
            let rect = line.bounds(for: page)
            guard !rect.isNull, !rect.isEmpty, rect.minX.isFinite else { continue }   // asking such a line for text can crash
            var parts: [String] = []
            for index in 0..<line.numberOfTextRanges(on: page) {
                let range = line.range(at: index, on: page)
                // PDFKit can give a range with a negative length (seen on one of the owner's books): skip it.
                guard range.location != NSNotFound, range.location >= 0, range.length > 0,
                      range.length <= text.length - range.location else { continue }
                parts.append(text.substring(with: range))
            }
            let joined = parts.joined().replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            if !joined.isEmpty { pieces.append(ContentsPiece(text: joined, rect: rect)) }
        }
        return pieces
    }

    /// A page's lines as PDFKit gives them, with their type: the size most of the letters have and whether most are
    /// bold (by the font's name, which PDFKit often gives as "Helvetica" for papers' fonts, or its traits). A line
    /// holding a picture's character (an OCR'd page's scan) is placed by its text alone: with the picture it's as big
    /// as the page.
    nonisolated static func headingPieces(of page: PDFPage) -> [HeadingPiece] {
        guard let all = page.selection(for: page.bounds(for: .cropBox)), let attributed = page.attributedString else { return [] }
        let text = attributed.string as NSString
        func usable(_ range: NSRange) -> Bool {
            range.location != NSNotFound && range.location >= 0 && range.length > 0 && range.length <= text.length - range.location
        }
        var pieces: [HeadingPiece] = []
        for line in all.selectionsByLine() {
            let rect = line.bounds(for: page)
            guard !rect.isNull, !rect.isEmpty, rect.minX.isFinite else { continue }   // asking such a line for text can crash
            var parts: [String] = []
            var sizes: [CGFloat: Int] = [:]
            var bold = 0, letters = 0
            for index in 0..<line.numberOfTextRanges(on: page) {
                let range = line.range(at: index, on: page)
                guard usable(range) else { continue }
                parts.append(text.substring(with: range))
                attributed.enumerateAttribute(.font, in: range) { value, run, _ in
                    guard let font = value as? NSFont else { return }
                    let count = text.substring(with: run).filter { !$0.isWhitespace }.count
                    sizes[(font.pointSize * 2).rounded() / 2, default: 0] += count
                    if isBold(font) { bold += count }
                    letters += count
                }
            }
            var joined = parts.joined().replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            var place = rect
            if joined.contains("\u{FFFC}") {
                joined = joined.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces)
                var textRect = CGRect.null
                for index in 0..<line.numberOfTextRanges(on: page) {
                    let range = line.range(at: index, on: page)
                    guard usable(range) else { continue }
                    var start = range.location
                    let end = range.location + range.length
                    while start < end {
                        let character = text.character(at: start)
                        if character == 0xFFFC || character == 0x20 || character == 0x0A { start += 1; continue }
                        var stop = start
                        while stop < end, text.character(at: stop) != 0xFFFC { stop += 1 }
                        if let piece = page.selection(for: NSRange(location: start, length: stop - start)) {
                            let bounds = piece.bounds(for: page)
                            if !bounds.isNull, !bounds.isEmpty, bounds.minX.isFinite { textRect = textRect.union(bounds) }
                        }
                        start = stop
                    }
                }
                guard !textRect.isNull else { continue }
                place = textRect
            }
            guard !joined.isEmpty else { continue }
            let size = sizes.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? 0
            pieces.append(HeadingPiece(text: joined, rect: place, size: size, bold: letters > 0 && bold * 2 > letters))
        }
        return pieces
    }

    /// Whether a font is bold: its name says so ("Times-Bold", "CMBX10", "NimbusRomNo9L-Medi"), or its traits.
    nonisolated static func isBold(_ font: NSFont) -> Bool {
        let name = font.fontName.lowercased()
        if ["bold", "-bd", "bx", "black", "heavy", "semibold", "demi", "-sb", "medi"].contains(where: name.contains) { return true }
        return font.fontDescriptor.symbolicTraits.contains(.bold)
    }

    /// The PDF's own table of contents, flattened in order: title, depth, page and point (nil: the page's top).
    nonisolated static func ownContents(of document: PDFDocument) -> [OwnEntry] {
        var entries: [OwnEntry] = []
        func walk(_ item: PDFOutline, depth: Int) {
            for index in 0..<item.numberOfChildren {
                guard let child = item.child(at: index) else { continue }
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                var page: Int?, point: CGPoint?
                if let target = destination?.page {
                    let found = document.index(for: target)
                    page = found == NSNotFound ? nil : found
                    if let spot = destination?.point, spot.y != kPDFDestinationUnspecifiedValue, spot.y.isFinite {
                        point = CGPoint(x: spot.x == kPDFDestinationUnspecifiedValue || !spot.x.isFinite ? 0 : spot.x, y: spot.y)
                    }
                }
                entries.append(OwnEntry(title: child.label ?? "", depth: depth, page: page, point: point))
                walk(child, depth: depth + 1)
            }
        }
        if let root = document.outlineRoot { walk(root, depth: 0) }
        return entries
    }
}
