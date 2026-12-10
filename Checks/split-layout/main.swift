import AppKit
@testable import Lookup

// Window-free checks for split view: where the halves and the divider go, the shortcuts and menus.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

let d = SplitLayout.dividerThickness   // sizes below leave exactly 1000pt of room beside the divider
let area = NSRect(x: 300, y: 28, width: 1000 + d, height: 800)
let side = SplitLayout(stacked: false, ratio: 0.5)
let s = side.frames(in: area)
check("side by side: equal halves with the divider between", s.first.width == 500 && s.second.width == 500
      && s.divider.width == d && s.first.maxX == s.divider.minX && s.divider.maxX == s.second.minX, "\(s)")
check("side by side: halves fill the area exactly", s.first.minX == area.minX && s.second.maxX == area.maxX
      && s.first.height == area.height && s.second.minY == area.minY)
let wide = SplitLayout(stacked: false, ratio: 0.7).frames(in: area)
check("ratio moves the divider", wide.first.width == 700 && wide.second.width == 300, "\(wide.first.width)")
let extreme = SplitLayout(stacked: false, ratio: 0.97).frames(in: area)
check("each half keeps at least 200pt", extreme.second.width == SplitLayout.minWidth && extreme.first.width == 800,
      "\(extreme.first.width) | \(extreme.second.width)")
let narrow = SplitLayout(stacked: false, ratio: 0.9).frames(in: NSRect(x: 0, y: 0, width: 300 + d, height: 500))
check("too narrow for two minimums: shared equally", narrow.first.width == 150 && narrow.second.width == 150, "\(narrow)")

let stack = SplitLayout(stacked: true, ratio: 0.5).frames(in: area)
check("stacked: top and bottom, full width", stack.first.width == area.width && stack.second.width == area.width
      && stack.first.minY == area.minY && stack.second.maxY == area.maxY && stack.divider.height == d
      && stack.first.maxY == stack.divider.minY, "\(stack)")
check("stacked: halves share the height", abs(stack.first.height - stack.second.height) <= 1)
let tall = SplitLayout(stacked: true, ratio: 0.02).frames(in: area)
check("stacked: each half keeps at least 120pt", tall.first.height == SplitLayout.minHeight, "\(tall.first.height)")

check("dragging the divider gives the ratio", abs(side.ratio(forDividerAt: area.minX + 300, in: area) - 0.3) < 0.001)
check("dragging past the end stops at the minimum", side.ratio(forDividerAt: area.maxX + 50, in: area) == 800.0 / 1000)
check("stacked drags use y", abs(SplitLayout(stacked: true, ratio: 0.5).ratio(forDividerAt: area.minY + 400, in: area) - 400 / (800 - d)) < 0.001)
check("a too-small area drags to the middle", side.ratio(forDividerAt: 10, in: NSRect(x: 0, y: 0, width: 300, height: 300)) == 0.5)

MainActor.assumeIsolated {
    _ = NSApplication.shared
    check("⌘\\ splits", Commands.toggleSplit.defaultShortcut == Shortcut("\\", .command))
    check("⇧⌘\\ is stored as | with ⇧⌘ (how the key arrives)", Commands.splitWithChosen.defaultShortcut == Shortcut("|", [.command, .shift]))
    check("⌥⌘\\ switches halves, ⌃⌘\\ stacks", Commands.switchSplitHalf.defaultShortcut == Shortcut("\\", [.command, .option])
          && Commands.toggleSplitStacked.defaultShortcut == Shortcut("\\", [.command, .control]))
    let defaults = Commands.all.compactMap(\.defaultShortcut)
    check("default shortcuts still unique", Set(defaults).count == defaults.count)
    check("split commands listed in Settings", Commands.groups.contains { $0.title == "Split View" && $0.commands.count == 6 })
    let menu = MainMenu.build()
    let view = menu.items.first { $0.title == "View" }?.submenu
    let titles = view?.items.map(\.title) ?? []
    check("View menu has the split items", ["Split View With Previous Tab", "Split View With…", "Open in Split View", "Switch to Other Half", "Swap Halves",
      "Stack Halves"]
          .allSatisfy(titles.contains), titles.joined(separator: ", "))
    check("no built-in menu item uses the split shortcuts",
          [Commands.toggleSplit, Commands.splitWithChosen, Commands.switchSplitHalf, Commands.toggleSplitStacked]
          .allSatisfy { ShortcutStore.shared.builtInMenuTitle(using: $0.defaultShortcut!) == nil })

    // Which scroll events move to the other half: the start of a scroll, not momentum still coasting.
    check("a mouse wheel step starts a scroll", SplitLayout.startsGesture(phase: [], momentumPhase: []))
    check("a trackpad scroll's first event starts one", SplitLayout.startsGesture(phase: .began, momentumPhase: []))
    check("the rest of a trackpad scroll doesn't", !SplitLayout.startsGesture(phase: .changed, momentumPhase: [])
          && !SplitLayout.startsGesture(phase: .ended, momentumPhase: []) && !SplitLayout.startsGesture(phase: .mayBegin, momentumPhase: []))
    check("momentum after a flick doesn't", !SplitLayout.startsGesture(phase: [], momentumPhase: .began)
          && !SplitLayout.startsGesture(phase: [], momentumPhase: .changed))

    // The other half's tab is outlined in the list (and says so to VoiceOver).
    let row = TabItemView(style: .tab)
    row.title = "Schwartz"
    row.isPartner = true
    check("partner tab row is marked", row.isPartner && row.accessibilityHelp() == "In the other half of the split view")
    row.isSelected = true
    check("a selected row isn't also marked as the other half", row.accessibilityHelp() == nil)
}

print(failures == 0 ? "UNIT all passed" : "UNIT \(failures) failed")
exit(failures == 0 ? 0 : 1)
