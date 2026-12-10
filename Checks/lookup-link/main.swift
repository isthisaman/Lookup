import Foundation
@testable import Lookup

// Window-free checks for lookup: links (LookupLink.swift): reading the file and page out of a link, odd and broken
// links, the real spelling of a path (FileRename.realPath: capitals, a folder link), and Info.plist declaring the
// link type. Arguments: a folder to work in (Checks/out/lookup-link), then a PDF to copy.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

// MARK: Reading links

func read(_ text: String) -> LookupLink? { URL(string: text).flatMap(LookupLink.init) }
func describe(_ link: LookupLink?) -> String { link.map { "\($0.path), page \($0.page.map(String.init) ?? "none")" } ?? "refused" }
func expect(_ name: String, _ text: String, path: String?, page: Int?) {
    let link = read(text)
    let ok = path == nil ? link == nil : link?.path == path && link?.page == page
    check(name, ok, "\(text) → \(describe(link))")
}

expect("a page: counted from 1 in the link, from 0 inside", "lookup:///Users/me/Tong.pdf#page=54", path: "/Users/me/Tong.pdf", page: 53)
expect("spaces and other escapes are decoded", "lookup:///Users/me/My%20Drive/Tong%23draft.pdf#page=2",
       path: "/Users/me/My Drive/Tong#draft.pdf", page: 1)
expect("accents are decoded", "lookup:///Users/me/Caf%C3%A9.pdf#page=3", path: "/Users/me/Café.pdf", page: 2)
expect("no page", "lookup:///Users/me/Tong.pdf", path: "/Users/me/Tong.pdf", page: nil)
expect("page 0 counts as none", "lookup:///Users/me/Tong.pdf#page=0", path: "/Users/me/Tong.pdf", page: nil)
expect("a negative page counts as none", "lookup:///Users/me/Tong.pdf#page=-3", path: "/Users/me/Tong.pdf", page: nil)
expect("an unreadable page counts as none", "lookup:///Users/me/Tong.pdf#page=54abc", path: "/Users/me/Tong.pdf", page: nil)
expect("a page too big for a number counts as none", "lookup:///Users/me/Tong.pdf#page=99999999999999999999",
       path: "/Users/me/Tong.pdf", page: nil)
expect("other fields around the page", "lookup:///Users/me/Tong.pdf#zoom=200&page=7&view=Fit", path: "/Users/me/Tong.pdf", page: 6)
expect("the first page field wins", "lookup:///Users/me/Tong.pdf#page=7&page=9", path: "/Users/me/Tong.pdf", page: 6)
expect("Page= with a capital", "lookup:///Users/me/Tong.pdf#Page=12", path: "/Users/me/Tong.pdf", page: 11)
expect("the page after ? instead of #", "lookup:///Users/me/Tong.pdf?page=54", path: "/Users/me/Tong.pdf", page: 53)
expect("an escaped page number", "lookup:///Users/me/Tong.pdf#page=%35%34", path: "/Users/me/Tong.pdf", page: 53)
expect("LOOKUP: in capitals", "LOOKUP:///Users/me/Tong.pdf#page=5", path: "/Users/me/Tong.pdf", page: 4)
expect("one slash works too", "lookup:/Users/me/Tong.pdf#page=5", path: "/Users/me/Tong.pdf", page: 4)
expect("localhost as the host", "lookup://localhost/Users/me/Tong.pdf#page=5", path: "/Users/me/Tong.pdf", page: 4)
expect("two slashes are refused (\"Users\" would be read as a host and lost)", "lookup://Users/me/Tong.pdf#page=5",
       path: nil, page: nil)
expect("a relative path is refused", "lookup:Tong.pdf#page=5", path: nil, page: nil)
expect("an empty path is refused", "lookup:#page=5", path: nil, page: nil)
check("another kind of link is refused", read("file:///Users/me/Tong.pdf#page=5") == nil && read("https://example.com/a.pdf#page=5") == nil)

// MARK: The real spelling of a path

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let pdf = URL(fileURLWithPath: CommandLine.arguments[2])
let manager = FileManager.default
try? manager.removeItem(at: work)
let folder = work.appendingPathComponent("Real Folder")
try! manager.createDirectory(at: folder, withIntermediateDirectories: true)
let book = folder.appendingPathComponent("Tong Book.pdf")
try! manager.copyItem(at: pdf, to: book)
try! manager.createSymbolicLink(at: work.appendingPathComponent("Shelf"), withDestinationURL: folder)
let real = FileRename.realPath(book.path)
check("a file's real path is its own path", real == FileRename.shownPath(book.resolvingSymlinksInPath().path), real ?? "nil")
check("…through a folder link: the folder it leads to", FileRename.realPath(work.path + "/Shelf/Tong Book.pdf") == real)
check("…with a /../ in it", FileRename.realPath(folder.path + "/../Real Folder/Tong Book.pdf") == real)
let shouting = work.path + "/REAL FOLDER/tong book.PDF"
if manager.fileExists(atPath: shouting) {
    check("…other capitals: the disk's own", FileRename.realPath(shouting) == real, FileRename.realPath(shouting) ?? "nil")
} else {
    print("SKIP  other capitals: this disk tells capitals apart")
}
check("a file that isn't there: none", FileRename.realPath(work.path + "/Real Folder/gone.pdf") == nil)
check("a temporary folder's file reads as /tmp, the way it's usually written", {
    let file = "/tmp/lookup-link-check-\(getpid()).pdf"
    manager.createFile(atPath: file, contents: Data("x".utf8))
    defer { try? manager.removeItem(atPath: file) }
    return FileRename.realPath(file) == file
}())

// MARK: Info.plist

let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Info.plist")
let info = (try? Data(contentsOf: plist)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
let schemes = (info?["CFBundleURLTypes"] as? [[String: Any]])?.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] } ?? []
check("Info.plist declares lookup: links", schemes == ["lookup"], "\(schemes)")

print(failures == 0 ? "UNIT all passed" : "UNIT \(failures) failed")
exit(failures == 0 ? 0 : 1)
