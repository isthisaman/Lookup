import Foundation
import PDFKit
@testable import Lookup

// Window-free checks for the spots PDFKit loses (LinkSpots.swift), on Checks/out/pdfs/spots.pdf (tools/make_spots_pdf.py):
// page 1's links go to page 3 through a named FitH place (an action), a named FitH place (a /Dest), an explicit FitR,
// an explicit XYZ (PDFKit reads it itself) and an explicit Fit (no spot to give).
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Checks/out/pdfs/spots.pdf"
guard let document = PDFDocument(url: URL(fileURLWithPath: path)), let page = document.page(at: 0) else {
    print("FAIL  can't open \(path)"); exit(1)
}
let unspecified = kPDFDestinationUnspecifiedValue
func destinations() -> [PDFDestination?] {
    page.annotations.filter { $0.type == "Link" }.sorted { $0.bounds.maxY > $1.bounds.maxY }
        .map { $0.destination ?? ($0.action as? PDFActionGoTo)?.destination }
}
func tops() -> [String] { destinations().map { $0.map { $0.point.y == unspecified ? "none" : String(format: "%.0f", $0.point.y) } ?? "nil" } }

// Read first: PDFKit writes a changed place back into its copy of the page.
if let raw = PDFDocument(url: URL(fileURLWithPath: path))?.page(at: 0)?.pageRef.map(LinkSpots.raw) {
    check("the page's links as the file has them", raw.count == 5 && raw[0].place == .name("spot.fith500")
          && raw[2].place == .spot(LinkSpots.Spot(left: 72, top: 400)) && raw[4].place == .spot(LinkSpots.Spot(left: nil, top: nil)),
          "\(raw.map(\.place))")
}

let before = tops()
check("PDFKit loses the spot of FitH and FitR places (the reason for this)", before == ["none", "none", "none", "650", "none"], "\(before)")
let filled = MainActor.assumeIsolated { LinkSpots.fill(page, in: document) }
let after = tops()
check("each lost spot is read from the file: a named FitH (action and /Dest), a FitR", filled == 3
      && after == ["500", "300", "400", "650", "none"], "\(filled): \(after)")
let all = destinations()
check("still to page 3", all.allSatisfy { $0?.page === document.page(at: 2) })
check("a FitH spot starts at the page's left, a FitR one at its own left", all[0]?.point.x == 0 && all[2]?.point.x == 72,
      "\(all.map { $0.map { "\($0.point.x)" } ?? "-" })")
check("a second look changes nothing", MainActor.assumeIsolated { LinkSpots.fill(page, in: document) } == 0)

if let pdf = document.documentRef {
    let names = LinkSpots.namedPlaces(pdf)
    check("named places read from the /Names tree", names["spot.fith500"] == LinkSpots.Spot(left: nil, top: 500)
          && names["spot.fith300"] == LinkSpots.Spot(left: nil, top: 300), "\(names)")
}
print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
