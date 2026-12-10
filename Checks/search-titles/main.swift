import AppKit
@testable import Lookup
launchStart = CFAbsoluteTimeGetCurrent()
nonisolated(unsafe) var failures = 0
let out = CommandLine.arguments[1]
MainActor.assumeIsolated {
    let titles = ["wienberg_QFT_II", "Daniel Z. Freedman, Antoine Van Proeyen - Supergravity-Cambridge University Press (2012)",
                  "Peskin and Schroeder Quantum Field Theory", "QFT-Schwartz",
                  "Quantum Field Theory in Curved Spacetime_ Quantized Fields and Gravity ( PDFDrive )",
                  "Quantum_Fields_in_Curved_Space_N_D_z_library_sk,_1lib_sk,", "qft nut"]
    var candidates = titles.enumerated().map { TabSearchCandidate(title: $1, folder: "~/Drive/Books/QFT", kind: .tab, recency: UInt64(10 - $0), isCurrent: $1 == "qft nut") }
    candidates.append(TabSearchCandidate(title: "QFT_Schwartz", folder: "~/Drive/Books/QFT", kind: .recent, recency: 1, isCurrent: false))
    for (query, label) in [("", "all"), ("qft", "query qft")] {
        let view = TabSearchView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        view.appearance = NSAppearance(named: .darkAqua)
        view.topInset = 28
        view.begin(candidates)
        if !query.isEmpty {
            view.field.stringValue = query
            view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: view.field))
        }
        view.layoutSubtreeIfNeeded()
        func find<T: NSView>(_ type: T.Type, in v: NSView) -> T? { if let m = v as? T { return m }; for s in v.subviews { if let m = find(type, in: s) { return m } }; return nil }
        let table = find(NSTableView.self, in: view)!
        print("== \(label): \(table.numberOfRows) rows")
        for row in 0..<table.numberOfRows {
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView, let field = cell.textField else { continue }
            cell.layoutSubtreeIfNeeded()
            let full = field.attributedStringValue.string
            let natural = ceil(field.attributedStringValue.size().width)
            let lineHeight = field.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000)).height
            let needed = field.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.frame.width, height: 10_000)).height
            let fits = field.frame.width >= natural
            let oneLine = needed <= lineHeight + 0.5
            let style = (field.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineBreakMode
            let ok = oneLine && (fits || style == .byTruncatingTail)
            if !ok { failures += 1 }
            print("\(ok ? "PASS" : "FAIL")  \(full.prefix(48))\(full.count > 48 ? "…" : "")  — width \(Int(field.frame.width)) / text \(Int(natural)), \(fits ? "shown whole" : "ends with …"), one line \(oneLine)")
        }
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/titles-\(label.replacingOccurrences(of: " ", with: "-")).png"))
        }
    }
}
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
