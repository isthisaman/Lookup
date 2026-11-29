import Foundation
import PDFKit
import Vision

/// Reading a scanned book's pages: rendering, Vision, and the job that writes the text copy. All of this runs in the
/// reading helper (`OCRHelper`), a second process of Lookup's own executable, so Lookup itself never loads Vision
/// (it adds ~80–90 MB while reading and keeps ~20–30 MB afterwards). Nothing here touches the main actor.
enum OCREngine {
    /// Scale of the picture Vision reads (2.5 ≈ 180 dpi), and the most pixels it may have.
    nonisolated static let renderScale: CGFloat = 2.5
    nonisolated static let maxPixels: CGFloat = 10_000_000

    /// What the copy and its words are stamped with, so a later change to the reading is known.
    nonisolated static let formatVersion = 1
    nonisolated static let layoutVersion = 1
    nonisolated static var engineDescription: String {
        "Vision VNRecognizeTextRequest r3 accurate \(renderScale)x; macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    // MARK: One page

    /// The page as shown (crop box, rotation applied), in grey, and how many pixels per point.
    nonisolated static func render(_ page: CGPDFPage, cropBox: CGRect, rotation: Int) -> (image: CGImage, scale: CGFloat)? {
        let shown = OCRLayout.shownSize(box: cropBox, rotation: rotation)
        guard shown.width > 0, shown.height > 0 else { return nil }
        let scale = min(renderScale, sqrt(maxPixels / (shown.width * shown.height)))
        let width = Int(shown.width * scale), height = Int(shown.height * scale)
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.concatenate(OCRLayout.pageToShown(box: cropBox, rotation: rotation))
        context.clip(to: cropBox)
        context.drawPDFPage(page)
        return context.makeImage().map { ($0, scale) }
    }

    /// Vision's words on `image` (the page as shown), with their boxes back in page space, in reading order.
    nonisolated static func recognise(_ image: CGImage, cropBox: CGRect, rotation: Int, languages: [String],
                                      customWords: [String]) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.revision = VNRecognizeTextRequestRevision3
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = false   // math pages confuse it
        let supported = (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
        request.recognitionLanguages = pick(languages, from: supported)
        if !customWords.isEmpty { request.customWords = customWords }
        try VNImageRequestHandler(cgImage: image).perform([request])

        // Words, lines and their order are worked out in the page as shown (a turned page's lines run down the
        // page), and moved to page space at the end.
        let shown = OCRLayout.shownSize(box: cropBox, rotation: rotation)
        var lines: [OCRLine] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let string = candidate.string
            var words: [OCRWord] = []
            var index = string.startIndex
            while let start = string[index...].firstIndex(where: { !$0.isWhitespace }) {
                let end = string[start...].firstIndex(where: \.isWhitespace) ?? string.endIndex
                if let normalized = try? candidate.boundingBox(for: start..<end)?.boundingBox {
                    words.append(OCRWord(text: String(string[start..<end]),
                                         box: CGRect(x: normalized.minX * shown.width, y: normalized.minY * shown.height,
                                                     width: normalized.width * shown.width, height: normalized.height * shown.height)))
                }
                index = end
            }
            if !words.isEmpty { lines += OCRLayout.splitAtGaps(OCRLine(words: words)) }
        }
        let toPage = OCRLayout.pageToShown(box: cropBox, rotation: rotation).inverted()
        return OCRLayout.readingOrder(lines).map {
            OCRLine(words: $0.words.map { OCRWord(text: $0.text, box: $0.box.applying(toPage).standardized) })
        }
    }

    /// Vision's codes for the wanted languages (`"de"` finds `"de-DE"`), English always included.
    nonisolated static func pick(_ wanted: [String], from supported: [String]) -> [String] {
        var picked: [String] = []
        for language in wanted + ["en-US"] {
            let code = language.replacingOccurrences(of: "_", with: "-")
            let match = supported.first { $0.caseInsensitiveCompare(code) == .orderedSame }
                ?? supported.first { $0.lowercased().hasPrefix(code.lowercased().prefix(2) + "-") || $0.lowercased() == code.lowercased().prefix(2) }
            if let match, !picked.contains(match) { picked.append(match) }
        }
        return picked.isEmpty ? ["en-US"] : picked
    }

