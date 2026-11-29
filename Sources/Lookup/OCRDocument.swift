import Foundation
import PDFKit
import os

// Showing a scanned book through its text copy (Plans/ocr.md, "One rule"): the file is the original, what's displayed
// is the copy, structure (contents, page labels, links, annotations) comes from the original. Page indices and
// page-space points are the same in both, so positions, bookmarks and highlights need no change.

extension PDFDocument {
    /// The document whose structure this one shows: for a text copy, its original; otherwise itself.
    var structure: PDFDocument {
        (objc_getAssociatedObject(self, &OCRCopy.structureKey) as? PDFDocument) ?? self
    }

    /// Whether this is the text copy of a scanned book.
    var isTextCopy: Bool { structure !== self }

    /// A page's printed number, from the document whose structure this one shows.
    func pageLabel(at index: Int) -> String? { structure.page(at: index)?.label }
}

/// The originals that text copies draw underneath their invisible text, found from a copy page's CoreGraphics page
/// (thread-safe: PDFKit draws page tiles on background threads, where PDFKit objects mustn't be asked anything).
/// Each copy's entry goes when the copy document does.
enum ScanSources {
    private struct Source: @unchecked Sendable { let original: CGPDFDocument }   // CGPDFDocument is thread-safe
    private static let sources = OSAllocatedUnfairLock<[ObjectIdentifier: Source]>(initialState: [:])

    /// The original's page under `page` (a copy's page), or nil if `page` isn't a copy's.
    nonisolated static func original(under page: PDFPage) -> CGPDFPage? {
        guard let reference = page.pageRef, let document = reference.document else { return nil }
        let id = ObjectIdentifier(document)
        guard let source = sources.withLock({ $0[id] }) else { return nil }
        return source.original.page(at: reference.pageNumber)
    }

    /// How many copies are registered (checks).
    nonisolated static var count: Int { sources.withLock { $0.count } }

    @MainActor
    static func register(copy: PDFDocument, original: PDFDocument) {
        guard let copyReference = copy.documentRef, let originalReference = original.documentRef else { return }
        let id = ObjectIdentifier(copyReference)
        let source = Source(original: originalReference)
        sources.withLock { $0[id] = source }
        objc_setAssociatedObject(copy, &tokenKey, Token(id: id), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// Lives as long as its copy document; unregisters the copy when it goes.
    private final class Token: NSObject {
        let id: ObjectIdentifier
        init(id: ObjectIdentifier) { self.id = id }
        deinit { let id = id; ScanSources.sources.withLock { _ = $0.removeValue(forKey: id) } }
    }
    nonisolated(unsafe) private static var tokenKey = 0
}

@MainActor
enum OCRCopy {
    nonisolated(unsafe) static var structureKey = 0

    /// Opens the text copy at `url` of `original`, ready to be shown: its pages draw the original's scan under their
    /// text (page colours and highlights as usual), turned like the original's, with the original's links and other
    /// annotations. Nil if it doesn't match the original page for page.
    static func open(_ url: URL, of original: PDFDocument) -> PDFDocument? {
        guard let copy = PDFDocument(url: url), copy.pageCount == original.pageCount else { return nil }
        copy.delegate = ThemedPages.shared
        objc_setAssociatedObject(copy, &structureKey, original, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        ScanSources.register(copy: copy, original: original)
        guard let originalReference = original.documentRef else { return copy }
        // Only pages that need it are touched (most scans have no rotation and no annotations): CoreGraphics tells
        // which, without PDFKit making a page object for every page.
        for number in 1...max(1, originalReference.numberOfPages) {
            guard let cgPage = originalReference.page(at: number) else { continue }
            let index = number - 1
            if cgPage.rotationAngle % 360 != 0, let page = copy.page(at: index), let source = original.page(at: index) {
                page.rotation = source.rotation
            }
            var annotations: CGPDFArrayRef?
            if let dictionary = cgPage.dictionary, CGPDFDictionaryGetArray(dictionary, "Annots", &annotations),
               let annotations, CGPDFArrayGetCount(annotations) > 0 {
                copyAnnotations(of: index, from: original, to: copy)
            }
        }
        return copy
    }

    /// The original's annotations on page `index` (links with their targets moved to the copy's pages, Ink and the
    /// like as they are), so they still show and work. Popups and form fields aren't copied.
    private static func copyAnnotations(of index: Int, from original: PDFDocument, to copy: PDFDocument) {
        guard let source = original.page(at: index), let target = copy.page(at: index) else { return }
        for annotation in source.annotations where annotation.type != "Popup" && annotation.type != "Widget" {
            guard let duplicate = annotation.copy() as? PDFAnnotation else { continue }
            if let destination = annotation.destination {
                duplicate.destination = moved(destination, from: original, to: copy)
            }
            if let goTo = annotation.action as? PDFActionGoTo {
                duplicate.action = PDFActionGoTo(destination: moved(goTo.destination, from: original, to: copy))
            }
            target.addAnnotation(duplicate)
        }
    }

    /// The same place (page index, point, zoom) on `copy`'s page.
    static func moved(_ destination: PDFDestination, from original: PDFDocument, to copy: PDFDocument) -> PDFDestination {
        guard let page = destination.page, page.document === original, let mapped = copy.page(at: original.index(for: page)) else {
            return destination
        }
        let moved = PDFDestination(page: mapped, at: destination.point)
        moved.zoom = destination.zoom
        return moved
    }
}
