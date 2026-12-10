import AppKit
@testable import Lookup

// Window-free checks for back / forward, closed tabs, sessions and the quit warning.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

func at(_ page: Int, _ y: Double = 700) -> ReadingPosition { ReadingPosition(page: page, x: 0, y: y, scale: nil) }

// Positions.
check("same spot isn't far", !at(3, 700).isFar(from: at(3, 701.5)))
check("another page is far", at(3).isFar(from: at(4)))
check("same page, moved down, is far", at(3, 700).isFar(from: at(3, 400)))

// Back and forward, like a browser.
var history = NavigationHistory()
check("new history: nowhere to go", !history.canGoBack && !history.canGoForward)
history.recordJump(from: at(0))                       // read p1, link to p50
history.recordJump(from: at(49))                      // on p50, link to p200
check("two jumps: back list has both", history.back == [at(0), at(49)] && !history.canGoForward)
let back1 = history.goBack(from: at(199))             // ⌘[ on p200
check("back goes to the last place jumped from", back1 == at(49) && history.forward == [at(199)])
let back2 = history.goBack(from: at(49))
check("back again goes further back", back2 == at(0) && !history.canGoBack && history.forward == [at(199), at(49)])
check("back with nothing left goes nowhere", history.goBack(from: at(0)) == nil && history.forward.count == 2)
let forward1 = history.goForward(from: at(0))
check("forward returns", forward1 == at(49) && history.back == [at(0)])
history.recordJump(from: at(60))                      // a new jump drops the forward list
check("a new jump clears forward", !history.canGoForward && history.back == [at(0), at(60)])
history.recordJump(from: at(60, 699))
check("jumping twice from the same spot keeps one entry", history.back == [at(0), at(60)])
var long = NavigationHistory()
for page in 0..<(NavigationHistory.limit + 10) { long.recordJump(from: at(page)) }
check("back list is capped, oldest dropped", long.back.count == NavigationHistory.limit && long.back.first == at(10))

// Saved tabs and windows survive encoding (sessions are stored as JSON).
let window = SavedWindow(tabs: [SavedTab(path: "/tmp/a b/é.pdf", position: ReadingPosition(page: 9, x: 1.5, y: 640, scale: 1.25)),
                                SavedTab(path: "/tmp/c.pdf", position: nil)],
                         selected: 1, frame: NSStringFromRect(NSRect(x: 10, y: 20, width: 800, height: 600)))
let decoded = (try? JSONEncoder().encode([window])).flatMap { try? JSONDecoder().decode([SavedWindow].self, from: $0) }
check("session round-trips through JSON", decoded == [window])
check("saved tab url keeps spaces and accents", window.tabs[0].url.path == "/tmp/a b/é.pdf")
var named = window
named.name = "Physics"
let namedDecoded = (try? JSONEncoder().encode(named)).flatMap { try? JSONDecoder().decode(SavedWindow.self, from: $0) }
check("a window's name is saved with the session", namedDecoded?.name == "Physics")
let older = #"{"tabs":[{"path":"/tmp/c.pdf"}],"selected":0}"#.data(using: .utf8)!
check("sessions saved before names still load", (try? JSONDecoder().decode(SavedWindow.self, from: older))?.name == nil
      && (try? JSONDecoder().decode(SavedWindow.self, from: older))?.tabs.count == 1)
var fitted = ReadingPosition(page: 3, x: 0, y: 700, scale: 0.8)
fitted.fitsPage = true
let fittedDecoded = (try? JSONEncoder().encode(fitted)).flatMap { try? JSONDecoder().decode(ReadingPosition.self, from: $0) }
check("a fitted page (⌘0) is saved with the position", fittedDecoded?.fitsPage == true && fittedDecoded == fitted)
var laidOut = ReadingPosition(page: 5, x: 0, y: 700, scale: nil)
laidOut.layout = "twoPagesContinuous"
laidOut.coverAlone = true
let laidOutDecoded = (try? JSONEncoder().encode(laidOut)).flatMap { try? JSONDecoder().decode(ReadingPosition.self, from: $0) }
check("a tab's page layout (and Cover Alone) is saved with the position", laidOutDecoded == laidOut)
let olderPosition = #"{"page":2,"x":0,"y":700}"#.data(using: .utf8)!
let olderLoaded = try? JSONDecoder().decode(ReadingPosition.self, from: olderPosition)
let olderIsPlain: Bool = olderLoaded?.fitsPage == nil && olderLoaded?.scale == nil && olderLoaded?.layout == nil
    && olderLoaded?.coverAlone == nil
