import AppKit
import PDFKit
@testable import Lookup

launchStart = CFAbsoluteTimeGetCurrent()
var failures = 0
@MainActor func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}
let dir = CommandLine.arguments[1]

MainActor.assumeIsolated {
    let doc = PDFDocument(url: URL(fileURLWithPath: "\(dir)/toc.pdf"))!
    let state = ContentsState(document: doc)
    check("outline found", state.root != nil)
    check("all 23 entries indexed", state.index.count == 23, "\(state.index.count)")
    @MainActor func at(_ page: Int, _ y: CGFloat) -> String { state.index.entry(page: page, y: y)?.displayLabel ?? "nil" }
    let cases: [(Int, CGFloat, String)] = [
        (0, 700, "Preface"), (1, 100, "Preface"),
        (2, 792, "Chapter 1"),            // part 1 and chapter 1 start at the same spot: the deeper one wins
        (2, 500, "Chapter 1"), (7, 100, "Chapter 1"),
        (8, 790, "Chapter 2"), (8, 401, "Chapter 2"), (8, 400, "Section A (heading low on the page)"),
        (9, 700, "Section A (heading low on the page)"),
        (10, 792, "Section B"), (10, 500, "Section B"), (10, 399, "Section C"),
        (20, 792, "Chapter 4"), (59, 700, "Index with extra whitespace"),
    ]
    for (page, y, expected) in cases {
        check("page \(page + 1) y \(Int(y)) → \(expected)", at(page, y) == expected, at(page, y))
    }
    check("above the first entry there is none", state.index.entry(page: -1, y: 0) == nil)

    // A PDF without an outline.
    let plain = ContentsState(document: PDFDocument(url: URL(fileURLWithPath: "\(dir)/../test-500.pdf"))!)
    check("no outline → root nil", plain.root == nil)
    check("no outline → empty index", plain.index.count == 0 && plain.index.entry(page: 3, y: 100) == nil)

    // A big outline: 3,060 entries.
    let big = PDFDocument(url: URL(fileURLWithPath: "\(dir)/toc-big.pdf"))!
    let t0 = CFAbsoluteTimeGetCurrent()
    let bigState = ContentsState(document: big)
    let t1 = CFAbsoluteTimeGetCurrent()
    let n = bigState.index.count
    let t2 = CFAbsoluteTimeGetCurrent()
    check("big outline indexed", n == 3060, "\(n)")
    print(String(format: "      outline root %.1f ms, index build %.1f ms", (t1 - t0) * 1000, (t2 - t1) * 1000))
    let t3 = CFAbsoluteTimeGetCurrent()
    var hits = 0
    for i in 0..<10_000 { if bigState.index.entry(page: i % 60, y: CGFloat(i % 792)) != nil { hits += 1 } }
    print(String(format: "      10,000 lookups %.2f ms", (CFAbsoluteTimeGetCurrent() - t3) * 1000))
    check("lookup in big outline", bigState.index.entry(page: 5, y: 780)?.displayLabel == "Section 6.1",
          bigState.index.entry(page: 5, y: 780)?.displayLabel ?? "nil")

    // Commands: the new shortcut is unique.
    let shortcuts = Commands.all.compactMap(\.defaultShortcut)
    check("default shortcuts are unique", Set(shortcuts).count == shortcuts.count)
    check("table of contents shortcut is ⌃⌘C", Commands.toggleContents.defaultShortcut.map { Shortcut(event: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .command], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{3}", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!) == $0 } == true)
}
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