    /// A page's own text, carried over word by word. Boxes come from selection bounds: `characterBounds(at:)` was
    /// wrong for ~97% of words (Plans/ocr.md, step 0). The text is never asked of a `PDFSelection` (`string`
    /// crashed inside CoreGraphics on some pages): it comes from `page.string`.
    nonisolated static func ownText(of page: PDFPage) -> [OCRLine] {
        guard let all = page.selection(for: page.bounds(for: .mediaBox)) else { return [] }
        let text = (page.string ?? "") as NSString
        var lines: [OCRLine] = []
        for line in all.selectionsByLine() {
            let bounds = line.bounds(for: page)
            guard !bounds.isNull, !bounds.isEmpty else { continue }
            var words: [OCRWord] = []
            for k in 0..<line.numberOfTextRanges(on: page) {
                let range = line.range(at: k, on: page)
                guard range.location != NSNotFound, NSMaxRange(range) <= text.length else { continue }
                var index = range.location
                while index < NSMaxRange(range) {
                    let rest = NSRange(location: index, length: NSMaxRange(range) - index)
                    let word = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: [], range: rest)
                    guard word.location != NSNotFound else { break }
                    let after = NSRange(location: word.location, length: NSMaxRange(range) - word.location)
                    let space = text.rangeOfCharacter(from: .whitespacesAndNewlines, options: [], range: after)
                    let end = space.location == NSNotFound ? NSMaxRange(range) : space.location
                    let wordRange = NSRange(location: word.location, length: end - word.location)
                    if let box = page.selection(for: wordRange)?.bounds(for: page), !box.isNull, !box.isEmpty {
                        words.append(OCRWord(text: text.substring(with: wordRange), box: box))
                    }
                    index = end
                }
            }
            if !words.isEmpty { lines.append(OCRLine(words: words)) }
        }
        return lines
    }

    /// One page's text: its own if it has some, else read from its picture.
    nonisolated static func read(page index: Int, of document: PDFDocument, cgDocument: CGPDFDocument,
                                 languages: [String], customWords: [String]) -> OCRPageText {
        guard let page = document.page(at: index) else { return OCRPageText(page: index, source: .none, lines: []) }
        if OCRLayout.letterCount(page.string ?? "") >= OCRLayout.minimumLetters {
            return OCRPageText(page: index, source: .own, lines: ownText(of: page))
        }
        guard let cgPage = cgDocument.page(at: index + 1),
              let (image, _) = render(cgPage, cropBox: page.bounds(for: .cropBox), rotation: page.rotation),
              let lines = try? recognise(image, cropBox: page.bounds(for: .cropBox), rotation: page.rotation,
                                         languages: languages, customWords: customWords), !lines.isEmpty
        else { return OCRPageText(page: index, source: .none, lines: []) }
        return OCRPageText(page: index, source: .recognised, lines: lines)
    }

    /// Words from the book's table of contents (titles, 4+ letters), which Vision then reads more readily.
    nonisolated static func contentsWords(of document: PDFDocument, limit: Int = 300) -> [String] {
        var words: [String] = []
        var seen = Set<String>()
        func walk(_ item: PDFOutline) {
            for i in 0..<item.numberOfChildren {
                guard let child = item.child(at: i), words.count < limit else { return }
                for word in (child.label ?? "").split(whereSeparator: { !$0.isLetter }) where word.count >= 4 {
                    if seen.insert(word.lowercased()).inserted { words.append(String(word)) }
                }
                walk(child)
            }
        }
        if let root = document.outlineRoot { walk(root) }
        return words
    }
}

// MARK: - Files of one book

/// Where one book's text lives in the store folder: the copy, its words, and the journal while reading.
struct OCRFiles: Sendable {
    let folder: URL
    let id: String
    nonisolated var copy: URL { folder.appendingPathComponent("\(id).pdf") }
    nonisolated var words: URL { folder.appendingPathComponent("\(id).words") }
    nonisolated var journal: URL { folder.appendingPathComponent("\(id).journal") }
    nonisolated var all: [URL] { [copy, words, journal] }
}

/// The pages read so far, one JSON line each, appended as each page is read: stopping, closing or quitting loses
/// nothing, and a later run carries on. A half-written last line (the process ended mid-write) is ignored.
enum OCRJournal {
    nonisolated static func read(_ url: URL) -> [Int: OCRPageText] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        var pages: [Int: OCRPageText] = [:]
        let decoder = JSONDecoder()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            if let page = try? decoder.decode(OCRPageText.self, from: Data(line)) { pages[page.page] = page }
        }
        return pages
    }

    nonisolated static func append(_ page: OCRPageText, to url: URL) throws {
        var data = try JSONEncoder().encode(page)
        data.append(UInt8(ascii: "\n"))
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)   // one write per line
    }
}