check("positions saved before Fit Page and page layouts still load", olderLoaded?.page == 2 && olderIsPlain)
let unknownLayout: PageLayout = PageLayout(rawValue: "sideways") ?? .standard
check("an unknown layout reads as Single Page Continuous", unknownLayout == .singlePageContinuous)

// The quit warning.
check("asks on ⌘Q with PDFs open", QuitWarning.shouldAsk(enabled: true, openTabs: 3, fromAppleEvent: false))
check("doesn't ask when turned off", !QuitWarning.shouldAsk(enabled: false, openTabs: 3, fromAppleEvent: false))
check("doesn't ask with nothing open", !QuitWarning.shouldAsk(enabled: true, openTabs: 0, fromAppleEvent: false))
check("doesn't ask on Dock quit, log out or shut down", !QuitWarning.shouldAsk(enabled: true, openTabs: 3, fromAppleEvent: true))
check("message counts PDFs", QuitWarning.message(openTabs: 7, restoreShortcut: "⌃⇧T").hasPrefix("7 PDFs are open.")
      && QuitWarning.message(openTabs: 1, restoreShortcut: nil).hasPrefix("1 PDF is open."))
check("message says how to get them back", QuitWarning.message(openTabs: 2, restoreShortcut: "⌃⇧T").contains("Restore Last Session (⌃⇧T)"))

MainActor.assumeIsolated {
    _ = NSApplication.shared
    // Closed tabs: newest last, capped.
    let closed = RecentlyClosed.shared
    for page in 0..<(RecentlyClosed.limit + 5) { closed.add(.tab(SavedTab(path: "/tmp/\(page).pdf", position: nil))) }
    check("closed list is capped", closed.items.count == RecentlyClosed.limit)
    check("reopens the most recent first", closed.popLast() == .tab(SavedTab(path: "/tmp/\(RecentlyClosed.limit + 4).pdf", position: nil)))

    // ⌃⇥'s quick tap: on by default, 200 ms, kept within 50…1000 ms.
    check("quick tap goes to the last active tab by default", Preferences.quickTapGoesBack)
    check("quick tap time defaults to 200 ms", Preferences.quickTapMilliseconds == 200)
    check("quick tap time kept within 50…1000 ms", Preferences.clampQuickTap(10) == 50 && Preferences.clampQuickTap(5000) == 1000
          && Preferences.clampQuickTap(350) == 350)

    // Shortcuts, in the encoding menus match (see CLAUDE.md).
    check("⌘[ goes back", Commands.goBack.defaultShortcut == Shortcut("[", .command))
    check("⌘] goes forward", Commands.goForward.defaultShortcut == Shortcut("]", .command))
    check("⇧⌘T reopens a closed tab", Commands.reopenClosedTab.defaultShortcut == Shortcut("T", [.command, .shift]))
    check("⌃⇧T restores the session", Commands.restoreSession.defaultShortcut == Shortcut("T", [.control, .shift]))
    check("all four listed in Settings", Commands.all.contains { $0.id == "goBack" } && Commands.all.contains { $0.id == "goForward" }
          && Commands.all.contains { $0.id == "reopenClosedTab" } && Commands.all.contains { $0.id == "restoreSession" })

    let menu = MainMenu.build()
    func item(_ menuTitle: String, _ title: String) -> NSMenuItem? {
        menu.items.first { $0.title == menuTitle }?.submenu?.items.first { $0.title == title }
    }
    check("Go menu has Back ⌘[ and Forward ⌘]", item("Go", "Back")?.keyEquivalent == "[" && item("Go", "Forward")?.keyEquivalent == "]"
          && item("Go", "Back")?.keyEquivalentModifierMask == .command)
    check("File menu has the reopen items", item("File", "Reopen Closed Tab")?.keyEquivalentModifierMask == [.command, .shift]
          && item("File", "Restore Last Session")?.keyEquivalentModifierMask == [.control, .shift])
    check("no built-in menu item already uses them", [Commands.goBack, Commands.goForward, Commands.reopenClosedTab, Commands.restoreSession]
          .allSatisfy { ShortcutStore.shared.builtInMenuTitle(using: $0.defaultShortcut!) == nil })
}

print(failures == 0 ? "UNIT all passed" : "UNIT \(failures) failed")
exit(failures == 0 ? 0 : 1)
