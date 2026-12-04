import Foundation

// Links that open a PDF at a page, for notes kept elsewhere (a Markdown file, a to-do app): lookup:///Users/me/Books/
// Tong.pdf#page=54. macOS hands a file link to the app without its "#page=", so Lookup has a link type of its own
// (Info.plist's CFBundleURLTypes); it arrives in `AppDelegate.application(_:open:)` like a file. Foundation only, so
// the planned Linux app can read the same links.

/// A lookup: link: which file, and which page.
struct LookupLink: Equatable {
    /// The file's absolute path, as written in the link (decoded: "%20" is a space).
    let path: String
    /// The page, counted from 0 (nil: none asked for). The link counts from 1, the file's own pages, as "#page=" does
    /// in other PDF readers; printed page numbers aren't used.
    let page: Int?

    /// Reads `url`; nil if it isn't a lookup: link to an absolute path. The page comes from "page=N" in the part after
    /// "#" (or "?"), among other fields joined by "&"; a page below 1 or unreadable counts as none.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "lookup",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              // lookup://Users/me/… (two slashes) would read "Users" as a host and lose it from the path.
              (parts.host ?? "").isEmpty || parts.host?.lowercased() == "localhost",
              parts.path.hasPrefix("/") else { return nil }
        path = parts.path
        let fields = [parts.fragment, parts.query].compactMap { $0 }.flatMap { $0.split(separator: "&") }
        let number = fields.lazy.compactMap { field -> Int? in
            let pair = field.split(separator: "=", maxSplits: 1)
            return pair.count == 2 && pair[0].lowercased() == "page" ? Int(pair[1]) : nil
        }.first
        page = number.flatMap { $0 >= 1 ? $0 - 1 : nil }
    }
}