/// The words of every page, kept compressed beside the copy, so a later fix to the reading order or the placement
/// can write the copy again without reading the book again.
enum OCRWords {
    nonisolated static func write(_ pages: [OCRPageText], to url: URL) throws {
        let json = try JSONEncoder().encode(pages)
        try (json as NSData).compressed(using: .zlib).write(to: url, options: .atomic)
    }

    nonisolated static func read(_ url: URL) -> [OCRPageText]? {
        guard let data = try? NSData(contentsOf: url).decompressed(using: .zlib) else { return nil }
        return try? JSONDecoder().decode([OCRPageText].self, from: data as Data)
    }
}

// MARK: - The reading helper

/// Lookup's executable started with `--ocr-helper <job JSON>` reads one book and exits: it never starts the app.
/// It prints `progress <done> <total>` after each page, then `finished` (or `error <message>`), on stdout.
enum OCRHelper {
    struct Job: Codable, Sendable {
        var source: String       // the original PDF
        var folder: String       // the store folder
        var id: String           // the book's id there
        var languages: [String]  // wanted recognition languages besides English
    }

    nonisolated static let flag = "--ocr-helper"

    /// Call first thing in `main`: if this process is a reading helper, it reads and exits here.
    nonisolated static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard let at = arguments.firstIndex(of: flag), at + 1 < arguments.count else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let data = arguments[at + 1].data(using: .utf8), let job = try? JSONDecoder().decode(Job.self, from: data) else {
            print("error the job couldn't be read"); exit(2)
        }
        do {
            try run(job, progress: { done, total in print("progress \(done) \(total)") })
            print("finished")
            exit(0)
        } catch {
            print("error \(error.localizedDescription)")
            exit(1)
        }
    }

    enum JobError: LocalizedError {
        case cannotOpen(String)
        var errorDescription: String? {
            switch self { case .cannotOpen(let path): "Couldn't open \((path as NSString).lastPathComponent)" }
        }
    }

    /// Reads every page not in the journal yet, then writes the copy and the words and removes the journal.
    nonisolated static func run(_ job: Job, progress: (Int, Int) -> Void) throws {
        let source = URL(fileURLWithPath: job.source)
        let files = OCRFiles(folder: URL(fileURLWithPath: job.folder), id: job.id)
        try FileManager.default.createDirectory(at: files.folder, withIntermediateDirectories: true)
        guard let first = PDFDocument(url: source) else { throw JobError.cannotOpen(job.source) }
        let count = first.pageCount
        let customWords = OCREngine.contentsWords(of: first)
        let geometry = (0..<count).map { i -> OCRWriter.PageGeometry in
            let page = first.page(at: i)
            return OCRWriter.PageGeometry(mediaBox: page?.bounds(for: .mediaBox) ?? .zero,
                                          cropBox: page?.bounds(for: .cropBox) ?? .zero, rotation: page?.rotation ?? 0)
        }
        var pages = OCRJournal.read(files.journal)
        progress(pages.count, count)
        // A private copy of the file (no page colours, no highlights), reopened every 20 pages so decoded scans
        // don't pile up.
        var document: PDFDocument? = first
        var cgDocument = CGPDFDocument(source as CFURL)
        var sinceReopen = 0
        for index in 0..<count where pages[index] == nil {
            if sinceReopen == 20 {
                document = nil; cgDocument = nil
                document = PDFDocument(url: source); cgDocument = CGPDFDocument(source as CFURL)
                sinceReopen = 0
            }
            guard let document, let cgDocument, document.pageCount == count else { throw JobError.cannotOpen(job.source) }
            let page = autoreleasepool {
                OCREngine.read(page: index, of: document, cgDocument: cgDocument, languages: job.languages, customWords: customWords)
            }
            try OCRJournal.append(page, to: files.journal)
            pages[index] = page
            sinceReopen += 1
            progress(pages.count, count)
        }
        let ordered = (0..<count).map { pages[$0] }
        let temporary = files.folder.appendingPathComponent("\(job.id).pdf.writing")
        try? FileManager.default.removeItem(at: temporary)
        try OCRWriter.write(geometry: geometry, text: ordered, to: temporary)
        try OCRWords.write(ordered.compactMap { $0 }, to: files.words)
        try? FileManager.default.removeItem(at: files.copy)
        try FileManager.default.moveItem(at: temporary, to: files.copy)
        try? FileManager.default.removeItem(at: files.journal)
    }
}
