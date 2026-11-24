# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Lookup: a minimal, fast, personal PDF reader for macOS. Native Swift 6 + AppKit + PDFKit, no third-party
dependencies, no nib/storyboard, no Xcode project. The owner adds features step by step and cares about
launch speed and memory; measure both after changes that could affect them.

## Build and run

Only the Command Line Tools are installed (no Xcode), so there is no XCTest and no test target.

```bash
swift build -c release   # compile check (Swift 6 language mode; fix all warnings)
./build.sh               # build + bundle into build/Lookup.app (Info.plist from Resources/, ad-hoc signed)
./build.sh open          # same, then launch
open -a "$PWD/build/Lookup.app" file.pdf          # open -a needs an absolute app path
LOOKUP_TIMING=1 build/Lookup.app/Contents/MacOS/Lookup file.pdf   # prints ms to first window, and frames/cost of each tab-bar slide
```

The `ld: warning: search path ... not found` lines come from the missing Xcode test libraries and are harmless.
For memory, use `footprint <pid>` (phys_footprint); RSS overstates it.

## Verifying UI changes (no test target)

Screen capture is blocked for this environment, and `build/Lookup.app` shares UserDefaults with the owner's real app.
The approach that works: compile `Sources/Lookup/*.swift` **minus `main.swift`** together with a driver `main.swift`
(it must define `launchStart`), wrap it in a bundle with a **different bundle id** (keeps prefs separate), launch with
`open -W -n --stdout log ... --args -AppleShowScrollBars Always`, and have the driver:
- send keys as CGEvent-derived NSEvents via `NSApp.postEvent` (needed so `NSApp.currentEvent` is right for ⌃⇥ hold
  logic); simulate releasing modifiers with a `.flagsChanged` event that has no flags;
- wait until `NSApp.isActive && keyWindow != nil` first. Key events go nowhere while another app has focus, so the
  owner using the Mac makes key-driven checks flaky. Treat focus loss as "skipped", not as a failure;
- snapshot views with `cacheDisplay`. PDFKit page content doesn't render this way, and dark-mode labels come out
  white on transparent, so force `.aqua` on windows you want to inspect.

Avoid dead keys (⌥\`, ⌥E, ⌥N…) in tests. Logic that needs no key focus (Shortcut parsing, `Commands`, view
construction) can be checked window-free the same way: compile the sources with a small `main.swift` and run it directly.

## Architecture

**Window and tabs.** Lookup draws its own tabs. Native NSWindow tabbing is disabled (`allowsAutomaticWindowTabbing = false`,
`tabbingMode = .disallowed`). `ReaderWindowController` owns `tabs: [ReaderTab]`, `selectedIndex`, and an MRU list
`recentTabs`. It is the window delegate, so its `@objc` actions are found through the responder chain.
- `selectTab(at:)` = `show(_:)` + mark most-recent. `show` alone is used while walking recent tabs.
- Only the `loadedTabLimit` (3) most recently used tabs keep a `PDFView`, because each one holds ~35–50 MB of rendered
  tiles. Others `unloadView()` (saving the `PDFDestination` and scale) and `loadView()` + `restorePositionIfNeeded()`
  on return. `ReaderTab.pdfView` is therefore optional.
- ⌃⇥ "recent tab": the first keyDown starts a walk and installs a local `.flagsChanged` monitor. The walk commits when
  the hold modifiers (⌘/⌃/⌥ of the current recentTab shortcuts) are released, or on mouse down, resign key, close,
  or when invoked without a held modifier (menu click).

**Layout** is manual frame layout (`resizeSubviews` / `relayout()`), not Auto Layout (the Settings window is the
exception). `ReaderContentView` places the tab bar (side / top / hidden) and the selected PDF. The window uses
`.fullSizeContentView` with a transparent, hidden titlebar, so layout offsets by the titlebar height
(`bounds.height - window.contentLayoutRect.height`, which is 0 in full screen; relayout on full-screen enter/exit).
Hiding/showing the bar animates a `reveal` value (0…1) from a `CADisplayLink`. Each frame re-runs the same
`relayout()`, and the duration comes from `Preferences.tabBarAnimationDuration` (0 = instant; Reduce Motion and
occluded windows also skip it). During a slide the PDF view takes its final size once and then only moves. The owner
asked for this: resizing it every frame makes PDFKit re-render the page. Position changes (side ↔ top) never animate.
`TabStripView` is a single view with vertical/horizontal orientation. Rows are sized from `bounds` and the scroller is
forced to overlay, because legacy scroll bars otherwise crush the 36pt top bar.

**Look.** `Theme` holds fixed dark colors and metrics measured from the owner's reference screenshot (sidebar #252525,
black page area, #3B3B3B selected row, 28pt rows on a 30pt pitch). Reader windows force `.darkAqua`.

**Preferences** (`UserDefaults`): `tabPosition`, `tabsHidden` (changes post `Preferences.didChange`, and every
window relayouts), `sidebarWidth`, `tabBarAnimationDuration`.

**Commands and shortcuts** — the single source of truth is `Commands` (Commands.swift):
- `MainMenu.add(_:to:)` creates a menu item for a `Command` and registers it with `ShortcutStore`, which applies the
  current key equivalent and keeps it in sync, including AppKit's auto-inserted ⌥ alternates (e.g. "Close All").
- `ShortcutStore` persists only overrides (JSON under `"shortcuts"`; an override with a nil shortcut means "none").
  Assigning a used shortcut takes it away from the other command. Built-in menu items (Quit, Settings…) can't be
  reassigned. Items needing Fn are ignored for conflicts.
- The Settings window lists `Commands.groups`. To add a customizable command: define it in `Commands` (and a group),
  add it in `MainMenu`, and implement the `@objc` action on the right responder.
- **Shortcut encoding (verified empirically, don't change):** `key` = the event's `charactersIgnoringModifiers` and
  the mask = ⌘⌥⌃⇧. So ⇧⌘] is `"}"`+⇧⌘ (`"]"`+⇧⌘ never matches), ⌃⇧⇥ is `"\u{19}"`, and arrows are `"\u{F700}"…`.
  Non-Latin layouts are mapped to the Latin key via `UCKeyTranslate`. Tab without ⌘/⌃ is rejected because focus
  navigation consumes it before menus. Other ⌥-only shortcuts do work.

**Action routing.** Menu actions are nil-targeted. App-wide actions (open, settings, tab position, hide sidebar) live
on `AppDelegate`; tab actions live on `ReaderWindowController` and guard `isKey`. A panel like About is key but not
main, and AppKit would otherwise route ⌘W/⌘1 to the reader behind it. `AppDelegate.closeTab(_:)` is the ⌘W fallback
that closes non-reader windows such as Settings.
