import AppKit
@testable import Lookup
// Window-free checks against the real sources (no focus needed).
launchStart = CFAbsoluteTimeGetCurrent()
MainActor.assumeIsolated {
    _ = NSApplication.shared
    var failed = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") { if !ok { failed += 1 }; print("\(ok ? "PASS" : "FAIL")  \(name) \(detail)") }
    let open = TabItemView(style: .openButton)
    let label = open.subviews.compactMap { $0 as? NSTextField }.first
    check("'+ Open PDF…' row has its text", label?.stringValue == "Open PDF…" && open.accessibilityLabel() == "Open PDF…", "'\(label?.stringValue ?? "nil")'")
    let tab = TabItemView(style: .tab); tab.title = "Paper"
    check("tab row title set via didSet", tab.subviews.compactMap { $0 as? NSTextField }.first?.stringValue == "Paper")
    func ev(_ code: CGKeyCode, _ flags: CGEventFlags) -> NSEvent { let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; c.flags = flags; return NSEvent(cgEvent: c)! }
    check("⌥⇥ rejected", Shortcut(event: ev(48, .maskAlternate)) == nil)
    check("⇧⇥ rejected", Shortcut(event: ev(48, .maskShift)) == nil)
    check("⌃⇥ accepted as \\t+⌃", Shortcut(event: ev(48, .maskControl)) == Shortcut("\t", .control))
    check("⌃⇧⇥ accepted as backtab", Shortcut(event: ev(48, [.maskControl, .maskShift])) == Shortcut("\u{19}", [.control, .shift]))
    check("⌥J accepted", Shortcut(event: ev(38, .maskAlternate)) == Shortcut("j", .option))
    check("plain J rejected", Shortcut(event: ev(38, [])) == nil)
    check("F5 alone accepted", Shortcut(event: ev(96, [])) != nil)
    check("⇧⌘] stored as } with ⇧⌘", Shortcut(event: ev(30, [.maskCommand, .maskShift])) == Shortcut("}", [.command, .shift]))
    check("⌥⌘↓ default display", Commands.nextTab.defaultShortcut?.displayString == "⌥⌘↓", Commands.nextTab.defaultShortcut?.displayString ?? "")
    let ids = Commands.all.map(\.id)
    check("command ids unique", Set(ids).count == ids.count)
    let defaults = Commands.all.compactMap(\.defaultShortcut)
    check("default shortcuts unique", Set(defaults).count == defaults.count)
    print(failed == 0 ? "UNIT all passed" : "UNIT \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}
