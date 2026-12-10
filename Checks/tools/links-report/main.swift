// A developer tool, not a check (the owner's books aren't in the repo): finds Lookup's links in each PDF given and
// compares them with the PDF's own internal links where it has them. Build and run (from the repo; any checks.sh run,
// such as `Checks/checks.sh reference-links`, brings the app's library in Checks/out/build/lookup up to date first):
//   B=Checks/out/build; swiftc -swift-version 6 -O -module-name LookupCheck -I $B/lookup -I $B/swiftmath \
//     -Xlinker -force_load -Xlinker $B/lookup/libLookup.a -L $B/swiftmath -lSwiftMath \
//     Checks/tools/links-report/main.swift -o $B/links_report
//   Checks/out/build/links_report book.pdf…   (LINKS_KEEP_OWN=1: as Lookup does, none where the PDF has a link)
import Foundation
import PDFKit
@testable import Lookup

setvbuf(stdout, nil, _IOLBF, 0)

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    guard let result = ReferenceReading.read(url, keepOwnLinks: ProcessInfo.processInfo.environment["LINKS_KEEP_OWN"] == "1"), let document = PDFDocument(url: url) else {
        print("\(url.lastPathComponent): can't read"); continue
    }
    let c = result.counts
    print("\(url.deletingPathExtension().lastPathComponent): \(document.pageCount) pages, \(String(format: "%.1f", result.seconds)) s")
    // What opening a book with links costs: reading its file, and putting the links on the pages (main thread).
    let encoded = (try? JSONEncoder().encode(LinksFile(format: LinksStore.format, links: result.links))) ?? Data()
    let decodeStart = Date()
    let decoded = (try? JSONDecoder().decode(LinksFile.self, from: encoded))?.links ?? []
    let decodeTime = Date().timeIntervalSince(decodeStart)
    let putStart = Date()
    if let fresh = PDFDocument(url: url) {
        for link in decoded {
            guard let page = fresh.page(at: link.page), let target = fresh.page(at: link.targetPage) else { continue }
            let annotation = PDFAnnotation(bounds: link.rect, forType: .link, withProperties: nil)
            annotation.destination = PDFDestination(page: target, at: link.targetPoint)
            page.addAnnotation(annotation)
        }
    }
    print("  \(result.links.count) links: file \(encoded.count / 1024) KB, read in \(String(format: "%.0f", decodeTime * 1000)) ms, put on the pages in \(String(format: "%.0f", Date().timeIntervalSince(putStart) * 1000)) ms")
    print("  found: \(c.equations) equation numbers, \(c.captions) captions, \(c.entries) bibliography entries, \(c.sections) numbered contents entries")
    for kind in ReferenceKind.allCases {
        print("  \(kind.rawValue): \(c.linked[kind] ?? 0) linked of \(c.references[kind] ?? 0) references")
    }
    // Against the PDF's own links: each Lookup link that lies on one of them.
    var same = 0, nearby = 0, other = 0, compared = 0
    var examples: [String] = []
    var byPage: [Int: [ReferenceLink]] = [:]
    for link in result.links { byPage[link.page, default: []].append(link) }
    var ownCount = 0
    for index in 0..<document.pageCount {
        guard let page = document.page(at: index) else { continue }
        for annotation in page.annotations where annotation.type == "Link" {
            guard let destination = annotation.destination ?? (annotation.action as? PDFActionGoTo)?.destination,
                  let target = destination.page else { continue }
            ownCount += 1
            guard let mine = byPage[index]?.first(where: { ReferenceFinder.overlaps($0.rect, annotation.bounds) }) else { continue }
            compared += 1
            let ownPage = document.index(for: target)
            if ownPage == mine.targetPage { same += 1 }
            else if abs(ownPage - mine.targetPage) <= 1 { nearby += 1 }
            else {
                other += 1
                if examples.count < (ProcessInfo.processInfo.environment["LINKS_EXAMPLES"].flatMap(Int.init) ?? 8) {
                    // The words (for a look only: `PDFSelection.string` can crash on some pages, so not in Lookup).
                    func words(_ page: PDFPage?, _ rect: CGRect) -> String {
                        (page?.selection(for: rect)?.string ?? "").replacingOccurrences(of: "\n", with: " ⏎ ").prefix(70).description
                    }
                    let lookupPage = document.page(at: mine.targetPage)
                    let near = CGRect(x: 0, y: mine.targetPoint.y - 40, width: 1000, height: 40)
                    let ownNear = CGRect(x: 0, y: destination.point.y - 40, width: 1000, height: 40)
                    examples.append("p\(index + 1) \(mine.kind.rawValue) “\(words(page, mine.rect))” → PDF p\(ownPage + 1) “\(words(target, ownNear))”, Lookup p\(mine.targetPage + 1) “\(words(lookupPage, near))”")
                }
            }
        }
    }
    // A spread of Lookup's links with their words, to look at by eye (LINKS_SAMPLE=n).
    if let n = ProcessInfo.processInfo.environment["LINKS_SAMPLE"].flatMap(Int.init), n > 0, !result.links.isEmpty {
        let kinds = ProcessInfo.processInfo.environment["LINKS_KIND"].map { [$0] } ?? ReferenceKind.allCases.map(\.rawValue)
        let chosen = result.links.filter { kinds.contains($0.kind.rawValue) }
        for k in 0..<min(n, chosen.count) {
            let link = chosen[k * chosen.count / min(n, chosen.count)]
            let from = document.page(at: link.page), to = document.page(at: link.targetPage)
            let source = (from?.selection(for: link.rect.insetBy(dx: -30, dy: 0))?.string ?? "").replacingOccurrences(of: "\n", with: " ")
            let near = (to?.selection(for: CGRect(x: 0, y: link.targetPoint.y - 45, width: 1000, height: 45))?.string ?? "")
                .replacingOccurrences(of: "\n", with: " ⏎ ")
            print("    ~ p\(link.page + 1) “\(source.prefix(50))” → p\(link.targetPage + 1) “\(near.prefix(90))”")
        }
    }
    print("  vs the PDF's \(ownCount) internal links: \(compared) at the same spot, same page \(same), next page \(nearby), elsewhere \(other)")
    for example in examples { print("    · \(example)") }
}
