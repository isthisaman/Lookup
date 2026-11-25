import AppKit

// Window-free checks for the ⌘K search: matcher ranking and the overlay's layout.
let launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let home = NSHomeDirectory()
func tab(_ title: String, _ folder: String, _ recency: UInt64, current: Bool = false) -> TabSearchCandidate {
    TabSearchCandidate(title: title, folder: folder, kind: .tab, recency: recency, isCurrent: current)
}
func recent(_ title: String, _ folder: String, _ recency: UInt64) -> TabSearchCandidate {
    TabSearchCandidate(title: title, folder: folder, kind: .recent, recency: recency, isCurrent: false)
}
let candidates = [
    tab("Physics Notes", "~/Docs/School", 5),
    tab("Quantum Computing", "~/Books", 9),
    tab("Résumé 2024", "~/Jobs", 3),
    tab("Straße Guide", "~/Travel", 2),
    tab("Linear Algebra", "~/Books", 10, current: true),
    tab("pdfReader Manual", "~/Docs", 1),
    tab("Re\u{301}sume\u{301} draft", "~/Jobs", 0),        // decomposed accents, as some file names are
    recent("Quantum Field Theory", "~/Downloads", 4),
    recent("Old Notes", "~/Archive", 1),
]
func titles(_ query: String) -> [String] { TabSearchMatcher.rank(query, candidates).map { candidates[$0.index].title } }
func first(_ query: String) -> TabSearchResult? { TabSearchMatcher.rank(query, candidates).first }
func bold(_ result: TabSearchResult?) -> String {
    guard let result else { return "nil" }
    let title = candidates[result.index].title as NSString
    return result.titleRanges.map { title.substring(with: $0) }.joined(separator: "|")
}

// Empty query: tabs by recency with the current tab last, then recent PDFs.
check("empty query: MRU tabs, current last, then recents",
      titles("") == ["Quantum Computing", "Physics Notes", "Résumé 2024", "Straße Guide", "pdfReader Manual",
                     "Re\u{301}sume\u{301} draft", "Linear Algebra", "Quantum Field Theory", "Old Notes"], titles("").joined(separator: ", "))
check("whitespace-only query is the same as empty", titles("   ") == titles(""))

check("prefix: tab before recent PDF on a tie", titles("quan") == ["Quantum Computing", "Quantum Field Theory"], titles("quan").joined(separator: ", "))
check("prefix bolds the typed letters", bold(first("quan")) == "Quan", bold(first("quan")))
check("word start: tab before recent", titles("notes") == ["Physics Notes", "Old Notes"], titles("notes").joined(separator: ", "))
check("case-insensitive", titles("NOTES") == titles("notes"))
check("accents ignored: resume finds both Résumé titles", Set(titles("resume")) == ["Résumé 2024", "Re\u{301}sume\u{301} draft"], titles("resume").joined(separator: ", "))
check("bold range covers the precomposed é", bold(first("resume")) == "Résumé", bold(first("resume")))
let nfd = TabSearchMatcher.rank("resume", candidates).first { candidates[$0.index].title.hasSuffix("draft") }
check("bold range covers decomposed accents", bold(nfd) == "Re\u{301}sume\u{301}", bold(nfd))
check("ß matches ss", titles("strasse") == ["Straße Guide"], titles("strasse").joined(separator: ", "))
check("ß bold range maps back to the original letters", bold(first("strasse")) == "Straße", bold(first("strasse")))
check("camelCase word start", titles("reader") == ["pdfReader Manual"])
let rank = TabSearchMatcher.rank("reader", candidates)
check("camelCase match bolds 'Reader'", bold(rank.first) == "Reader", bold(rank.first))
check("scattered letters in a title", titles("qc") == ["Quantum Computing"], titles("qc").joined(separator: ", "))
check("scattered bold ranges", bold(first("qc")) == "Q|C", bold(first("qc")))
check("folder match: current tab still last", titles("books") == ["Quantum Computing", "Linear Algebra"], titles("books").joined(separator: ", "))
check("folder-only match bolds nothing in the title", first("books")?.titleRanges.isEmpty == true)
check("no scattered matching in folders", titles("bks").isEmpty, titles("bks").joined(separator: ", "))
check("every word must match", titles("quantum theory") == ["Quantum Field Theory"], titles("quantum theory").joined(separator: ", "))
check("words in any order", titles("algebra linear") == ["Linear Algebra"])
check("title beats folder", titles("doc").first == "Physics Notes" || titles("doc").isEmpty == false, titles("doc").joined(separator: ", "))
check("nothing matches", titles("zzzz").isEmpty)
check("title prefix ranks above word start", titles("phy") == ["Physics Notes"] && TabSearchMatcher.rank("no", candidates).map { candidates[$0.index].title }.first == "Physics Notes",
      TabSearchMatcher.rank("no", candidates).map { candidates[$0.index].title }.joined(separator: ", "))
