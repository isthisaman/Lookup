import AppKit
@testable import Lookup

// Window-free checks for the page box: what it shows, and which page a typed number means.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

// What the box says.
let plain = PageNumbers.text(label: "10", index: 9, count: 120)
check("plain PDF: 10 / 120", plain.number == "10" && plain.detail == "/ 120", "\(plain)")
let noLabel = PageNumbers.text(label: nil, index: 9, count: 120)
check("no printed number: the file's page", noLabel.number == "10" && noLabel.detail == "/ 120")
let book = PageNumbers.text(label: "10", index: 29, count: 842)
check("book: printed number, then the file's page", book.number == "10" && book.detail == "· 30 / 842", "\(book)")
let roman = PageNumbers.text(label: "xii", index: 11, count: 842)
check("front matter: roman numeral", roman.number == "xii" && roman.detail == "· 12 / 842")

// Which page a typed number means. A book: i–iv, then 1…56.
let labels = ["i", "ii", "iii", "iv"] + (1...56).map(String.init)
check("a printed number goes to that printed page", PageNumbers.page(for: "10", labels: labels, current: 0) == 13)
check("…typed in full-width, Devanagari or Arabic-Indic digits too", ["１０", "१०", "١٠"].allSatisfy {
    PageNumbers.page(for: $0, labels: labels, current: 0) == 13 })
check("roman numerals, any case", PageNumbers.page(for: "iii", labels: labels, current: 30) == 2
      && PageNumbers.page(for: "III", labels: labels, current: 30) == 2)
check("spaces around are ignored", PageNumbers.page(for: "  10 ", labels: labels, current: 0) == 13)
check("a number past the printed ones is the file's page", PageNumbers.page(for: "58", labels: labels, current: 0) == 57)
check("nothing that exists: nil", PageNumbers.page(for: "61", labels: labels, current: 0) == nil
      && PageNumbers.page(for: "0", labels: labels, current: 0) == nil && PageNumbers.page(for: "-3", labels: labels, current: 0) == nil
      && PageNumbers.page(for: "", labels: labels, current: 0) == nil && PageNumbers.page(for: "abc", labels: labels, current: 0) == nil)
let restarting = ["1", "2", "3", "1", "2", "3"]   // numbering that restarts (e.g. per part)
check("a number on several pages: the one nearest", PageNumbers.page(for: "2", labels: restarting, current: 4) == 4
      && PageNumbers.page(for: "2", labels: restarting, current: 0) == 1)
let plainLabels = (1...120).map(String.init)
check("plain PDF: the number is the page", PageNumbers.page(for: "120", labels: plainLabels, current: 0) == 119)

MainActor.assumeIsolated {
    _ = NSApplication.shared
    check("⌥⌘G goes to a page", Commands.goToPage.defaultShortcut == Shortcut("g", [.command, .option]))
    check("⌘G is still Find Next", Commands.findNext.defaultShortcut == Shortcut("g", .command))
    let defaults = Commands.all.compactMap(\.defaultShortcut)
    check("default shortcuts still unique", Set(defaults).count == defaults.count)
    let go = MainMenu.build().items.first { $0.title == "Go" }?.submenu
    let item = go?.items.first { $0.title == "Go to Page…" }
    check("Go menu has Go to Page… ⌥⌘G", item?.keyEquivalent == "g" && item?.keyEquivalentModifierMask == [.command, .option])
    check("no built-in menu item uses ⌥⌘G", ShortcutStore.shared.builtInMenuTitle(using: Commands.goToPage.defaultShortcut!) == nil)

    let box = PageBoxView(frame: NSRect(x: 0, y: 0, width: 100, height: FindLook.height))
    box.show(number: "10", detail: "/ 120")
    let narrow = box.fittingWidth
    box.show(number: "10", detail: "· 30 / 842")
    check("the box widens for the file's page", box.fittingWidth > narrow, "\(narrow) → \(box.fittingWidth)")
    check("a faded box lets clicks through", box.hitTest(NSPoint(x: 5, y: 5)) == nil)
    box.isShown = true
    check("a shown box takes clicks", box.hitTest(NSPoint(x: 5, y: 5)) != nil)

    // The PDF's name after switching tabs: whole, on one line if the page is wide enough, else wrapped.
    let banner = TitleBannerView()
    @MainActor func place(_ title: String, room: CGFloat) -> NSSize {
        banner.text = title
        let size = banner.size(fitting: room)
        banner.frame = NSRect(origin: .zero, size: size)
        return size
    }
    // The text's own lines are counted (not just the box's height): a label a few points too narrow wraps its
    // last word inside a one-line box.
    for name in ["qft nut", "QFT_Schwartz", "Anubhav_thesis", "wienberg_QFT_II", "Peskin and Schroeder Quantum Field Theory"] {
        let size = place(name, room: 800)
        check("\(name): one line, whole, just as wide as it needs", size.height == FindLook.height && banner.drawnLines == 1
              && banner.showsWholeName && size.width < 400, "\(size), \(banner.drawnLines) lines")
    }
    let short = place("QFT_Schwartz", room: 800)
    let curved = "Quantum Field Theory in Curved Spacetime_ Quantized Fields and Gravity ( PDFDrive )"
    let wide = place(curved, room: 860)
    check("long name, wide page: whole on one line (no 480pt cap)", wide.height == FindLook.height && wide.width > 480
          && banner.drawnLines == 1 && banner.showsWholeName, "\(wide), \(banner.drawnLines) lines")
    let squeezed = place(curved, room: 400)
    check("long name, narrow page: wraps onto two lines, whole", squeezed.width == 400 && banner.drawnLines == 2
          && banner.showsWholeName, "\(squeezed), \(banner.drawnLines) lines")
    let half = place("Daniel Z. Freedman, Antoine Van Proeyen - Supergravity-Cambridge University Press (2012)", room: 290)
    check("longest name in half a split: three lines, still whole", half.width == 290 && banner.drawnLines == 3
          && banner.showsWholeName, "\(half), \(banner.drawnLines) lines")
    let huge = place(String(repeating: "Very long title ", count: 40), room: 300)
    check("an absurdly long name stops at three lines", huge.height < FindLook.height * 3 && huge.width == 300, "\(huge)")
    check("never wider than the room", [short, wide, squeezed, half, huge].allSatisfy { $0.width <= 860 })
}

print(failures == 0 ? "UNIT all passed" : "UNIT \(failures) failed")
exit(failures == 0 ? 0 : 1)
