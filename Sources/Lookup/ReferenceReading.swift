import Foundation
import PDFKit

// Reading a book for its links (ReferenceFinder.swift has the rules): off the main thread, from a throwaway
// PDFDocument of the file, reopened every 20 pages as ⌘F's PageText does (PDFKit keeps every page's text layout it
// made until its document goes: ~300 MB for a 500-page book). Text comes from `page.string`, places from selection
// bounds (`characterBounds(at:)` is off on OCR'd text), never `PDFSelection.string` (it crashed inside PDFKit on some
// pages).

enum ReferenceReading {
    /// How often the throwaway document is opened again.
    static let reopenEvery = 20

    struct Result: Sendable {
        var links: [ReferenceLink]
        var counts: ReferenceCounts
        var seconds: Double
    }

    /// Finds the links of the PDF at `url`. `keepOwnLinks`: none where the PDF has its own (off only for the developer
    /// tool, which compares the two). `stop` is asked between pages. Nil if the file can't be read or `stop` said so.
    /// `outline`: the table of contents sections go to (Lookup's, when it made one); nil: the PDF's own.
    nonisolated static func read(_ url: URL, keepOwnLinks: Bool = true, outline given: [ReferenceOutlineEntry]? = nil,
                                 stop: () -> Bool = { false }) -> Result? {
        let start = Date()
        guard var document = PDFDocument(url: url) else { return nil }
        let finder = ReferenceFinder(outline: given ?? outline(of: document))
        for index in 0..<document.pageCount {
            if stop() { return nil }
            if index > 0, index % reopenEvery == 0, let again = autoreleasepool(invoking: { PDFDocument(url: url) }) {
                document = again
            }
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let own = keepOwnLinks ? page.annotations.filter { $0.type == "Link" }.map(\.bounds) : []
                finder.add(ReferencePage(index: index, text: page.string ?? "", box: page.bounds(for: .cropBox), links: own,
                                         bounds: { range in bounds(of: range, on: page) }))
            }
        }
        let links = finder.links()
        return Result(links: links, counts: finder.counts, seconds: Date().timeIntervalSince(start))
    }

    /// Where a range of a page's text is on the page (page space): its selection's bounds, nil for none.
    nonisolated static func bounds(of range: NSRange, on page: PDFPage) -> CGRect? {
        guard range.length > 0, let selection = page.selection(for: range) else { return nil }
        let rect = selection.bounds(for: page)
        return rect.isNull || rect.isEmpty || !rect.minX.isFinite ? nil : rect
    }

    /// Every table of contents entry, in order, with where it goes.
    nonisolated static func outline(of document: PDFDocument) -> [ReferenceOutlineEntry] {
        var entries: [ReferenceOutlineEntry] = []
        func walk(_ item: PDFOutline) {
            for index in 0..<item.numberOfChildren {
                guard let child = item.child(at: index) else { continue }
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let destination, let page = destination.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound {
                        let point = destination.point
                        let box = page.bounds(for: .cropBox)
                        let unspecified = kPDFDestinationUnspecifiedValue
                        let spot: CGPoint? = point.y == unspecified || !point.y.isFinite ? nil
                            : CGPoint(x: point.x == unspecified || !point.x.isFinite ? box.minX : point.x, y: point.y)
                        entries.append(ReferenceOutlineEntry(title: child.label ?? "", page: pageIndex, point: spot))
                    }
                }
                walk(child)
            }
        }
        if let root = document.outlineRoot { walk(root) }
        return entries
    }
}