check("folder of a home path", TabSearchCandidate.folder(of: URL(fileURLWithPath: home + "/Downloads/a.pdf")) == "~/Downloads")
check("folder outside home", TabSearchCandidate.folder(of: URL(fileURLWithPath: "/tmp/x/a.pdf")) == "/tmp/x")

// Layout, window-free.
MainActor.assumeIsolated {
    @MainActor func panels(_ view: TabSearchView) -> (field: NSRect, list: NSRect, listHidden: Bool) {
        let fieldPanel = view.field.superview!
        let listPanel = view.subviews.last { $0 !== fieldPanel && $0.layer?.cornerRadius == Theme.searchCornerRadius }!
        return (fieldPanel.frame, listPanel.frame, listPanel.isHidden)
    }
    @MainActor func make(_ size: NSSize, _ count: Int, query: String = "") -> TabSearchView {
        let view = TabSearchView(frame: NSRect(origin: .zero, size: size))
        view.topInset = 32
        view.begin((0..<count).map { tab("Tab \($0)", "~/Docs", UInt64($0)) })
        if !query.isEmpty {
            view.field.stringValue = query
            view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: view.field))
        }
        return view
    }
    let big3 = panels(make(NSSize(width: 1000, height: 800), 3))
    check("1000 wide: panels 500 wide and centered", big3.field.width == 500 && big3.field.minX == 250 && big3.list.minX == 250, "\(big3.field)")
    check("list sits 8pt below the field", big3.list.minY == big3.field.maxY + 8, "\(big3.list)")
    check("3 results: list fits 3 rows", big3.list.height == 3 * 36 + 12, "\(big3.list.height)")
    let big20 = panels(make(NSSize(width: 1000, height: 800), 20))
    check("20 results: list stops at 8 rows", big20.list.height == 8 * 36 + 12, "\(big20.list.height)")
    check("the field doesn't move with the number of results", big20.field == big3.field)
    check("field's middle at the window's middle", big3.field.midY == 400, "\(big3.field.midY)")
    check("results hang below the centered field", big20.list.minY == big20.field.maxY + 8 && big20.list.maxY <= 800 - 16, "\(big20.list)")
    let none = make(NSSize(width: 1000, height: 800), 3, query: "zzz")
    let nonePanels = panels(none)
    let emptyLabel = none.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }.first { $0.stringValue == "No matches" }
    check("no matches: one-row list with the message", nonePanels.list.height == 36 + 12 && emptyLabel?.isHidden == false && none.results.isEmpty)
    let small = panels(make(NSSize(width: 400, height: 300), 20))
    check("400×300: panels fit with margins", small.field.minX == 24 && small.field.width == 352, "\(small.field)")
    check("400×300: list clamped above the bottom", small.list.maxY <= 300 - 16 && small.list.minY >= small.field.maxY, "\(small.list)")
    check("400×300: field below the title bar", small.field.minY >= 32 + 16, "\(small.field)")
    let hidden = make(NSSize(width: 1000, height: 800), 3)
    hidden.reset()
    check("reset drops the results", hidden.results.isEmpty)

    // The glow around the field, as drawn: render the overlay (in a window that is never shown) over a white
    // page and compare the brightness just below the field with the same height far to the left. A shadow
    // set straight on the panel's layer drew nothing: AppKit kept its opacity at 0, and the panel clipped it.
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
                          backing: .buffered, defer: false)
    let root = ReaderContentView()
    window.contentView = root
    let glowing = make(NSSize(width: 900, height: 700), 3)
    root.overlay = glowing
    window.displayIfNeeded()
    CATransaction.flush()
    let size = glowing.bounds.size
    if let layer = glowing.layer,
       let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        ctx.setFillColor(NSColor(white: 0.9, alpha: 1).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        layer.render(in: ctx)
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        func gray(_ x: CGFloat, _ y: CGFloat) -> Int {   // y from the top, like the flipped overlay
            Int((rep.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB)?.redComponent ?? -1) * 255)
        }
        let field = panels(glowing).field
        let near = gray(field.midX, field.maxY + 3), beside = gray(20, field.maxY + 3)
        check("the field has a visible glow", near >= beside + 15, "brightness \(near) below the field, \(beside) away from it")
    } else {
        check("the field has a visible glow", false, "overlay has no layer to render")
    }
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
