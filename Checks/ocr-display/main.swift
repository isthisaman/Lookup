import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for showing a scanned book through its text copy: the copy's pages look exactly like the
// original's (its scan drawn underneath, the ink annotation copied), turned and cropped pages included; structure comes
// from the original (page labels, contents); links move to the copy's pages; a jump to the original's page lands on the
// copy's; and a copy that's let go unregisters its scan. Uses its own folder (never a real store).
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let source = URL(fileURLWithPath: CommandLine.arguments[2])
try? FileManager.default.removeItem(at: out)
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
do { try OCRHelper.run(OCRHelper.Job(source: source.path, folder: out.path, id: "book", languages: [])) { _, _ in } }
catch { print("FAIL  reading the test book: \(error)"); exit(1) }
let copyURL = OCRFiles(folder: out, id: "book").copy

/// The page drawn as PDFKit draws it for the view (crop box, rotation), on blue, at 1 pixel per point.
func pixels(_ page: PDFPage) -> [UInt8] {
    let shown = OCRLayout.shownSize(box: page.bounds(for: .cropBox), rotation: page.rotation)
    let w = Int(shown.width), h = Int(shown.height)
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    page.draw(with: .cropBox, to: ctx)
    return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let registeredBefore = ScanSources.count
    let original = PDFDocument(url: source)!
    original.delegate = ThemedPages.shared   // as AppDelegate.loadDocument does
    guard let copy = OCRCopy.open(copyURL, of: original) else { print("FAIL  the copy opens"); exit(1) }
    check("the copy knows its original; the original is its own", copy.structure === original && copy.isTextCopy
          && original.structure === original && !original.isTextCopy)
    check("its scan is registered for drawing", ScanSources.count == registeredBefore + 1)
    check("its pages are themed pages (page colours, highlights)", copy.page(at: 0) is ThemedPage)

    // Structure from the original.
    check("printed page numbers come from the original (i, ii, then 1…)", copy.pageLabel(at: 0) == "i" && copy.pageLabel(at: 1) == "ii"
          && copy.pageLabel(at: 2) == "1" && copy.pageLabel(at: 9) == "8", "\((0..<10).map { copy.pageLabel(at: $0) ?? "-" })")
    check("the contents come from the original", ContentsState(document: copy.structure).root?.numberOfChildren == 3)
    check("a turned page is turned in the copy too", copy.page(at: 3)?.rotation == 90 && copy.page(at: 0)?.rotation == 0)
    let link = copy.page(at: 0)?.annotations.first { $0.type == "Link" }
    check("the link is copied, pointing at the copy's page", link?.destination?.page === copy.page(at: 2), "\(String(describing: link))")
    check("the Ink annotation is copied", copy.page(at: 2)?.annotations.contains { $0.type == "Ink" } == true)

    // The copy looks exactly like the original.
    for index in [0, 1, 2, 3, 4, 6, 9] {
        let a = pixels(original.page(at: index)!), b = pixels(copy.page(at: index)!)
        var differing = 0
        for k in stride(from: 0, to: min(a.count, b.count), by: 4)
        where abs(Int(a[k]) - Int(b[k])) + abs(Int(a[k + 1]) - Int(b[k + 1])) + abs(Int(a[k + 2]) - Int(b[k + 2])) > 24 { differing += 1 }
        check("page \(index + 1) drawn from the copy looks like the original's", a.count == b.count && differing * 1000 < a.count / 4,
              "\(differing) of \(a.count / 4) pixels differ")
    }
    let realText = pixels(copy.page(at: 5)!), realOriginal = pixels(original.page(at: 5)!)
    check("the page with real text: unchanged too", realText == realOriginal)

    // Jumps from the original's contents land on the copy's page.
    let destination = PDFDestination(page: original.page(at: 3)!, at: NSPoint(x: 100, y: 500))
    check("a destination moves to the copy's page, same point", OCRCopy.moved(destination, from: original, to: copy).page === copy.page(at: 3)
          && OCRCopy.moved(destination, from: original, to: copy).point == NSPoint(x: 100, y: 500))
    let view = ReaderView(frame: NSRect(x: 0, y: 0, width: 600, height: 800))
    view.document = copy
    view.go(to: PDFDestination(page: original.page(at: 6)!, at: NSPoint(x: 0, y: 700)))
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    check("the page view goes to the copy's page for a destination on the original's", view.currentPage === copy.page(at: 6),
          "current \(view.currentPage.map { copy.index(for: $0) } ?? -1)")
    view.document = nil
}

// A copy that's let go unregisters its scan (so the original's pages aren't held for nothing).
MainActor.assumeIsolated {
    let before = ScanSources.count
    autoreleasepool {
        let original = PDFDocument(url: source)!
        _ = OCRCopy.open(copyURL, of: original)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    check("a copy let go unregisters its scan", ScanSources.count <= before, "registered \(ScanSources.count), before \(before)")
}

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
