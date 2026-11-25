import AppKit

// Window-free checks for ⌘K's search folders (the scan, the ranking, the defaults) and for where a dragged
// tab drops. Argument: a scratch folder (under Checks/out) to build a test folder tree in.
let launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let fm = FileManager.default
let scratch = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
let root = scratch.appendingPathComponent("tree"), other = scratch.appendingPathComponent("other")
try? fm.removeItem(at: root)
try? fm.removeItem(at: other)
func make(_ path: String, in base: URL = root, age: TimeInterval = 0) {
    let fm = FileManager.default
    let url = base.appendingPathComponent(path)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    fm.createFile(atPath: url.path, contents: Data("%PDF-1.4\n".utf8))
    try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
}
make("alpha.pdf", age: 300)
make("Physics/beta.PDF", age: 200)             // upper-case extension
make("Physics/QFT/gamma.pdf", age: 100)        // two levels down, newest
make("notes.txt")                              // not a PDF
make(".hidden/secret.pdf")                     // hidden folder
make(".dot.pdf")                               // hidden file
make("Reader.app/Contents/Resources/help.pdf") // inside an app bundle
try? fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)   // a folder link back up
make("delta.pdf", in: other, age: 400)

let found = FolderScan.pdfs(in: [root])
let names = found.map(\.url.lastPathComponent)
check("finds PDFs at every level, any case of .pdf", Set(names) == ["alpha.pdf", "beta.PDF", "gamma.pdf"], "\(names)")
check("newest first", names == ["gamma.pdf", "beta.PDF", "alpha.pdf"], "\(names)")
check("skips hidden folders and files", !names.contains("secret.pdf") && !names.contains(".dot.pdf"))
check("skips the inside of app bundles", !names.contains("help.pdf"))
check("doesn't follow a folder link into a loop", found.count == 3)
check("paths are full and resolved", found.allSatisfy { $0.url.path.hasPrefix("/") && !$0.url.path.contains("/loop/") })
let both = FolderScan.pdfs(in: [root, other, root.appendingPathComponent("Physics")])
check("several folders together, overlaps counted once", both.count == 4
      && Set(both.map(\.url.lastPathComponent)) == ["alpha.pdf", "beta.PDF", "gamma.pdf", "delta.pdf"], "\(both.map(\.url.lastPathComponent))")
check("a missing folder is passed over", FolderScan.pdfs(in: [scratch.appendingPathComponent("nope"), other]).count == 1)
check("stops at the limit", FolderScan.pdfs(in: [root, other], limit: 2).count == 2)

// Ranking: for equally good matches, open tabs, then recent PDFs, then folder PDFs.
let candidates = [
    TabSearchCandidate(title: "Notes", folder: "~/Drive/Books", kind: .folder, recency: 9_999_999_999, isCurrent: false),
    TabSearchCandidate(title: "Notes", folder: "~/Downloads", kind: .recent, recency: 5, isCurrent: false),
    TabSearchCandidate(title: "Notes", folder: "~/Papers", kind: .tab, recency: 1, isCurrent: false),
    TabSearchCandidate(title: "Quantum Notes", folder: "~/Drive/Books", kind: .folder, recency: 1, isCurrent: false),
]
check("empty query: tabs, then recents, then folder PDFs", TabSearchMatcher.rank("", candidates).map(\.index) == [2, 1, 0, 3])
check("same match: tab, recent, folder", Array(TabSearchMatcher.rank("notes", candidates).map(\.index).prefix(3)) == [2, 1, 0])
check("a better title match still wins", TabSearchMatcher.rank("quantum", candidates).first?.index == 3)
let newer = [
    TabSearchCandidate(title: "Old", folder: "~", kind: .folder, recency: 100, isCurrent: false),
    TabSearchCandidate(title: "New", folder: "~", kind: .folder, recency: 200, isCurrent: false),
]
check("folder PDFs: most recently changed first", TabSearchMatcher.rank("", newer).map(\.index) == [1, 0])

// Where a dragged tab drops: the slot its middle is over (rows 28 long on a 30 step, starting at 8).
func drop(_ leading: CGFloat) -> Int { TabStripView.dropIndex(leading: leading, length: 28, firstSlot: 8, step: 30, count: 5) }
check("dragged tab: stays put when barely moved", drop(8) == 0 && drop(20) == 0)
check("dragged tab: past halfway into the next slot", drop(24) == 1 && drop(38) == 1 && drop(68) == 2)
check("dragged tab: clamped to the ends", drop(-200) == 0 && drop(900) == 4)
check("dragged tab: no tabs, no crash", TabStripView.dropIndex(leading: 0, length: 28, firstSlot: 8, step: 30, count: 0) == 0)

MainActor.assumeIsolated {
    let home = NSHomeDirectory()
    check("default search folders: Downloads and ~/Drive/Books", Preferences.defaultSearchFolders == [home + "/Downloads", home + "/Drive/Books"])
}

print(failures == 0 ? "UNIT all passed" : "UNIT \(failures) failed")
exit(failures == 0 ? 0 : 1)
