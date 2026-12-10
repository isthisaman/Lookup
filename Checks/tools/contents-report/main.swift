// A developer tool, not a check (the owner's books aren't in the repo): makes a table of contents from each PDF's
// printed Contents page and compares it with the PDF's own where it has one. Build and run (from the repo; any
// checks.sh run, such as `Checks/checks.sh contents-builder`, brings the app's library in Checks/out/build/lookup up
// to date first):
//   B=Checks/out/build; swiftc -swift-version 6 -O -module-name LookupCheck -I $B/lookup -I $B/swiftmath \
//     -Xlinker -force_load -Xlinker $B/lookup/libLookup.a -L $B/swiftmath -lSwiftMath \
//     Checks/tools/contents-report/main.swift -o $B/contents_report
//   Checks/out/build/contents_report book.pdf…   (CONTENTS_SAMPLE=n: n entries to look at; CONTENTS_MERGE=1: the merge)
import Foundation
import PDFKit
@testable import Lookup

setvbuf(stdout, nil, _IOLBF, 0)
let environment = ProcessInfo.processInfo.environment
let sample = Int(environment["CONTENTS_SAMPLE"] ?? "0") ?? 0

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let name = url.deletingPathExtension().lastPathComponent
    guard let result = ContentsReading.read(url) else { print("\(name): no Contents page found"); continue }
    let made = result.made
    print("\(name): Contents pp. \(result.contentsLabels.joined(separator: ", ")), \(made.count) entries, \(result.found) found on their pages, \(String(format: "%.1f", result.seconds)) s")
    // Against the PDF's own: entries with the same title (folded, numbers aside), same page?
    if let document = PDFDocument(url: url) {
        let own = ContentsReading.ownContents(of: document)
        func bare(_ title: String) -> String {
            var folded = ContentsBuilder.fold(title)
            while let first = folded.first, first.isNumber { folded.removeFirst() }
            return String(folded.prefix(ContentsBuilder.titleKey))
        }
        var same = 0, near = 0, other = 0, compared = 0
        var differ: [String] = []
        for entry in made {
            let key = bare(entry.title)
            guard key.count >= 4, let match = own.filter({ bare($0.title) == key }).min(by: {
                abs(($0.page ?? -99) - (entry.page ?? 0)) < abs(($1.page ?? -99) - (entry.page ?? 0)) }),
                  let ownPage = match.page, let page = entry.page else { continue }
            compared += 1
            if ownPage == page { same += 1 } else if abs(ownPage - page) == 1 { near += 1 } else {
                other += 1
                if differ.count < 5 { differ.append("“\(entry.title.prefix(40))” own p\(ownPage + 1), made p\(page + 1)") }
            }
        }
        if !own.isEmpty {
            print("  vs its own (\(own.count) entries): \(compared) matched, same page \(same), next page \(near), elsewhere \(other)")
            for line in differ { print("    · \(line)") }
        }
        if let merged = result.merged, environment["CONTENTS_MERGE"] == "1" || merged.added + merged.fixed > 0 {
            print("  merged: \(merged.entries.count) entries, \(merged.added) added, \(merged.fixed) fixed\(merged.unchanged ? " (own kept as is)" : "")")
            for entry in merged.entries.filter({ $0.origin != .own }).prefix(sample) {
                print("    \(entry.origin == .added ? "+" : "~") \(String(repeating: "  ", count: entry.depth))\(entry.title.prefix(60)) → p\((entry.page ?? -1) + 1)")
            }
        }
    }
    for entry in made.prefix(sample) {
        print("    \(entry.found ? " " : "?") \(String(repeating: "  ", count: entry.level))\(entry.title.prefix(60)) → p\(entry.page.map { "\($0 + 1)" } ?? "-")\(entry.point.map { String(format: " y %.0f", $0.y) } ?? "")")
    }
}
