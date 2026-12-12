# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Lookup: a minimal, fast PDF reader for macOS, open source (MIT, `LICENSE`; `README.md` is for people installing it).
Native Swift 6 + AppKit + PDFKit, no third-party dependencies except a copy of SwiftMath, kept in the repo (see LaTeX
math), and Sparkle, the updater, a prebuilt framework SwiftPM downloads (see Updates and releases); no nib/storyboard,
no Xcode project. The owner adds features step by step and cares about launch speed and memory; measure both after
changes that could affect them.

## Build and run

Only the Command Line Tools are installed (no Xcode), so there is no XCTest and no test target.

```bash
swift build -c release   # compile check (Swift 6 language mode; fix all warnings)
./build.sh               # build + bundle into build/Lookup.app (Info.plist from Resources/, signed: see below)
./build.sh open          # same, then launch
./build.sh universal     # Apple Silicon + Intel in one app (what release.sh ships)
./release.sh             # a release: see Updates and releases
open -a "$PWD/build/Lookup.app" file.pdf          # open -a needs an absolute app path
open -n --env LOOKUP_TIMING=1 --stdout /tmp/t.txt -a "$PWD/build/Lookup.app" file.pdf   # ms to first window, frames/cost of each bar slide
open --env LOOKUP_RESTORE_SESSION=1 -a "$PWD/build/Lookup.app"   # relaunch where it was (after quitting it with osascript, which saves the session)
```

Running the binary directly with a file argument no longer opens the file on this macOS; go through `open` as above.

**Signing:** `build.sh` signs with the owner's self-signed "Lookup local signing" certificate (login keychain, Code
Signing; `security` lists it as not trusted, which doesn't matter) when it's there, so the app's identity
(`identifier "local.lookup.reader" and certificate leaf = H"2bcc…"`) is the same every build and macOS keeps its
permissions, such as Downloads access. With an ad-hoc signature (the fallback, and what checks.sh's test apps use)
macOS identifies the app by a hash of this build, so it asked for Downloads again after every rebuild. Releases must
be signed with it (release.sh refuses otherwise): Sparkle installs an update only if it's signed like the installed
copy, and users keep their permissions across updates the same way. `build.sh` signs Sparkle's helpers inside out,
then the app.

**App icon:** `Resources/AppIcon.svg` is the source (two eyes looking up over a page; Apple's 824 px icon shape on a
1024 canvas). `build.sh` turns it into `build/AppIcon.icns` with `Resources/make_icon.swift` (AppKit reads SVG itself,
then `iconutil`), only when the SVG or script is newer, and `Info.plist` names it (`CFBundleIconFile`). The app never
loads it at launch.

The `ld: warning: search path ... not found` lines come from the missing Xcode test libraries and are harmless.
For memory, use `footprint <pid>` (phys_footprint); RSS overstates it. Measure once it's steady: right after drawing,
graphics memory (IOSurface) is counted until macOS marks it reclaimable a second or two later (flipping through
Help's topics read +80 MB at once, +20 MB a second later; `Checks/help` has `steadyFootprint`). A window covering
another one also lets the covered one's page drawings go, which can make a reading drop below the baseline. A closed
window that something still holds keeps its last drawing (~33 MB, shown as "Owned physical footprint (unmapped)")
counted against the app while the screen is on, and not while it's locked; so a check measuring a window close must
not hold its controller (`Checks/memory` keeps it only inside a helper and checks it's let go).

## Checks (no test target)

```bash
Checks/checks.sh          # build, window-free checks, and the test apps that need no keyboard focus (quiet)
Checks/checks.sh focus    # also the keyboard/mouse checks — they take focus, so only when the owner says it's OK
Checks/checks.sh focus search tabs    # only the named checks (either mode)
```

A name that isn't a check (or the mode after the names) stops the run at once instead of passing with nothing run.
The release build counts by its own status, not only by its output; the checks' library (below) not compiling stops
the run there. A run stopped early (Ctrl-C) still kills the library build, the checks' compiles, the front-app
watcher, the memory helper and the test app, and takes the app off Launch Services' list (`cleanup`).
SwiftMath's library is rebuilt when the compiler changes too (`compiler.txt`); the app's (below) when a source file,
the list of them, SwiftMath or the compiler changed (`stamp.txt`). A focus run keeps the display awake
(`caffeinate`). If the screen locks anyway (`loginwindow` in front), focus checks
abort and window teardown is delayed, so rerun them rather than trusting those results.

After a change, run the window-free checks and the test apps for what it touched (`Checks/checks.sh` with their
names; the build always runs). The full quiet suite (~7 min on 2026-12-10; ~45 min while every check compiled the whole app) is for changes to
code many features share: `ReaderView`, how `ReaderWindowController` shows, switches and unloads tabs,
`ReaderContentView` layout, `ReadingPosition` and sessions, `Preferences`, `Commands`/`ShortcutStore`. Extend the
checks when adding features. `Sources/Lookup/*.swift` **minus `main.swift`** is compiled once into a library,
`Checks/out/build/lookup/libLookup.a` (module `Lookup`, `-O -enable-testing`, 25–55 s, alongside the release build), and
every check asked for is then compiled against it before any runs, several at once (~40 s for all). Each
`Checks/<name>/main.swift` (plus `Checks/QuietMode.swift` for a test app) is its own module, `LookupCheck`, linked
with all of the library (`-force_load`): it starts with `@testable import Lookup`, which reaches internal names and
lets it subclass and override as before, and sets `launchStart` first thing, as the app's main.swift does.
main.swift is also the only file that imports Sparkle, so checks never link it and `Updates.checker` is nil there.
SwiftMath is built once per change into `Checks/out/build/swiftmath/libSwiftMath.a` (Swift 5 mode). Window-free ones (shortcuts,
contents-index, search-matcher, search-titles, find-matcher, navigation, split-layout, page-numbers, folder-scan,
help-content, link-layout, reference-links, link-spots, contents-builder, page-colors, copy-text, bookmarks-store, highlights-store, math-text, page-analysis, ocr-layout,
ocr-writer, ocr-store, ocr-engine, ocr-display, save-copy, file-rename, lookup-link) just run; one that ends with a non-zero status and no FAIL line (a crash takes its unwritten lines along) fails. Test apps (animation, blank, bookmarks, contents, find, fitpage, help, highlights, history, library, links, madecontents,
linkclick, linkpreview, lookuplink, math, memory, ocr, pagebox, pagecolors, pagelayout, copytext, peek, rename, savecopy, search, split, tabs, windows) get their
own bundle id `local.lookup.test.<id>` (`build/Lookup.app` shares UserDefaults with the owner's real app), are built
in `Checks/out/build/apps.noindex/` (Spotlight skips it) and taken off Launch Services' list (`lsregister -u`) as soon as
they quit: they claim PDFs, so otherwise every one showed in Finder's Open With and in Spotlight. They report
`PASS` / `FAIL` / `SKIP` lines and a `RESULT` line. Test PDFs come from `Checks/tools` (made on first run). macOS
doesn't hand a test app its files in the order given to `open`, and not reliably sorted by name either (it has grouped
them by folder; once smallest file first), so a check that depends on tab order puts the tabs in order itself (split
does) or checks whichever tab is on screen (contents-at-launch does). Everything
generated goes to `Checks/out/`, which git ignores. Screen capture is blocked here.

**Quiet by default — the owner works on this Mac while checks run.** Test apps must never appear or take focus:
- `LSUIElement`, activation policy `.accessory`, launched with `open -g`;
- `Checks/QuietMode.swift`, compiled into each test app, swizzles `NSWindow`'s `orderFront:` / `makeKeyAndOrderFront:` /
  `orderFrontRegardless` / `orderWindow:relativeTo:`. Before a window shows, it becomes transparent, click-through,
  `.statusBar` level and on all Spaces, so it's never "covered" and slide animations keep running. It also makes
  `NSApplication.activate` a no-op.
- `checks.sh` samples the front app throughout and fails if a test app ever got there.
- A quiet window can't be key, so keyboard checks, posted mouse events and anything guarded by `isKey` (⌘K, peek,
  Settings recorder) are skipped. `checks.sh focus` (`HARNESS_QUIET=0`) runs them, in one batch, when the owner allows.
- A separate desktop doesn't help: activating an app whose window is on another Space switches the owner there.
- `QuietMode.setUp` (in focus runs too) registers `searchesFolders = false`: a test app scanning the default
  ~/Downloads makes macOS show a Downloads-access prompt for "Test", which also steals focus. Only `library` turns
  folder search on, with its own folder tree. Test apps' recent PDFs survive runs (only their settings are wiped), so
  a test that depends on what's "recent" clears them first (`clearRecentDocuments`).

Test apps that need focus should have the driver:
- send keys as CGEvent-derived NSEvents via `NSApp.postEvent` (needed so `NSApp.currentEvent` is right for ⌃⇥ hold
  logic); simulate releasing modifiers with a `.flagsChanged` event that has no flags;
- wait until `NSApp.isActive && keyWindow != nil` first. Key events, and posted mouse events too, go nowhere while
  another app has focus, so the owner using the Mac makes such checks flaky. Treat focus loss as "skipped", not as a
  failure. A covered window (`occlusionState` without `.visible`) gets no slide animations and its teardown after
  close is delayed, so skip those checks as well;
- snapshot views with `cacheDisplay`. PDFKit page content doesn't render this way, and dark-mode labels come out
  white on transparent, so force `.aqua` on windows you want to inspect.

Avoid dead keys (⌥\`, ⌥E, ⌥N…) in tests. Prefer window-free checks for logic that needs no window (Shortcut
parsing, `Commands`, matchers, view construction and layout). PDFs with a table of contents are written by hand
(`Checks/tools/make_toc_pdf.py`): PDFKit's `write(to:)` silently drops an outline set through `outlineRoot` here.

## Architecture

**Files.** `ReaderWindowController` (tabs, split, search modes, menus) and `ReaderTab` (one open PDF) each have a file;
`ReaderContentView.swift` lays out a window's views and `ReaderView.swift` is the PDFView subclass (its features add
extensions in PageBox, LinkPreview, HighlightActions, OCRInterface…). Shared pieces: `SavedEntries` (SavedEntries.swift:
the three stores' JSON file, its set-aside rule and finding a PDF's entry; `LookupFolders` for Application Support and
Caches), `NSView.usePanelLook()` / `fade(to:duration:)` and `FindLook.legacyScrollerWidth` (Find.swift: the look and
fades of the panels over the page), `PDFView.clipView`, `PDFDocument.rotation(ofPage:)` and
`AnnotatedFile.items(inPageOrderOf:)`.

**Window and tabs.** Lookup draws its own tabs. Native NSWindow tabbing is disabled (`allowsAutomaticWindowTabbing = false`,
`tabbingMode = .disallowed`). `ReaderWindowController` owns `tabs: [ReaderTab]`, `selectedIndex`, and an MRU list
`recentTabs`. It is the window delegate, so its `@objc` actions are found through the responder chain.
- `selectTab(at:)` = `show(_:)` + mark most-recent. `show` alone is used while walking recent tabs.
- Only the `loadedTabLimit` (3, the owner's choice; it was 5 until 2026-11-27) most recently used tabs keep a `PDFView`, because each one holds
  ~35–50 MB of rendered tiles. Others `unloadView()` (saving the `PDFDestination` and scale) and `loadView()` +
  `restorePositionIfNeeded()` on return. `ReaderTab.pdfView` is therefore optional.
- Closing tabs (`closeTab(at:)`, Close Other Tabs, closing the window) must call `unloadView()` too. AppKit/PDFKit keep
  a closed tab's `PDFView` alive, and with its document still set it holds its pages until Lookup quits.
  `Checks/memory` measures this.
- ⌃⇥ "recent tab", Settings ▸ Switching tabs: with `Preferences.quickTapGoesBack` off, every ⌃⇥ (⌃⇧⇥) goes straight
  to the next (previous) tab in sidebar order, held or not, and the menu items read "Cycle to Next/Previous Tab". On
  (default): a quick tap (hold modifiers — ⌘/⌃/⌥ of the current recentTab shortcuts — released within
  `Preferences.quickTapMilliseconds`, default 200, clamped 50…1000) goes to the previously used tab (`recentTabs`), so
  tapping toggles two tabs. Still holding after that, or another ⇥ before then, walks the *sidebar order* from the tab it started on (`recentSwitch.start` +
  `steps`, wrapping; ⌃⇧⇥ goes up; two quick taps = two tabs down). The first keyDown only records a pending walk,
  installs a local `.flagsChanged` monitor and schedules `startSidebarWalk`. Releasing the modifiers commits
  (`finishRecentSwitch(letGo: true)`: a still-pending walk goes to the previous tab); a click, resign key or close just
  stops. The menu item (no held modifier) goes to the previous tab at once. In a split, every ⌃⇥ stays in the half
  you're in (the owner's rule): the walk and Cycle pass over the other half's tab (`tabIndex(steps:from:)`), and the
  quick tap goes to the most recent tab that's on screen in neither half (none used yet: the next one down). Checks:
  the tabs test (focus only); the split test (quiet) for the split rule.

**The blank window** (StartView.swift, `AppDelegate.showStartWindow`; the owner's design, 2026-12-12). Lookup started
with no PDF, or its Dock icon clicked with no window open (`applicationShouldHandleReopen`), shows a reader window with
no tabs and a `StartView` in it (`ReaderContentView.showStart`, under any ⌘K bar): Lookup's mark (drawn in code, no
image read), Open PDF… and Restore Last Session as clickable `StartRow`s with their current shortcuts
(`ShortcutStore.didChange`), and a hint (drop a PDF, ⌘K). Restore shows only with a saved session, with "1 window, 11
tabs" (`StartView.summary`). It replaced the Open panel, which blocked the app until a file was chosen. While it
shows (`showsStart`), relayout hides the sidebar, contents panel and strips and there's no peek. It's an ordinary
`ReaderWindowController` with no tabs, so a PDF opened (`frontmostReader`), dropped or chosen in ⌘K (enabled for it)
fills it, and the first `show` takes the view away; ⌘W closes it; `readerControllers` leaves it out, so it's never in a
session, ⌘L or a merge. `restoreLastSession` closes it once something came back. One at a time. Measured: drawn 132 ms
after launch (LOOKUP_TIMING); 65 MB in the quiet test app, the same as with the Open panel shown (+1 MB). Checks: the
blank test app (quiet; started with no PDF).

**Moving tabs between windows** (ReaderWindowController "Windows", `AppDelegate.moveToNewWindow`). A tab moves as
the same `ReaderTab` object (position, zoom, history, find query, contents state go along); only its `PDFView` is
unloaded and remade in the new window. Moving isn't closing: nothing goes to `RecentlyClosed`.
- **Open in New Window** (⌃W, also in the page's right-click menu via `ReaderView.pageMenuItems`, after Open in Split View, which
  prepends to a *copy* of PDFKit's own menu, and in a tab's right-click menu): `take(_:)` (= `removeTab(at:)`, the
  closing path minus ⇧⌘T, so a split ends the same way) then `adopt([tab], selecting:)` in a new window cascaded
  from the old one. Disabled for a window's only tab.
- **Name Window…** (no default shortcut): an `NSAlert` sheet; `setName` (blank = nil). `window.title` = name ?? the
  current PDF's file name (`updateWindowTitle`), which the Window menu and Mission Control show. Saved in
  `SavedWindow.name` (optional, older sessions load), so ⌃⇧T and ⇧⌘T bring it back.
- **Merge All Windows** (⌃⇧W) / **Window ▸ Merge Window With** (no shortcut; a submenu `MergeWindowList` fills in
  `menuNeedsUpdate`, items tagged with the window number so they don't retain controllers): `merge(_:)` —
  each other window's `takeAllTabs()` (unloads, closes it) then `adopt`, appended front window first. The window
  you're in keeps its name, split and tab on screen. The submenu's parent item has a no-op action
  (`mergeWindowList:`) only so validation greys it out with one window. Avoid NSWindow's own `mergeAllWindows:`
  / `moveTabToNewWindow:` selectors, which the window would catch first.
- `menuLabel` ("c.pdf + 3 tabs", or the name) lists a window in Merge Window With.

**Layout** is manual frame layout (`resizeSubviews` / `relayout()`), not Auto Layout (the Settings and Help windows are
the exceptions). `ReaderContentView` places, left to right, the tab sidebar, the contents panel and the selected PDF (the
owner wants this order; with the sidebar hidden the panel sits at the window's left edge, and with tabs on top it sits
below the bar). The panel is layered under the sidebar and slides out from under its edge. The window uses
`.fullSizeContentView` with a transparent, hidden titlebar, so layout offsets by the titlebar height
(`bounds.height - window.contentLayoutRect.height`, which is 0 in full screen; relayout on full-screen enter/exit).
Hiding/showing either bar animates its reveal value (`tabsReveal` / `contentsReveal`, 0…1) from one shared
`CADisplayLink` (`slides`). Each frame re-runs the same `relayout()`, and the duration comes from
`Preferences.tabBarAnimationDuration` (0 = instant; Reduce Motion and occluded windows also skip it). During a slide
the PDF view takes its final size once and then only moves, its left edge stuck to the moving bar (the panel rides
along with the sidebar's edge the same way). The owner asked for
this: resizing it every frame makes PDFKit re-render the page. Position changes (side ↔ top) never animate. Width
clamps keep at least 200pt for the page. The resize strips (sidebar, contents panel, split divider) are 7pt (10pt for
the 4pt split divider) and reach a few points into the page; PDFKit sets its own pointer on every mouse move over the
page, so `ReaderView.mouseMoved`/`cursorUpdate` yield to a strip that's topmost there
(`ReaderContentView.resizeCursor(atWindowPoint:)`), and the strips re-set their pointer on every move too.

**Peeking** (hidden sidebar at the left edge, side position only, `Preferences.showsSidebarAtLeftEdge`). A 6pt
`HoverZone` (tracking area, `hitTest` → nil so clicks pass through) sits on the left edge below the title bar. Resting
the pointer there for 0.12 s slides the sidebar in *over* the panel and page (`overlaying`: `contentsLeftEdge` treats
the bar as taking no room, so nothing else moves or re-renders). A window-wide `.mouseMoved` tracking area, added only
while peeking (`.assumeInside`, since the pointer is already inside), slides it away 0.25 s after the pointer is right
of the sidebar or out of the window, re-checking the real pointer first. `overlaying` stays true until the bar is
fully gone. The sidebar's edge can be dragged while it peeks (the owner's request, 2026-12-12): one `sidebarWidth` for
peeking and shown; the strip, reaching 4pt past the edge, counts as the sidebar (`isOverPeekingSidebar`), and while it's
dragged (`draggingSidebar`) the peek doesn't slide away; let go off the sidebar, it slides away as if just left. The
contents panel's strip is hidden while `overlaying`, so it isn't dragged by mistake (it also lay above the sidebar). Showing the sidebar for real (⌃⌘S) or moving tabs to the top drops the peek on the spot; losing key
status ends it; a closing window finishes its slides and then drops the peek (`dropPeek`, no slide: one started
after `windowWillClose` would never end and keep the view), and `windowDidResignKey` does nothing once `isClosed`.
Over a peeking sidebar or the ⌘K backdrop, `ReaderView.mouseMoved` / `cursorUpdate` set the arrow when
`!isPointerOnPage` (PDFKit would set its text or link pointer from the page underneath). Testing: posted mouse events don't reliably drive tracking areas (AppKit uses the real pointer), so
call the zone's `mouseEntered`/`mouseExited` and the view's `mouseMoved` directly, and skip checks if the real
pointer crossed the test window (the check first moves its window to the other half of the screen from the pointer,
so a mouse left resting while the owner is away doesn't skip them all).
`TabStripView` is a single view with vertical/horizontal orientation. Rows are sized from `bounds` and the scroller is
forced to overlay, because legacy scroll bars otherwise crush the 36pt top bar. `slots()` (first row frame + step)
places the rows for both the layout and dragging.
**Dragging tabs to reorder:** a press selects the tab at once (as clicking always has; in a split that puts it in
the half you're in); 4pt of movement lifts it (z-position, shadow, 0.92 alpha), it follows the pointer along the list,
the others animate into the slots they'd have (`makeRoom`), `documentView.autoscroll` scrolls a long list, and the drop
slot is the one the tab's middle is over (`dropIndex`, pure). Release → `tabStrip(_:moveTabFrom:to:)` →
`ReaderWindowController.moveTab`, which reorders `tabs` (selection, split partner and recent order follow the tab
objects) and reloads the list; rows are reused by position, so the end state is just a relayout. The session saves
the new order; ⌘1–9 use it. Checks drive the row's mouse handlers directly, with every event measured from the press
point (the row itself moves along).

**Table of contents** (ContentsPanel.swift). The PDF's outline in an `NSOutlineView` whose items are the
`PDFOutline` objects themselves (PDFKit keeps them identical across calls). Each tab has a lazy `ContentsState`
(outline root, expanded items, scroll offset, `ContentsIndex` of entries sorted by page, then how far down
the page as shown (`PDFDestination.down(on:)`, turned pages included), for "which chapter is on screen"); the panel saves into it when switching tabs. While open, the panel observes the selected `PDFView`'s
clip-view bounds and page changes; the reading position is a line 15% below the top of the view, at most 120pt
(`PDFView.readingLines`; the bottom edge
once scrolled to the very end). A clicked entry stays highlighted until scrolling reaches a different entry. Closed,
it observes nothing. Launch cost is kept off the first frame: a new window fills the list, and long outlines build
their index, from a zero-delay timer, which fires after the window has drawn (`DispatchQueue.main.async` would run
before it). Making ~26 rows costs ~10 ms, which is why. Rows mimic the tab list (`frameOfCell` / `frameOfOutlineCell`
inset by 10pt, rounded selection). The list refuses first responder so keys keep scrolling the page. A click (and
⌘;'s chapters) goes through `PDFView.goKeepingSideways` (Navigation.swift): while the entry's spot is in view across,
its x becomes "unspecified", which PDFKit honours by not scrolling sideways; PDFKit otherwise puts the spot (a
heading's left edge) at the view's left edge, which in a document wider than most pages (a wide plate somewhere:
Shankar QFT) slid the page under the panel (the owner's screen recording, 2026-12-10). Zoomed in with the spot off to
the side, it's still scrolled to. Checked in the madecontents test app (a wide last page in `contents-plain.pdf`).

**Search bar** (⌘K, TabSearch.swift). Finds open tabs in every reader window plus recent PDFs
(`NSDocumentController.recentDocumentURLs`, which `AppDelegate.open` feeds). `TabSearchMatcher` is pure and
window-free. Every word must match the title (prefix > word start > contiguous > scattered letters) or the folder
(word start or contiguous only). Ties go to tabs before recents, then `ReaderTab.lastUsed`, a cross-window counter
bumped in `markRecent` and when a window resigns key; the current tab comes last. Text is folded one `Character` at a
time so the bold ranges map back to the original UTF-16 (é, decomposed accents, ß→ss). `TabSearchView` is the
overlay `ReaderContentView.overlay`:
- **Look:** a `.withinWindow` `NSVisualEffectView` at 0.7 alpha plus a 30% black dim (with Reduce
  Transparency, no blur and a ~66% dim: white behind it becomes #575757, `Look.dimWithoutBlur`). The field panel has a white glow, set through `NSView.shadow` with `clipsToBounds = false`: on a
  layer-backed view AppKit keeps the layer's `shadowOpacity` at 0 unless the view has a `shadow`, so a shadow set
  straight on the layer draws nothing (it never showed until this was found). The panels are siblings of the effect
  view, so its vibrancy doesn't wash out the text. Every tunable value (blur, dim, glow, width, vertical position, font and
  icon sizes, rows) is in the file-level `Look` enum in TabSearch.swift; keep new ones there.
- **Keys:** the field keeps focus (the table refuses first responder). `control(_:textView:doCommandBy:)` maps
  ↑↓/⌃P⌃N/⇥/page keys, Return and Esc, and does nothing while text is being composed (`hasMarkedText`).
- **Modes** (`ReaderWindowController.searchMode`): `.tabs` (⌘K), `.split` (⇧⌘\), `.windows` (⌘L, Search
  Windows…) and `.contents` (⌘;, see Bookmarks): one `TabSearchView`, so the geometry is the same by construction. ⌘L lists `.window` candidates
  (title = window name or its PDF, `folder` = its tabs' titles for matching, `detail` = "3 tabs: a, b, c", shown only,
  cut at the end); the window you're in comes last; choosing one calls `bringToFront()` (deminiaturizes). ⌘L over an
  open ⌘K bar switches lists, ⌘L over ⌘L closes. In ⌘K, a tab in another window shows "folder · in Physics" (or
  "in the a window") via `detail`; choosing it brings that window to the front.
- **Closing:** `ReaderWindowController.closeTabSearch` runs at the top of `show(_:)` (any tab change), on ⌘W (which
  then closes only the bar), on resign key and on close. Results keep only weak `SearchTarget`s. A click on a
  panel's margin reaches `TabSearchView.mouseDown` through the responder chain (the panels are plain views), so it
  checks `isOnPanel` and only a click outside both panels closes the bar. Find opened over the bar (⌘G with a
  remembered query, ⌘E) closes it with `restoreFocus: !focus`, ⌥⌘G and ⇧⌘N close it first, and ⌘; ends any typing
  (`makeFirstResponder(nil)`) before reading the bookmarks, so a rename in progress is listed as typed.
- **Edit menu:** it now has Undo/Redo/Cut/Paste so ⌘Z/⌘X/⌘V work in the field.
- **Testing:** blur and PDF pages don't show in `cacheDisplay`.

**Find in the PDF** (⌘F, Find.swift). A small bar (`FindBarView`) over the page's top-right corner, placed by
`ReaderContentView.findBar` against the window's right edge (so it doesn't drift during slides) and under the ⌘K bar.
`FindController` (one per window, made on first ⌘F) searches the selected tab; the bar closes when the tab changes, on
Esc, ⌘W (closes only the bar) and window close, and each tab remembers its query (`ReaderTab.findQuery`).
- **No PDFKit find:** `findString`/`beginFindString` make the document lay out every page's text and keep it (~300 MB
  for a 500-page book, until the tab closes). `ReaderTab.pageText` (`PageText`) instead reads each page's `string` once,
  on a background queue, from a *separate* `PDFDocument` of the same file, reopened every 20 pages (that caps the peak
  at ~20 MB; one copy for the whole book peaks near 200 MB). Batches of 10 pages reach the main thread in order;
  `FindMatcher` (pure, window-free) searches them in milliseconds. Matches are `(page, NSRange)` in `PDFPage.string`
  coordinates, which `page.selection(for:)` maps back exactly.
- **Matching:** case and accents ignored (`NSString` options); whitespace between query words matches any run of
  whitespace or none, so phrases broken across lines are found (PDFKit's own find misses those).
- **Highlights** only for matches on the pages in view (a selection lays out its page's text): rebuilt when the pages
  in view or the current match change (clip-view bounds observer), or when new matches land on screen.
  `PDFView.visiblePages` is empty right after a long `go(to:)` and its notice fires then, so the pages in view come
  from `page(for:nearest:)` at the view's top and bottom edges, each probed a quarter in from both sides too
  (`pagesInView`: with two pages side by side the middle is the gap). On a turned page the match is aimed at in view
  space and converted to the page's (its axes are turned).
- A new search makes current the first match on the reading page or later. A match is scrolled to a third of the way
  down only if it isn't already clear of the bar.

**Back / forward, reopening, sessions** (Navigation.swift). A `ReadingPosition` is a page index plus the point at
the view's top-left (`currentDestination`) and the zoom (nil = fit width); it's `Codable`, and `ReaderTab` stores its
unloaded position as one.
- **Back / forward (⌘[ / ⌘], Go menu):** each `ReaderTab` owns a `NavigationHistory` (browser-like back/forward
  lists, capped at 50), so it survives unloading. Only *jumps* are recorded: a click on a link to a place in the PDF
  and a table of contents click (`ReaderView.recordingJump`). Find, restoring a tab and scrolling aren't.
  - **Link clicks:** PDFKit handles the press in its own loop (`trackMouse:forAnnotation:`, which takes the release
    from the queue) and follows the link with `goToDestination:` *after* the click is over: ~1 ms later in checks,
    ~30 ms later once in the owner's Lookup. Waiting one turn after mouseUp missed that, so ⌘[ had nowhere to go.
    `ReaderView.mouseDown` now notes a `LinkClick` (where the reader was, the link's page) and `pageScrolled` reports
    the jump on the first move away that shows that page, within `linkFollowWait` (1 s). A drag from the link (4pt)
    drops it. Checks: `linkclick` (quiet: PDFKit's move held back 50 / 300 ms; focus: real clicks).
  PDFKit's own `goBack`/`canGoBack` history is not used: it records every `go(to:)` (find, restore, contents) and
  dies with the view. Going back keeps the zoom. The actions are named `goBackInPDF:`/`goForwardInPDF:` because
  `PDFView` itself implements `goBack:` and would catch the menu action first. Posted clicks don't reach a quiet
  window, and don't follow links in a window that isn't key, so only focus runs post real clicks; quiet checks hand
  the press to the view, after queueing the release for PDFKit's loop (otherwise it waits forever).
- **Reopen closed tab (⇧⌘T):** `RecentlyClosed` (app-wide, last 20, not saved across launches) gets a `.tab` from
  `closeTab(at:)` and Close Other Tabs, and a `.window` (all its tabs, the selected one, the frame) from
  `windowWillClose` when 2+ tabs were open. Reopening opens at the saved position (`addTab(…position:)`).
- **Restore last session (⌃⇧T):** `applicationShouldTerminate` saves every open window front to back (`Session`,
  JSON under `"lastSession"`); an empty session never overwrites a saved one. Restoring skips files that are open
  already. A closed window's controller lingers until the next turn, so `ReaderWindowController.isClosed` keeps it
  out of `readerControllers` (and of "already open" / session saving).
- **Quit warning** (`Preferences.warnsBeforeQuitting`, default on, checkbox in Settings): only when the quit isn't an
  Apple event, i.e. ⌘Q / the menu. Dock quit, `osascript … quit`, log out and shut down never ask. The alert's
  "Don't ask again" turns the setting off.

**Title banner** (TitleBanner.swift, `ReaderContentView` "Title banner"). After a real tab switch `show(_:)` flashes the
PDF's name at the top centre of the page (the half you're in), styled like the find bar, for `titleShowTime` (1 s),
then fades. "Real" = a different tab from the one `show` last put on screen (`lastShownTab`, by identity), so a
window's first tab, re-selecting, splitting, swapping halves and un-splitting don't flash. While ⌃⇥ walks, it stays
up (`flashTitle(stays:)`) until `finishRecentSwitch` calls `releaseTitle()`. It's made on the first switch (no launch
cost), sits over the pages and under the panels, never takes clicks, moves below the find bar if they'd overlap, and
posts a VoiceOver announcement. It's as wide as the name on one line, up to the page's width minus margins (no fixed
cap: some of the owner's file names are ~600pt); a longer name wraps onto up to 3 lines (`size(fitting:)`) instead of
being cut short.

**Search folders** (FolderSearch.swift, Settings ▸ Search Folders). ⌘K (and the ⇧⌘\ split list) also offers PDFs from
`Preferences.searchFolders` (default ~/Downloads only, since 2026-12-01; the owner's list, with ~/Drive/Books, is saved
in their settings; + / − in Settings) and all their subfolders, when
`Preferences.searchesFolders` (default on). `FolderScan.pdfs` walks them (skips hidden files/folders and package
insides, doesn't follow folder links, resolves symlinks, dedupes overlaps, newest first, caps at 20,000).
`FolderLibrary.shared` keeps the last scan; `openSearch` shows it straight away and starts a background rescan, and
`FolderLibrary.didChange` makes an open bar swap in the new list (`TabSearchView.replaceCandidates`, keeping the
query). Nothing is scanned at launch. Folder PDFs are `TabSearchCandidate.Kind.folder` (folder icon, path as detail),
ranked after tabs and recents for equal matches (most recently modified first); a file that's open or recent appears
once. ~/Downloads is privacy-protected: the first scan makes macOS ask the owner for access (this shell can't read it
at all, so the checks use their own folder tree).

**Page box** (PageBox.swift, `ReaderView` "Page box"). "10 / 120" at the bottom right of each page view (each half of
a split has its own), with the find bar's height, colour, border and shadow. It's a subview of the `PDFView` kept on
top of PDFKit's own views (`didAddSubview`), faded out (alpha 0, `hitTest` → nil) when not shown, but its tracking
area still works, so resting the pointer there shows it.
- **When it shows:** the clip view's bounds observer counts only real movement (scrolling, jumps): not a page's first
  layout, not sub-point nudges (PDFKit moves the origin by ~1e-9 when a view goes back on screen), and not the 0.3 s
  after the view's size or zoom changes (PDFKit re-fits the page in several steps after a resize or split). It fades
  1.2 s after movement stops, 0.6 s after the pointer leaves; it stays while hovered or while typing.
- **Printed page numbers:** `PDFPage.label` (PDFKit returns "N" for files without labels). `PageNumbers.text` shows
  the label, plus "· file page / count" when they differ; `PageNumbers.page(for:)` takes a typed label first
  (case-insensitive, nearest to the current page if repeated), else a plain number as the file's page.
- **Typing:** click the number (`PageNumberField` says when it takes the keys, so typing starts then, not at the first
  key) or ⌥⌘G (`goToPageNumber:` → `beginPageEntry`); Return → `goToTypedPage` (a bad page
  beeps and stays open), wrapped in `recordingJump`, so ⌘[ undoes it; Esc / clicking away cancels. ⌘G stays Find Next.
  Typing ended because something else took the keys (`PageBoxView.onLeft`: a click elsewhere, the ⌘K or find bar)
  calls `finishPageEntry(refocus: false)`: taking them back mid-transfer bounced it (in a split, into this half);
  Esc and Tab / ⇧Tab refocus the page.
- Scrolling over the box (and over the find bar) is forwarded to the PDFView's inner scroll view: `PDFView` itself
  never handles `scrollWheel:`. `ReaderView.mouseMoved` leaves the pointer to the box while over it.
- `Checks/out/pdfs/labels.pdf` (i–iv, then 1…) comes from `make_toc_pdf.py … labels`, outside `pdfs/toc/` (the
  contents-index check reads every PDF there).

**Fit page** (⌘0, View ▸ Fit Page, checked while on; `ReaderView` "Fit page"). Zooms so the page in the middle of
the view, plus PDFKit's page-break gaps (`pageBreakMargins`, in page points: they grow with the zoom), fills the
height or the width, and centres it (clip view scroll; the document view is in page points, zoom is magnification).
`fitsPage` stays on until another zoom: `setFrameSize` (window, sidebar, split) fits the middle page again, a scale
change it didn't make (`.PDFViewScaleChanged`) or `autoScales = true` ends it. Saved as `ReadingPosition.fitsPage`
(optional), so unloading, ⇧⌘T and sessions bring it back fitted to the new size. Each split half has its own.

**Copying text** (CopyText.swift; Settings ▸ General ▸ Copying, `Preferences.copiesCleanText`, default on).
`ReaderView.copy(_:)` (⌘C and PDFKit's right-click Copy) puts `CleanText.text(of:)` on `copyPasteboard` (the general
pasteboard; checks set a private one so the owner's clipboard is never touched): the selection's lines
(`selectionsByLine`, with their bounds mapped through the page's rotation, so turned pages are measured as shown; a
line with null or empty bounds is skipped before PDFKit is asked for its text — on some pages, e.g. Schwartz p535,
asking crashes inside PDFKit) joined into paragraphs by `CleanText.paragraphs` (pure). PDFKit marks no paragraphs, so a new one starts where the
next line is indented (0.8–4 line heights in; not a hanging indent — the line sticking out runs to the column's far
side and starts with a list mark such as •, [12], [Ein05], 3., (b) — a bullet only on its own or before a space,
letter or digit —, or the lines after stay in; not when that line is a paragraph's later line, after a full line
that starts no item, unless it has a bullet or bracketed label, or a weaker mark after a line ending a sentence; a
marked line coming back out starts a new item only after such an item), after a short line ending a sentence (. ? ! : … 。！？, past
closing quotes and brackets, and past a footnote mark: up to 3 trailing digits in a smaller font, read from the
selection's attributed string), or after extra space. Extra space is measured against the page's usual gap between
full lines inside sentences (a spaced list's gaps don't count) when it repeats (at least 3 gaps, half alike) and the
page is spaced out (double spacing then isn't a
paragraph per line; with few lines selected the whole page is measured); otherwise it's > 0.8 line heights, as
before. A line higher up (the next column, equation pieces) and a page break run on.
Right-to-left lines (most letters RTL) measure indents and short lines from the right. A hyphen at a line's end goes
if the joined word is a word in the owner's main spelling language (`NSSpellChecker.language()` — with all 34 of
their languages "wellknown" passed), or in US English when the main one is another English (`spellingLanguages`: the
owner's en_IN, like en_GB, lacks "magnetization"), stays before a capital or digit ("Navier-Stokes", "10-12"); a soft hyphen always
goes. Lines of Chinese, Japanese, Thai and the like join with no space. Ligatures (U+FB00–FB06) become letters;
paragraphs are separated by a blank line. Joining appends in place (a whole book's Select All + Copy: ~0.1 s; it was
quadratic). Off, Copy is PDFKit's own. Edit ▸ Copy As Laid Out (⌥⌘C, `copyAsLaidOut`) copies `selection.string` as is
(`CleanText.laidOutText`): a selection holding a line with null bounds (`isUnplaced`) crashes PDFKit's `string` and its
own Copy, so such a selection is copied line by line without those lines; Copy with clean copying off, ⇧⌘H's text
check (`CleanText.hasText`) and a highlight's text go the same way.

**Page layout** (PageLayout.swift; View ▸ Page Layout). PDFKit's four display modes (Single Page, Single Page
Continuous — the default —, Two Pages, Two Pages Continuous; the same as its right-click menu) and Cover Alone
(`displaysAsBook`: page 1 alone, then 2–3), for the tab in the half you're in (`ReaderWindowController.setPageLayout`,
one action, the item's tag is the layout; `toggleCoverAlone`, two-page layouts only), ticked by validation. Each tab
keeps its own: `ReadingPosition.layout` (raw value; nil = the default) and `coverAlone` are saved with the position,
and `go(to:applyingScale: true)` applies them first, so unloading, ⇧⌘T and sessions bring them back. Switching keeps the
spot (`relayOut`) and refits a fitted page. Fit Page measures a row: Two Pages Continuous is two pages each with their
gaps (PDFKit lays them 2 × (page + 8) wide); one page or spread at a time, the document view is exactly what's shown,
so it fits that. No default shortcuts (commands `layoutSinglePage` … and `coverAlone`, assignable in Settings).
View ▸ Next Page / Previous Page (commands `nextPage`, `previousPage`, no default shortcuts; actions
`nextPageInPDF:` / `previousPageInPDF:`, named apart from PDFView's `goToNextPage:`). The page's right-click menu leaves
out PDFKit's own layout and next/previous page items (`ReaderView.dropPageItems`, by their actions; the owner's choice,
2026-12-12): they're in the View menu. One page or spread at a time, turning the page can leave the scroll position where it was, so `ReaderView.pageChanged`
(`.PDFViewPageChanged`) counts a page change as movement (page box, link-jump recording) there.

**Bookmarks** (Bookmarks.swift; Go menu, the contents panel, ⌘;). ⌘D (`addBookmark` → `addBookmarkHere`, the half
you're in) marks the spot at the top of the window (`readingPosition`, zoom dropped) with an automatic name, never
asking: the contents entry at the line a little below the top (`PDFView.readingLinesBelowTop`: the panel's reading
line without its bottom-edge rule at the very end; the top of the window itself lands a hair above a chapter's start
after jumping there) + " · p. " + the printed page of the spot, the page it opens at (`BookmarkNaming`), or just
"p. N". The reading line (`readingLines`) is probed a quarter in from each side, giving one position per page it
crosses: with two pages side by side, the right page's entry counts if it starts on that page at or above the line,
otherwise the left page's (`ContentsIndex.entry(lines:)`, `PDFDocument.bookmark(in:at:)`); the contents highlight,
⌘;'s pick, names and the bookmark highlight all use this rule. The same spot (`isAt`, within 2pt) is never added twice; the title banner says
"Bookmarked: …" / "Already bookmarked: …". No ribbon, not in ⌘K (the owner's choices). Order is page order, then
top to bottom as the page is *shown* (`ReadingPosition.down(rotation:)`: on a turned page "down" runs along x;
`PDFDocument.inPageOrder`, `comesBefore(_:rotation:)`).
- **Saved** in `BookmarkStore.shared` (through `SavedEntries`, as highlights and read text are):
  Application Support/<bundle id>/bookmarks.json (test apps: their own), read on
  first use (never at launch; `hasRead` for checks), written after each change, posts `BookmarkStore.didChange`. Never
  in the PDF. An unreadable file is moved aside (bookmarks-unreadable-<time>.json), never written over. The store
  takes a `BookmarkKey` (path, permanent ID, page count, file number), not a PDFDocument, so Undo's records don't keep
  a closed tab's pages. A PDF's entry (`BookmarkMatching`, pure) is the one with its path; else, when that path no
  longer exists (renamed or moved), one with the same page count and first the same file number ("volume UUID:inode",
  `BookmarkKey.fileID`, unless the IDs differ: copies moved together each keep their own), else the same permanent ID
  (`PDFDocument.permanentID`, the trailer's first /ID: a PDF moved to another disk is a new file there); its path and
  number are then updated (highlights update a saved number only when none was saved: Undo's records may know a
  replaced file by its old number; `SavedEntries.FileNumberUpdate`). Copies share the ID but keep their own (path wins). A window closing (`windowWillClose`,
  `takeAllTabs`) or the app quitting first ends any typing (`makeFirstResponder(nil)`), so a rename in progress is
  saved.
- **Go menu:** Add Bookmark, Bookmarks (`BookmarksMenu`: the key window's bookmarks only — none behind About,
  Settings or Help; checks set `reader` —, filled in `menuNeedsUpdate`, item tag = position in page order →
  `goToBookmark:`, validated like the other tab actions), Next / Previous Bookmark (no default keys; `stepBookmark`,
  from the spot at the top; going to a bookmark doesn't always put it at the top — a page shown whole, a spread's
  right page, the PDF's end — so while the view is still where the last step left it (`lastBookmarkStep`), the next
  step counts from that bookmark, and one that wouldn't move the view is passed over; a beep past the end). Every jump
  goes through `recordingJump`, so ⌘[ comes back.
- **Contents panel** (ContentsPanel.swift): a Contents | Bookmarks switch at the top (`sideSwitch`, remembered in
  `Preferences.contentsShowsBookmarks`); the Bookmarks side is a `BookmarkTableView` in page order, name + page, with
  the last bookmark at or above the reading line highlighted (a clicked one stays highlighted, across reloads, until
  the reading line reaches another). Several chosen rows (here and on the Highlights side) are chosen again by id
  after a reload (`chosenIDs` / `keepChosen`: reloadData keeps row numbers, so they'd land on other items); with
  fewer than two left, none, and the reading position picks the row. A rename scrolls its row into view first and is
  dropped if the field gets no editor. With the panel closed, a tab leaving the window (`removeTab`, Close Other
  Tabs) makes the panel `forget` its PDF if it still shows it; reopening on the same tab calls `updateVisibility`
  (the Highlights side is active only while tracking). `giveKeysToPage` falls back to the window's current page once
  the panel follows none (a click during its close slide). Only the Bookmarks side reads the store, in `loadState` (after a new window's
  first draw); changes while the Contents side shows or the panel is closed just mark it stale. Click jumps; Return or
  double-click renames in place (`beginRenaming`: Return saves, Esc or a blank name keeps the old one; a rename carries
  on through bookmark changes elsewhere — the list is read again when it ends — unless its bookmark is gone; ended by
  a click elsewhere, the keys stay there: `finishRenaming(refocus:)`); ⌫ deletes, ⌘Z (the window's undo manager,
  selector-based undo and redo) brings it back, replacing one made at that spot meanwhile (Redo puts that one back:
  `DeletedBookmark.displaced`); Esc gives keys back to the page. Tab / ⇧Tab ends a rename like Return (keys stay in
  the list). A rename ended by a click elsewhere holds reloads until that click is done (`holdsReloads`), so it acts on
  the rows it was aimed at. Unlike the contents list it takes first responder, so those keys reach it; whenever the list goes away
  (switching to Contents, emptied, the panel hiding: `isHidden` willSet) and has the keys, they go back to the page
  (`releaseKeys`), or the window would keep them. Empty: "No bookmarks yet. Press ⌘D to mark this spot." (the
  current shortcut, updated on `ShortcutStore.didChange`).
- **⌘; Search Contents, Bookmarks and Highlights** (`searchContents`, `openContentsSearch`, search mode `.contents`):
  the ⌘K bar over the current PDF's bookmarks (`Kind.bookmark`), highlights and notes (`.highlight` / `.note`) and
  every contents entry (`.chapter`, in book order through
  `recency`; folder/detail = "in <top-level entry>" for anything deeper), matched like ⌘K, the page on the right
  (`TabSearchCandidate.trailing`). Nothing typed: bookmarks, then highlights and notes, then the contents; the entry the panel would highlight
  (at `readingLine`) is picked first (`begin(selecting:)`). Return jumps (recorded), Esc closes, works with the panel closed; with neither:
  "This PDF has no table of contents, bookmarks or highlights." (`nothingToSearch`). Folder rescans don't replace this list.
- Checks: bookmarks-store (window-free: matching, names, order, saving, ⌘; ranking) and the bookmarks test app.

**Link preview** (LinkPreview.swift, `ReaderView` "Link preview"). Resting the pointer on a link
(`linkTarget(at:)`: `.place` for a destination or a GoTo action — `internalLink(at:)`, the same test the Back history
uses — or `.address` for a web link) for `LinkPreviewLook.delay` (Settings, default 0.4 s) shows a `LinkPreviewView` (the find bar's look, 2pt dark
frame) with one `CGImage`: from the spot clicking would bring to the top of the window (`LinkPreviewLayout.region`, a
little left of / above the destination point; an unspecified coordinate = page edge/top), at the reader's zoom
clamped to 1…2, at most `LinkPreviewLook.maxSize` (Settings, default 600×240). Placed **above the link** (the owner's
choice), below only if there's no room above, else on the roomier side, shorter (`LinkPreviewLayout.frame`, pure, y
up; `upright` converts for a flipped view); kept inside the page view, so a split half has its own.
- **What it shows** is a `LinkPreviewPosition` (page, `down` from its top — past the page's height is the gap below
  it —, `left`), counted from the page *as shown* (`PDFPage.shownSize`: its box, turned by its rotation), drawn by
  `LinkPreview.image(of:at:…)` as a strip: white pages, then `pageGap` of the page-area colour and the next page.
  `draw(with:to:)` puts the shown page at 0,0 in its own space (box corner removed, rotation applied; checked against
  PDFKit's thumbnails), so parts are cut in that space, never in page space (a crop box away from 0,0 once shifted
  the picture). Previews *into* a turned page are skipped; turned pages scrolled onto are fine. `LinkPreviewLayout.scrolled` (pure) moves it across pages and keeps it in the document
  (not above page 1, not past the last page's end, not past a page's sides).
- **Inside it:** while shown, the panel's `hitTest` returns itself, so scrolls (`scrollLinkPreview`: re-draws, the page
  doesn't move; a wheel step is `wheelStep` points) and clicks (`goToLinkPreview`: the panel's top-left to the
  window's top, mapped back to page space with `transform(for:).inverted()`, in `recordingJump`, so ⌘[ undoes it;
  it first makes this view first responder, so a split's other half becomes current, as a link click does) go to it; the pointer is a pointing hand there. Moving from the
  link into the panel keeps it (the panel's frame grown by the gap counts); off both, a shown preview waits
  `leaveGrace` (0.15 s) before going, a waiting one goes at once.
- **Watching:** `mouseMoved` starts it; a timer (`watchPointer`: 0.05 s while waiting out the delay or the leave
  grace, 0.25 s once it was tried — one try per hover, `LinkHover.tried`) re-checks the real pointer
  (`window.mouseLocationOutsideOfEventStream`, or `pointerLocation` in checks), that the page isn't covered there (hit
  test: a peeking sidebar, the ⌘K bar, the page box, a note box, the reading progress box: `isPointerOnPage`), and key window + active app (`linkPreviewNeedsKeyWindow`, off in checks). Ends
  on page scroll, zoom, resize, a click on the page, keyDown, tab switch, document change; hiding drops the image.
- **Web links** (`linkTarget(at:)` → `.address`: a URL or a URL action) get a `LinkAddressView` instead: one line,
  `LinkPreviewLayout.address` (the real host from `URLComponents.encodedHost` — no "name@", lookalikes stay xn-- —,
  no "https://"/"www.", path and query decoded, control and format characters such as RLO dropped; mailto: the
  address), cut in the middle when wider
  than the preview's width setting, `addressHeight` tall, placed by the same `frame` (with `minHeight` = its own
  height, so it never shrinks). Not interactive: it hides as soon as the pointer leaves the link.
- Subviews of `ReaderView` made on first use (`didAddSubview` keeps them over the page box). Drawing takes 1–3 ms
  (typed PDFs), ~12 ms (a scanned page); ~+4 MB while shown. Turned pages (rotation ≠ 0) get no preview. Settings
  (General, not in Help's box): `showsLinkPreviews`, and under it `linkPreviewDelay` (ms, 100…2000),
  `linkPreviewWidth` (200…1200) and `linkPreviewHeight` (100…800), greyed out while previews are off.

**Page colours** (PageColors.swift, PageThemeSettings.swift; View ▸ Page Colours, ⇧⌘D cycles, Settings ▸ General). A
`PageTheme` is a name plus what white paper and black text become (`paper`, `ink`). Normal, Sepia (#F4ECD8 / #5B4636)
and Dark (#1E1E1E / #DCDCDC) are built in (fixed ids "normal"/"sepia"/"dark"); the owner's own are saved as JSON under
`"pageThemes"` (`Preferences.customPageThemes`, add / update / delete), and `"pageColors"` holds the chosen theme's id
(a deleted one means Normal; old values still load). A name is required and no two may match ignoring case and outer
spaces (`PageTheme.nameProblem`). One choice for every PDF, plus `leavesFiguresAlone` (`"pageColorsLeaveFigures"`).
- **Drawing:** `AppDelegate.loadDocument` sets each document's delegate to `ThemedPages.shared`, whose `classForPage`
  makes its pages `ThemedPage`s (⌘F's text-reading copy stays plain). `ThemedPage.draw` draws the page into a bitmap
  the size of the clip in device pixels (`drawRecoloured`), maps every pixel with vImage (`recolourPixels`: lightness
  from black…white to ink…paper, the pixel's own colourfulness kept: out = ink + (paper − ink)·Y + (c − Y), one affine
  colour matrix), and draws that back one to one. A grey lands exactly on the theme; red stays red, blue stays blue,
  on any paper. ~1 ms per page on top of drawing it (scanned page 26 ms either way). An earlier version recoloured with
  blend-mode fills plus a `.color` pass to keep hues; that turned tinted themes' text and paper grey (fine only for
  grey themes), so it went.
- **Figures** (`leavesFiguresAlone`): `PageFigures.rects` reads the page's drawing instructions (CGPDFScanner: q/Q/cm,
  "Do" of an Image or Form XObject → its rect), cached per page; anything covering ≥80% of the page is the page
  itself (a scanned page) and is recoloured. After recolouring, the page is drawn again inside those rects on white.
  Inline images and figures drawn straight into the page (TikZ, old papers) aren't found. **`ThemedPage` must keep no
  stored properties**: PDFKit makes pages past Swift's initialisers, so a stored property read as zeroes and crashed;
  the cache is an associated object.
- PDFKit draws page tiles **on background threads** (measured: all of them), so the choice is read from
  `PageColors.current` (an `OSAllocatedUnfairLock`, set by `Preferences.changed()`, so Restore Defaults too).
  `ReaderView.settingsChanged` sees a new choice (`drawnColors`), ends a link preview and sets `needsDisplay` — the
  only nudge that made PDFKit redraw the pages on screen; PDFKit doesn't keep the flag readable, so checks count
  `ThemedPage.drawCount`. Link previews draw through the same pages, so they follow. Find highlights and selections
  are drawn by PDFKit on top, not recoloured.
- **Settings ▸ General ▸ Page colours** is `PageThemesView` (the list; the selected row is the theme in use; + / − /
  Edit…, built-ins can't be edited or deleted; − asks first) and the figures checkbox. `PageThemeEditor` is the New /
  Edit Theme sheet on Settings (kept in `PageThemeEditor.current` while open: a window doesn't keep its controller):
  name, paper and text colour wells, a preview (text, a link, red/green/blue) drawn with `recolourPixels`, Create /
  Save off while `nameProblem`. View ▸ Page Colours lists the themes afresh when it opens (`PageThemesMenu`, items
  tagged by position in `Preferences.pageThemes`) above New Theme…, Edit Themes… and Next Page Colours (commands).
  Restore Defaults resets the choice and the figures checkbox but keeps the owner's themes.

**Highlights and notes** (Highlights.swift: model, store, page marks; HighlightDrawing.swift; HighlightActions.swift:
making, notes, mouse, menus, marker mode, Undo, copying out; HighlightViews.swift: note box, shown note, palette,
swatches; HighlightList.swift: the panel's side; HighlightSettings.swift; the plan in Plans/highlights-and-notes.md).
- **Saved** like bookmarks, never in the PDF: `HighlightStore.shared`, Application Support/<bundle id>/highlights.json
  (its own file; an unreadable one moved aside), one `AnnotatedFile` per PDF found by `BookmarkMatching` (generic over
  `SavedPDFEntry`). A `Highlight` keeps its text as `TextPiece`s (ranges of `PDFPage.string`, as ⌘F's matches), one
  `PageRect` per line (page space, so drawing needs no text layout), its text (`CleanText`), colour id and optional note;
  a `PageNote` is a free note (icon's top-left in page space, `iconSize` 14 page points). Every change is a
  `HighlightChange` (add/replace by id, remove); applying one returns its opposite, which Undo applies
  (`HighlightUndoTarget`; Redo goes on the same undo manager, kept in the record). Read when a PDF opens:
  `AppDelegate.loadDocument` → `attach` after a zero-delay delay, so never on the first frame.
- **Drawing:** PDFKit draws pages on background threads, so each page carries an immutable `PageMarks` (rects, colour
  ids, pencils, note icons; an associated object set on the main thread), and colours come from `HighlightColors.current`
  (a lock, set by `Preferences.changed()`). `ThemedPage.draw` multiplies the highlights over the page: inside
  `drawRecoloured` when they take on the page colours (default), else after it, over the page drawn again on white
  inside them (like "leave figures alone"); note icons and pencils last. Redraw = `needsDisplay`
  (`highlightsChanged`, or `settingsChanged` seeing a new `drawnPalette`).
- **Making:** ⇧⌘H (`highlightOrMark`, stored as "H"+⇧⌘) highlights the selection, joining highlights it overlaps (notes
  kept), else starts / stops marker mode (the menu title follows). ⇧⌘N (`addNote`): selection → highlight + note box;
  else at the pointer the highlight's note or a new free note; off the page, the margin by the reading spot. Right-click
  items (`highlightMenuItems`) go below the window's own (Open in Split View, Open in New Window) and above PDFKit's; colours are a `SwatchRowView` row.
- **Notes:** `NoteEditorView` (TextKit 1: a TextKit 2 view freed after the box crashed asking it for layout) beside the
  highlight's last line (its last line in view, for one taller than the window) or the icon; its text area is sized in
  `init` (a box made at the size it keeps never gets a resize), clicks in its margin stay in it, and typing has its own
  undo list (`undoManager(for:)`: on the window's list the steps outlived the box). Saved 0.5 s after typing and on
  closing, through the session's key; one undo step per box, putting back the words only (a colour changed meanwhile
  stays); a free note left empty goes. It saves and closes before its view leaves the window (`viewWillMove(toWindow:)`:
  a tab closed, unloaded, moved or switched away from — removing a view sends no `textDidEndEditing`; a view's PDF
  changes only when its tab is unloaded, after that). Only Esc gives the keys back to the page: taking them while AppKit is moving them
  elsewhere (a split's other half) bounced the switch back. Resting on a pencil or icon shows `NoteBubbleView` after the link preview's wait. A note icon's press is
  handled by `ReaderView.mouseDown`/`Dragged`/`Up` without PDFKit: a drag moves it (marks updated live, saved on
  release; only the icon's old and new spots are redrawn while dragging, every view of the PDF on release), a click
  opens it. A highlight's pencil drags the same way (`NoteDrag.target`), anywhere on its page, saved as
  `Highlight.pencil` (nil: just after the last line; joining highlights resets it); the whole click stays away from
  PDFKit and marker mode.
- **Marker mode** is per window (`ReaderWindowController.marker`): `ReaderView.mouseUp` → `markerMouseUp` highlights
  the selection (note mode: with its box open; a plain click → free note, after `NSEvent.doubleClickInterval`
  unless another press comes: a double-click selects a word; `placePendingFreeNote` for checks). `MarkerPaletteView` is
  `ReaderContentView.markerPalette`, placed like the find bar against the right edge, centred on the page (always its full
  height, kept inside the window); keys 1–8 and
  Esc (note mode, then marker mode) in `highlightKeyDown`.
- **Panel / ⌘; / copy:** the Highlights side (`HighlightListView`, `Preferences.contentsShowsHighlights`, which wins over
  `contentsShowsBookmarks`; the switch shows symbols below 236pt). Both it and the Bookmarks list allow several rows
  (⌘ / ⇧ / ⌘A; such a click only selects, and while several are selected the reading position leaves the selection
  alone); ⌫ deletes them as one undo step ("Delete Highlights and Notes" / "Delete Bookmarks", `BookmarkClearUndo`).
  **Clear All…** under each list and Go ▸ Clear All Bookmarks… / Edit ▸ Clear All Highlights and Notes… (commands
  `clearBookmarks`, `clearHighlights`) ask first (`confirmClearing`) and are one undo step; `clearBookmarks(of:)` /
  `clearHighlights(of:)` skip the question for checks. ⌘; lists `.highlight` / `.note` between bookmarks and
  chapters. Edit ▸ Copy Highlights and Notes (`HighlightExport.text`, by contents entry, printed pages).
- **Palette colours:** right-clicking a swatch (`SwatchButton.menuProvider`) gives Change Colour… (the colour panel,
  `ColorMenuActions`, saved 0.15 s after each change), Name…, Add a Colour (then the panel on it) and Remove Colour…;
  `HighlightColorEditing` does the work for the palette and Settings alike. A colour changes in place (same id), so its
  highlights follow.
- **Settings ▸ Highlights:** `HighlightColorsView` (1–8 colours, names optional, − asks when used and moves them to the
  first colour: `replaceColor`) and "take on the page colours". A name being typed is saved before + / − and rebuilds
  (a button click doesn't end typing; a field ending as its row goes would save to a stale place); each colour is a
  `SwatchButton` that opens the colour panel (`ColorMenuActions`, as the palette does: colour wells cost ~4 MB more
  while Settings was open; Settings adds ~32 MB; the help check measures totals, not what each adds: Help and Settings open under 190 MB
  in all, ~159, and both closed again under 150, ~121); Settings and quitting end typing in every window. Restore Defaults keeps the colours. Help and Settings
  wording are placeholders until the owner gives theirs.
- **Checks:** highlights-store (window-free) and the highlights test app (quiet; a real drag selection in marker mode in
  focus runs only). A quiet test app handles no events, so the undo manager never closes its automatic group: the
  check turns `groupsByEvent` off and groups each action (`step`). Never `endUndoGrouping` the automatic group: that
  unbalanced it and corrupted memory (crashes later, anywhere).

**LaTeX math** (MathText.swift, TeXFallback.swift, MathSettings.swift; Sources/SwiftMath; the plan in
Plans/latex-math.md). Notes and bookmark names may hold `$…$` (inline) and `$$…$$` (display) math, also `\(…\)` /
`\[…\]`; `\$` is a dollar sign, and `$` counts only by pandoc's rule (no space inside the delimiters, no digit after
the closing one, no blank line), so "costs $5 and $10" stays text (`MathText.segments`, pure).
- **SwiftMath** (MIT) is copied into `Sources/SwiftMath/` as its own SwiftPM target in Swift 5 mode, pinned to a commit,
  with only the Latin Modern Math font (`Resources/MathFonts/`, 0.8 MB; build.sh copies it into the app, checks.sh into
  test apps). Lookup's few changes are marked `LOOKUP:` and listed in `Sources/SwiftMath/LOOKUP.md` (fonts from
  Lookup's Resources, not `Bundle.module`, which would break signing; operators keep their text-size glyph inline).
  `LookupMath.render` (in that module, so it can use the internal typesetter) gives a `CGImage` + width / ascent /
  descent; it sets SwiftMath's `.tex` layout conventions, so inline math stays near the text's height. App: 2.7 → 4.4 MB.
- **`MathText.attributed`** turns a string into an `NSAttributedString` with each formula an `NSTextAttachment` on the
  baseline (`bounds.y = -descent`), at 1.12 × the text size, display math on its own line; `oneLine` sets display math
  inline (rows, menus), `maxHeight` shrinks a formula to fit a fixed row. A formula that fails shows as typed in
  `failedColor`. `MathRenderer` caches pictures (NSCache, by formula, size, colour, style, scale). Shortcuts
  (`MathShortcuts`, pure: `\name{#1}{#2} = …`, at most 10 rounds) expand first. Nothing is loaded until a formula is
  first shown (`MathRenderer.typesetCount`: 0 at launch); off (`Preferences.typesetsMath`), nothing is. Measured
  (2026-11-29, notes with one physics formula each, 2× screen): ~0.4 ms per formula; the cache holds 500 ≈ 25 MB and
  stays there (5,000 drawn: +37 MB in all, ~16 MB of it kept by malloc after the cache empties, not growing further);
  strings kept alive keep their pictures (~50 KB each), but rows are reused, so only what's on screen holds any.
- **Where it shows typeset:** the note shown on hover (`NoteBubbleView.shown`), the note box's preview strip
  (`NoteEditorView.preview`, only while the text has math; the box grows by it), the Highlights rows (notes only:
  highlighted text is the PDF's own; heights from `MathText.labelHeight`, TextKit, since a label's `cellSize` ignores
  its line limit once pictures are in), the Bookmarks rows (`ContentsCellView.configure(typesetsMath:)`; renaming shows
  the source, and `endEditing` aborts the field editor so its plain text doesn't replace the typeset name) and Go ▸
  Bookmarks (`attributedTitle`, the source as tooltip). As typed: ⌘;, the title banner, Copy Highlights and Notes, the
  saved files.
- **TeX fallback** (`TeXFallback`, `Preferences.mathUsesTeX`, default on): a formula SwiftMath refuses goes to pdflatex
  (found in /Library/TeX/texbin, ~/Library/TinyTeX, Homebrew, or `Preferences.texPath`; apps don't see the shell's
  PATH) on a background queue: `-no-shell-escape -interaction=nonstopmode -halt-on-error`, 10 s limit (its output goes to a
  file, read once it's done: reading a pipe to its end waited for pdflatex however long it ran), a one-formula
  `article` page measured with `\setbox0` (`LOOKUPBOX:` in the log), plus `Preferences.texPackages`. The PDF and its
  measurements are cached in Caches/<bundle id>/latex/<sha256>.pdf/.json (a formula TeX couldn't do is remembered only until
  Lookup quits or the TeX settings change, `TeXFallback.failed`, so installing a missing package lets it through);
  it's drawn in the text colour (sourceIn fill). When one arrives, `MathText.didChange` is posted and the rows, the
  note box and the panel redraw. The owner's TinyTeX lacks some packages (cancel.sty).
- **Settings ▸ Math** (`SettingsPage.math`, Help topic `math`): the switch, `MathShortcutsView` (a text view, lines it
  can't read pointed out in red, saved 0.6 s after typing and when typing ends), the TeX checkbox, `TeXChoiceView`
  (what was found, Choose…, Use the Usual Places) and `TeXPackagesField`. `Preferences.changed()` calls
  `MathText.settingsChanged()`, which posts `MathText.didChange` only if a math setting changed since math was drawn
  (another TeX: looked for again, its cache dropped). Help.md's LaTeX examples sit inside `` `…` `` (help-content
  allows braces only there). Wording is a placeholder until the owner gives theirs.
- Checks: math-text (window-free: `$` rules, shortcuts, SwiftMath sizes and refusals, the fallback's pieces and, with a
  TeX installed, a real pdflatex run) and the math test app (quiet).

**Split view** (Split.swift, ReaderWindowController "Split view"). Two tabs of one window at once, side by side or
stacked (`Preferences.splitStacked`, ⌃⌘\; divider ratio `Preferences.splitRatio`). The half the reader is in shows
`selectedTab`; `splitPartner` is the other half's tab and `focusedFirst` says whether the current half is left/top.
Because the current half is just `selectedTab`, everything per tab (find, ⌘[ ⌘], ⌘E, the contents panel, ⌘W, the
window title) follows the current half with no extra code.
- **Starting / ending:** ⌘\ splits with the most recent other tab (a lone tab is duplicated) or un-splits (both tabs
  stay open). ⇧⌘\ (stored as `"|"`+⇧⌘) opens the ⌘K list in "split" mode (`openSearch(forSplit:)`): a tab of this
  window goes in the other half; the current tab, or a tab of another window, is duplicated; a recent PDF is opened.
  **Open in Split View** (View menu, no default shortcut; also first in the page's right-click menu and in a tab's,
  `openInSplit(_:)`): the current tab is duplicated into the other half; a tab's menu puts that tab there. Disabled
  (`canOpenInSplit`) for the other half's own tab, and for the current one when the other half already shows its PDF.
- **Same PDF twice = two tabs** (`duplicate(_:)`, inserted right after, sharing the `PDFDocument`), so each half keeps
  its own view, position, history and find query. `indexOfTab(for:)` returns the first copy.
- **Focus:** `show(_:)` choosing the partner's tab flips halves instead of replacing (the halves never swap places). A
  click into the other half: `ReaderView.becomeFirstResponder` → `onFocus` → `selectTab` on the next turn (doing it
  inside the focus change re-enters AppKit). Starting to scroll or pinch-zoom the other half does the same, through a
  local `.scrollWheel`/`.magnify` event monitor installed only while split (`gestureStarted`): a PDFView never gets
  `scrollWheel:` itself, its inner `PDFScrollView` takes it, so overriding it there does nothing. Only a wheel step or
  a gesture's `.began` event counts (`SplitLayout.startsGesture`), never momentum, and the hit-tested view under the
  pointer must be inside the other half. `onFocus` is set only on the other half's view. The split check sends
  scroll events through `NSApp.sendEvent`; made-up events carry no window, so `gestureStarted` also accepts a
  windowless event whose screen location is inside the window. A real trackpad scroll's first event doesn't always
  reach the monitor: one started soon after another can arrive there only as "changed" events (the owner's log,
  2026-11-30: the other half scrolled, the blue line stayed). So the other half's own scroll view saying
  `willStartLiveScroll` / `willStartLiveMagnify` (posted only for the reader's gestures and scroll-bar drags, never for
  jumps) also moves there (`otherHalfStartedMoving`, observed while split; the split check posts it). ⌥⌘\ switches. The current half gets a 4pt blue line on top
  (`Theme.splitFocusLine`); the partner's row in the tab list is outlined (`TabItemView.isPartner`).
- **Swapping:** `swapHalves()` flips `focusedFirst` and re-shows: the PDFs change places, the divider stays, the reader
  stays in the same PDF (View ▸ Swap Halves, no default shortcut). A round `SwapButton` (⇄, ⇅ when stacked) shows on
  the middle of the divider while the pointer is over the divider's strip or the button (enter/exit from both, with a
  0.25 s re-check of the real pointer on exit so crossing between them doesn't flicker; hidden while dragging the
  divider, when not split, or under the ⌘K bar). `updateSwapButton(pointer:)` takes an explicit point for checks.
- **Closing:** closing either half's tab ends the split and the other fills the window; Close Other Tabs un-splits.
- **Layout:** `SplitLayout` (pure) divides `currentPageFrame()`, so during bar slides both halves keep their final size
  and only move. Divider and focus line sit just above the pages and under the panels (a peeking sidebar covers
  them). `minPageAreaWidth` makes the bar clamps leave room for two 200pt halves. The find bar goes in the current
  half's corner. `markRecent` never unloads the partner. `ReaderContentView.setPages` moves views between halves
  without removing them.
- **Saved:** `SavedWindow.splitPartner` / `focusedFirst` (optional, so older sessions still load); reopening restores
  duplicates as duplicates and calls `restoreSplit`.

**Settings** (SettingsList.swift, SettingsWindowController.swift). One list, `SettingsList.all`, holds every setting:
its `SettingsPage`, label, control (checkbox, choice, slider, number, or a custom view such as the folder list and the
shortcut list), the UserDefaults keys Restore Defaults removes, and whether it's also shown in Help (`inHelp`).
`SettingsForm` turns a list of them into labelled rows and keeps every control in step with the stored value
(`Preferences.didChange`, `ShortcutStore.didChange`, `SettingsForm.didChange`), so the same setting can sit in Settings
and in Help at once. A setting with an empty label goes under the one above, in the same row. A number field stores
what's typed however typing ends (`sendsActionOnEndEditing`: a field made in code sends its action only on Return
otherwise), brought into range; its formatter has no limits, which would keep the cursor in the field. Help ends typing
when it closes, as Settings does.
- **The window:** a sidebar of pages (General, Tabs, Search, Split View, Highlights, Math, Shortcuts) and the chosen page. All pages are
  built with the window (checks find controls on hidden pages) and only the chosen one is visible; the window is
  sized once to the largest page, so switching never resizes it. Its title is the page's name. Each page ends with
  Restore Defaults (it ends typing first, or a field still being typed in stores what it shows over the default; a
  message says what was reset until something changes) and a ? button that opens the page's
  Help topic. `SettingsWindowController.shared.show(.tabs)` opens a page; ⌘, opens it at the last page.
- **Made on demand, let go on close** (Settings and Help alike): `shared` makes the window when it's needed and
  `windowWillClose` drops it a turn later (unless reopened), remembering the page / topic. Kept open-or-not they
  held ~15–20 MB each until quit. `exists` tells checks whether one is around; a reference kept across a close is
  stale.
- **To add a setting:** a `Preferences` property, a `Setting` on the right page (a page whose settings aren't all
  `inHelp` gets "More in Settings ▸ …" in Help), and a sentence in Help.md. A new page also needs a Help topic with
  `settings=page` (help-content checks both).
- Wrapping labels on a page get a fixed `preferredMaxLayoutWidth`, so the page's height is known before it's shown.

**Help** (Help.swift, Resources/Help.md; Help ▸ Lookup Help ⌘?, Help ▸ Keyboard Shortcuts). The text is Markdown-ish
Help.md, described in its header comment: `# Title {#id settings=page}` per topic, `{commandId}` for a command's
current shortcut (or its menu path when it has none, `ShortcutStore.menuPath`), `` `Esc` `` for keys,
`[text](help:topic)` / `[text](settings:page)` links, `{{shortcuts}}` for the generated list of every command.
`build.sh` copies it into the bundle and `checks.sh` into each test app; window-free checks read Resources/ through
`#filePath`. It's read on first use (`HelpDocument.bundled`), never at launch.
- **The window** (`HelpWindowController.shared`, made on demand, let go on close like Settings): a search field and topic
  list on the left, the topic on the right: `HelpTextView` (TextKit 1), the scroll view's document. Its
  `prepareContent(in:)` limits AppKit's drawing ahead of scrolling to a quarter of a screen above and below: by default it
  draws up to the whole topic while idle (+50 MB on the shortcut list). The `CustomizeBox` is its subview, placed in
  an empty last paragraph as tall as the box (re-placed when the text reflows). The text view is always exactly as
  wide as the visible area (`HelpScrollView.tile` and `HelpTextView.setFrameSize` both hold it): in the owner's
  window the lines once ran ~400pt past the right edge, which the checks never reproduced. The window's minimum
  width comes from the widest Customize box (~927pt with the quick-tap checkbox), so no box is ever cut off. A topic with `settings=` ends with that page's `inHelp` settings and a link to the page.
  Shortcuts are redrawn when they change. The search field ignores case and accents, needs every word, puts title
  matches first, highlights the words and searches the text as shown (so "⌘K" works); ↑↓ change topic; ⌘F (the
  Find menu item, `findInPDF:`) focuses it.
- **Help ▸ Search:** being `NSApp.helpMenu` gives the menu macOS's search field; `HelpMenuSearch`
  (`NSUserInterfaceItemSearching`, registered at launch) adds the topics to its results. macOS may call it off the
  main thread, so it uses only `HelpDocument` / `HelpSearch` and hops to the main thread to open Help.
- **Keeping it current:** a new feature, command or setting gets a sentence in Help.md. help-content fails if a
  command isn't mentioned anywhere (Go to Tab 2–8 excepted), a `{…}` or link is unknown, or a Settings page has no
  topic.

**Reading scanned books' text (OCR)** (OCRLayout/OCRWriter/OCREngine/OCRStore/OCRDocument/OCRInterface.swift; the plan
and step-0 measurements in Plans/ocr.md). Edit ▸ Find ▸ Read Text (also a plain twin item in the File menu: ShortcutStore keeps
one item per command, so a shortcut shows only on the Edit one; validation goes by the action, so both read "Stop Reading
Text" while reading), offered only for a mostly scanned PDF (`ScannedPDF.isMostlyScanned`: ≥60% of ~12 sampled pages under
20 letters; `ReaderTab.isMostlyScanned`, lazy), and by the find bar ("No text ·" + Read Text) when nothing is found there.
Forget Text… asks, then deletes the copy. Only on request; nothing reads at launch or when a book opens.
- **The copy:** a PDF holding only invisible text, page for page with the original (same media/crop boxes; rotation set on
  open), ~13.5 KB per page. Each word is one run whose font size makes it exactly as wide as its box, stretched only
  vertically to the line (a horizontal stretch made PDFKit split words after wide letters); an explicit space run fills each
  gap. Lines are drawn in reading order (`OCRLayout.readingOrder`: cuts at the widest empty band, columns ≥ a line height
  wide), since PDFKit's page text follows drawing order. Turned pages are laid out as shown and drawn through the inverse of
  `pageToShown`. Pages that already have text keep their own words, boxes from **selection bounds**:
  `characterBounds(at:)` disagreed for ~97% of words (even typeset) and is never used here.
- **The helper process:** Vision adds ~80–90 MB while reading and keeps ~20–30 MB afterwards, so `OCRReader` starts
  Lookup's own executable with `--ocr-helper <job JSON>` (`OCRHelper.runIfRequested()` is the first line of main.swift, and
  of any test app that reads). It renders each page (CGPDFPage, grey, 2.5×, ≤10 MP), runs `VNRecognizeTextRequest` (accurate,
  rev 3, language correction, contents titles as custom words), appends each page to `<id>.journal` (stopping loses nothing;
  a half-written line is ignored), prints `progress n total`, writes `<id>.pdf` + compressed `<id>.words` at the end, exits.
  Stop = terminate; closing a book's last tab stops (next turn, after moves land); quitting stops all. One book at a time.
  The exit is handled only after the output's end (the termination handler waits for the pipe's EOF), so `finished` is
  never lost. A stopped reading carries on only if the file still has the same size and pages
  (`OCRStaleness.sameFileForReading`); otherwise it's forgotten and read afresh.
- **Store:** Application Support/<bundle id>/ocr.noindex/ (`OCRStore(folder:)`: checks pass their own folder; the shared one
  is read only once some book's text exists, i.e. `index.json` is there). Entries found like bookmarks (`BookmarkMatching`).
  While an unreadable index is kept aside (`index-unreadable-*.json`), `removeUnusedFiles` removes nothing.
  Still current? size+date, else SHA-256 (same → use) or the pages' fingerprint (same pages → use, `fileChanged`), else not.
- **Showing it (one rule):** the file is the original, the displayed document is the copy, structure comes from the original.
  `ReaderTab.source` (original) / `document` (displayed; `useDocument` unloads the view, the window re-shows it at the same
  spot: `switchDocument(of:to:)`), `PDFDocument.structure`, `pageLabel(at:)` (labels from the original at every place that
  shows them), contents and bookmark/highlight keys from `source`. `ReaderView.go(to:)` moves another document's destination
  to the same page here (contents entries and ⌘; point at the original's pages; PDFKit goes nowhere otherwise).
  `OCRCopy.open` sets the copy's delegate (ThemedPage), its structure, rotations, and copies the original's annotations
  (links remapped; Ink and the like kept: Rana–Joag has pen marks) on the pages CoreGraphics says have /Annots.
  `ThemedPage.drawContent` draws the original's CGPDFPage under a copy page (found thread-safely through `ScanSources`, keyed
  by the copy's CGPDFDocument; PDFKit's page drawing paints no background) — pixel-identical to the original (checked).
- Checks: ocr-layout, ocr-writer, ocr-store, ocr-engine (real Vision, in-process and as the helper), ocr-display (window-free,
  using `Checks/out/pdfs/scanned.pdf` from `tools/make_scanned_pdf.swift`: pictures of known text, two columns, a turned page,
  a crop box, a mixed page, contents, labels, a link, an Ink annotation) and the `ocr` test app (quiet). Never use the
  shared store in a window-free check (no bundle id: it would be the owner's).

**Save a Copy** (SaveCopy.swift; File ▸ Save a Copy…, ⇧⌘S, command `saveCopy`; the first piece of
Plans/save-a-copy.md). Copies the file as it is (`SaveCopy.copy`: a hidden partial file next to the destination, `.lookup-partial-<UUID>.pdf` whatever the
name's length, then
moved into place, mode 0644 since browsers hand over read-only files; a file there is replaced, the sheet having
asked) into the folder chosen in an `NSSavePanel` sheet, named without WebKit's "Ab12Cd-" prefix (`suggestedName`).
The sheet (`SaveCopySheetDelegate`) and the copy refuse the PDF itself and any PDF open in Lookup (`problem`, by
`isSameFile`: path with links followed and /private dropped, else the file's resource identifier).
- **A PDF in a temporary folder** (`isTemporary`: the Mac's temporary folder, /var/folders, /tmp; a browser's "open
  in" puts PDFs in /var/folders/…/T/WebKitPDFs-…, which macOS empties) is then read from the kept copy
  (`AppDelegate.keepCopy`): typing ends first (`makeFirstResponder(nil)`, so a note or rename saves under the old
  key), the bookmarks, highlights and read text entries move to the new path (`BookmarkStore` / `HighlightStore` /
  `OCRStore.move`, all through `BookmarkMatching.moving`: an entry already there for the same PDF takes in the moved
  one's items (`join`), one for another PDF gives way), a reading in progress carries on and reports for the new path
  (`OCRReader.fileMoved`; `markComplete` takes the entry as saved now), the new document is loaded
  (`loadDocument`: its text copy, its highlights), and every window's tabs of the old file move with
  `moveTabs(from:to:document:)` → `ReaderTab.moveFile` (url and source change; position, history, find query, split
  stay; contents state is remade). The window's undo list is cleared (its steps name the old file). Recent PDFs get
  the kept copy; the session saves it.
- Checks: save-copy (window-free) and the savecopy test app (quiet).

**Renaming** (FileRename.swift, FileWatcher.swift, Rename.swift; File ▸ Rename… and a tab's Rename…, command
`renameFile`, no default shortcut; the plan, measurements and 24 risks in Plans/rename.md).
- **The sheet** (`beginRenaming`, an `NSAlert` with `RenameSheetChecker`): the name without its extension, Rename greyed
  out with the reason under the field while `FileRename.problem` has one (empty, "/" or ":", a leading ".", over 255
  bytes counted decomposed, another file's name; a change of case only is fine). A PDF in a temporary folder gets Save a
  Copy's sheet instead (the owner's choice). `rename(_:to:)` (checks call it) checks again, renames with `renamex_np`
  `RENAME_EXCL` (never over another file, even one made a moment ago; a case change works), then `fileMoved`.
- **`AppDelegate.fileMoved(from:to:)`** is the one "this file is now there" step, for Lookup's rename, a rename or move
  elsewhere, and Save a Copy's kept copy (`keepCopy` calls it): typing ends first, the stores' entries move, a reading
  follows (`OCRReader.fileMoved`), ⇧⌘T's items are rewritten (`RecentlyClosed.fileMoved`), the PDF is **opened again**
  from the new path (a `PDFDocument` keeps the path it came from: highlights are saved under it, and the Highlights
  list keeps its key) and every window's tabs move (`moveTabs`, matched with `FileRename.samePlace`), then Open Recent
  and the file's watch (`FileWatcher.moved`, at once: a second rename right after must still find it). Nothing if the
  tabs are there already.
- **`FileWatcher`** (Foundation only, for the Linux app's sake): one kqueue watch (`O_EVTONLY`, `.rename/.delete/.revoke`)
  per open file, made to match the open tabs' paths after any change (`tabs` didSet, window close: a zero-delay timer,
  `update`; `updateNow` for checks), never counted up and down. An event asks the file where it is (`F_GETPATH`) and
  `onMove`s the tabs there, except into a Trash (`.Trash`, `.Trashes`: the tabs stay, so Put Back changes nothing).
  A renamed folder sends nothing: `applicationDidBecomeActive` → `recheck`. A "deleted" event drops the watch only if
  the file is really gone (`fstat` links 0: replaced on save, deleted; a case change also says "deleted"), then the
  file now at that path is watched. Paths are compared with `samePlace` (folders with links followed and "/private"
  dropped, the name exactly: `/var/folders` and `/private/var/folders` are one place, a case change isn't).
- **Renamed while unwatched** (Lookup closed, the tab closed): each `SavedTab` keeps a file bookmark (`bookmarkData`,
  ~1.1 KB, ~1.4 ms to make) and its page count; reopening (session, ⇧⌘T) calls `located()`, which only when the path
  is gone resolves it (`.withoutUI`, `.withoutMounting`), not into a Trash, and only if the page count matches.
- **The stores' guard:** `SavedEntries.index(for:)` moves an entry only to a path that exists, so a stale key (an Undo
  step, a timer) never moves a renamed PDF's entry back.
- Checks: file-rename (window-free) and the rename test app (quiet).

**Links to a page** (LookupLink.swift, `AppDelegate.open(_ link:)`; Help ▸ Opening PDFs). `lookup:///abs/path.pdf#page=54`
opens a PDF at a page (the file's own page from 1, as `#page=` means elsewhere; printed labels aren't used), for notes
kept in other apps. Lookup has its own link type (`CFBundleURLTypes`) because macOS hands a *file* link to an app
without its `#page=` (measured with a probe app: NSWorkspace and `open -a` both drop it). The link arrives in
`application(_:open:)` like a file, at launch before `applicationDidFinishLaunching` (measured), so the "no file came:
Open panel" check sees its tab. `LookupLink` (pure, Foundation only) refuses `lookup://Users/…` (the host would be
lost from the path), takes `page=` from the fragment or the query, and counts page < 1 as none.
- **The path as the disk spells it** (`FileRename.realPath`, `F_GETPATH`, then `shownPath`): a link written with other
  capitals or through a folder link would otherwise open a second tab, miss the PDF's saved bookmarks, highlights and
  read text (matched by exact path, and the file exists, so no fallback), and look renamed to `FileWatcher`.
- `open(url, in: nil)` puts the tab on screen synchronously (an unloaded tab is restored first), so `go(to: page)`
  right after it sticks; past the end goes to the last page. Only a PDF that was open already records a jump (⌘[).
- Test apps must not claim the scheme: `checks.sh` removes `CFBundleURLTypes` from their Info.plist with
  `plutil -remove` (a `sed` range would stop at the inner `</array>`). Launch Services won't bind a scheme for an app
  in a temporary folder ("launch-disabled in-temp-dir"), so link probes go in `Checks/out/*.noindex`.
- Checks: lookup-link (window-free) and the lookuplink test app (quiet).

**Lookup's own links** (ReferenceFinder/ReferenceReading/ReferenceLinks.swift; View ▸ Contents and Links ▸ Make Links /
Remove Links, commands `makeLinks`, `removeLinks`, no default shortcuts; stage 3 of Plans/contents-and-equation-links.md,
which also has how Sioyek does it and the measurements). Only on request: a book's references to its equations,
figures/tables/theorems, sections and bracketed citations become links, kept per book, never in the PDF.
- **Rules** (`ReferenceFinder`, pure, Foundation only; every pattern and number in `ReferenceRules`): an equation's own
  number is "(2.3)" more than 5 "(" widths right of the character before it (Sioyek's rule) or alone on its line right of
  60% of the page; a plain "(12)" links only after "Eq."/"equation" and resolves inside its run of numbers (1, 2, 3…
  until they start again; numbered once through the book, strays out of sequence are dropped first); a dotted one
  found twice: the one in the longest rising sequence, then the nearest at or before. In a two-column book (a fifth of
  its numbers end in the page's left half) the left column is read first. A PDF whose text lost the numbers'
  parentheses (under 10 "(n)" found; Cooper–Halperin–Ruzin 1997) takes bare numbers ending a line right after the
  equation's end (", 5"; not after a word or "Eqs.") whose right edges line up with 3+ others (a column's flush-right
  numbers), outside the top 5% (the running head). "Eqs. 5 and 6", "Eqs. 3, 4, and 7" link each number. A caption is a line starting with its word and number followed by ":", ".", a dash, "(", a capital or
  nothing, not under a line running on ("…shown in"), not on a Contents/List page (half its lines end in page
  numbers); a figure's with a picture ("\u{FFFC}" in `page.string`) or a gap above wins. Sections go to the PDF's own
  table of contents entry whose title starts with the number ("Section 20.A" isn't 20). A bibliography entry starts its
  line with "[key]" followed by a letter, on a page with 3+ entries (or next to one); a bracket links only if every key
  is an entry and nothing mathematical touches it ("x ∈ [1, 2]", "f[1]"). None where the PDF has its own link.
- **The PDF's own links are checked** (2026-12-10; the plan's "second step"). One over a reference to an equation, or
  to a figure, table or plate, is right if its place is on the page of *any* equation / caption with that number, or
  at most `ownLinkReach` (200pt) above it counted down through the pages (figures: the caption's page or the one
  before). Not judged, so always kept: sections, citations (a thesis' list of its papers links to chapters), exercises,
  problems and theorems (also in solutions sections), and a link going back while Lookup's number is over a page ahead
  (the PDF's number may not be in the text and Lookup's be a supplement's: PhysRevLett 131, 220403). The own link's
  page comes from PDFKit, its height from the file (`ReferenceReading.ownLinks`, LinkSpots' reader: PDFKit loses FitH
  heights). A wrong one gets a `ReferenceLink` with `replaces` = its rect; on screen (`refresh`) the PDF's annotation is
  sent there (`redirect`: its destination or GoTo action, in memory; the old one kept in `redirected`, put back by
  `takeOff`), never a second annotation over it. Contents rows' own links aren't judged (tried: Lookup's placing of a
  heading was the likelier error in well-made books, Schwartz, Polchinski, Srednicki). Settings ▸ General ▸ Links, `Preferences.fixesWrongPDFLinks` (default on);
  turning it off puts every book's links on again with the PDF's own. `LinksStore.format` 3: books with links are read
  again on opening. Rules found while measuring, which also mend Lookup's own links: a number right after "Eq." is never
  an equation's own (Morin: "From Eq. (3.12)" ending a line), and "figure (9.4)" / "figures (2.9) and (2.10)" (any case)
  aren't equation references. Measured over the owner's 112 PDFs (2026-12-10): 756 of ~26,450 own links replaced, in 18
  PDFs; Tong's Fluid Mechanics 208 (his other notes 0–1), the CFT notes 169, Coleman 233 (figure links all to page 1),
  Kleppner's solutions 68 (another problem's equation), Sakurai 21, Peskin 13; samples checked against the text.
- **Reading** (`ReferenceReading`): a background pass from a throwaway `PDFDocument` reopened every 20 pages, text from
  `page.string`, places from selection bounds; 1–6 s for the owner's 300–860-page books.
- **Store** (`LinksStore`): Application Support/<bundle id>/links.noindex/index.json + `<id>.json` per book (100–300 KB
  for 1,800–2,900 links), entries found like bookmarks, moved by `fileMoved`; nothing read until the index exists.
  `ReferenceLinks.attach` (from `AppDelegate.attachHighlights`, after the first draw) puts a book's links back, or
  makes them again in the background when the file's size or date changed.
- **On screen: real link annotations** (no border; their destination's x is "unspecified", so following one scrolls up
  or down only, never sideways), so PDFKit's own link handling and Lookup's (preview, ⌘[ back,
  drag-to-select, split focus) apply unchanged. An annotation on a page costs ~12 KB (2,500: +30 MB), so only the pages
  in view in any view of the document, ±1 (`pagesAround`), carry them: `ReaderView` calls `viewMoved` on every clip
  move, page change, document change and window move, and `refresh` puts them on / takes them off (a page's few links:
  well under a ms).
- Checks: reference-links (window-free) and the links test app (quiet, `Checks/out/pdfs/links.pdf` from
  `tools/make_links_pdf.py`). `Checks/tools/links-report/main.swift` (built by hand, see its header) runs the rules over
  any PDFs and compares them with each PDF's own links (2026-12-09: 96–100% same page where they exist).

**Tables of contents from the printed Contents** (ContentsBuilder/ContentsReading/ContentsHelper/MadeContents.swift, HeadingFinder.swift; View ▸ Contents and
Links ▸ Make Table of Contents, Use the PDF's Own Table of Contents (toggle), Remove Table of Contents; Make Links and
Contents… is a sheet with two checkboxes; the contents panel's "Make Table of Contents" button; stage 1 of
Plans/contents-and-equation-links.md). Only on request.
- **Reading** (`ContentsReading`, background, throwaway document reopened every 20 pages looked at): the first 45 pages'
  rows (`selectionsByLine` pieces joined per baseline: PDFKit often gives a title and its page number as two pieces;
  text through the lines' ranges, a negative-length range skipped); the Contents run (a heading, then while a running
  head or a fifth of rows are entry-like; not past "List of Figures"/"Preface"…; the longer of brief/detailed); rows
  parsed (dot leaders, roman pages, OCR "L.2", "1 .3", split "5 0", wrapped titles, summary lines dropped, a bare
  number isn't a row); pages only rising (longest rising sequence); levels from numbers, unnumbered rows by indent.
  Printed → file page: labels or the offset that finds most titles in the pages' folded text. Each heading: on the
  mapped page ±3 (then ±20 by its title in the text, after the Contents), a row matching the title (folded: NFKC,
  letters and digits only — a vector's arrow, subscripts, ligatures) that starts with its number, or is in taller type,
  or is short; never one wholly in the top 6% (running heads); never on a Contents page. Since 2026-12-10 (Arfken):
  - pages left out of a PDF make the offset drift (Arfken: printed + 13 at the start, + 2 at the end), so the pages
    around where the last heading found puts the next are tried first, then around the mapping;
  - a page's own heading with its page number ("1130 Chapter 23 Probability and Statistics", "23.1 … 1129") — a row in
    the top 15% starting or ending with a number within 40 of the entry's printed page, not its own number — is never
    a heading (`isPageHead`; Arfken's reach 6.7% down the page);
  - a big heading on two lines ("TENSORS AND" / "DIFFERENTIAL FORMS") is tried as one row; a title may be a letter off
    the Contents' (typos there: "TENSOR AND", "GREEN’ FUNCTIONS"), but a row whose number goes on past the entry's
    ("14.1 Bessel…" for 14) only matches exactly;
  - near its page a numbered entry's strong heading (`isStrong`: short, starting with its number, below the page's top
    15%) wins over a weaker match on another page ("4.6 The Parafermions" over "• The parafermions feature…", tall
    from formulas); farther, and for unnumbered entries ("References", "Problems"), the first match;
  - the search by title in the text never goes before the last heading found nor far past the next entry's page
    ("Problems" found the next chapter's).
  A Contents without page numbers
  (e-books: Griffiths QM, Morin) is searched in order through the book. A Part row goes where its first chapter goes.
  Roman pages the PDF's labels don't know (Preface xv) are looked for between the Contents and chapter 1; an entry
  with a printed page that can't be placed, or with nothing after it (Weinberg's Volume II chapters), is left out.
  "Preface page xv" loses the "page".
- **Words run together:** a PDF holds no spaces, only gaps, and PDFKit misses a condensed font's narrow ones
  (Freedman–Van Proeyen's chapter and part titles, Myriad Pro Bold Condensed, 1.7pt gaps; Times gets 2.5pt; Poppler
  finds them; PDFKit's per-letter selection bounds run up to the next letter, so the gap can't be measured). A row with
  a 15+-letter run or a capital after two small letters ("TheDiracfield", "PartI"; not "AdS", "McDonald") is split by
  the book's own words (`BookWords`: up to 300 pages' text; lines that ran together and short lines with a 14+-letter
  run — running heads — left out; a word broken at a line's end counted whole, never "tion"; words that are two at
  least as common ones ran together dropped; a word counts when seen twice): a run that is a word, or a word with an
  ending or beginning ("transformations", "orthogonalization", "antiferromagnet"), stays; else it's cut before such
  capitals and each 7+-letter piece takes its likeliest split into words of 3+ letters or short common ones ("of",
  "a"). In such rows a space also goes after ":" and ")" before a letter, before "(" after a 5+-letter or common word
  (not "so(N)"), and between a number and a word ("2Lorentz", "8O(N)"). Ligatures become plain letters. Measured over
  the 61 books (2026-12-10): 31 changed, none for the worse (Freedman 385/385 found, Schutz's and the CFT notes'
  titles spaced, front matter on its pages in 9 books). The heading rules above, the same day: Arfken 192 → 198 of
  200 found (chapter 23 p1127, chapter 4 p216, 88 sections moved onto their real headings from the page heads after
  them), the CFT notes', Peskin's and Shankar QFT's sections likewise; Kleppner's solutions book, whose chapters have
  only page heads, now has none found (pages about where they were).
- **Memory:** page text read for the mapping and the words counts toward reopening the throwaway document every 20
  pages: without it a book's reading peaked at 270–480 MB (Freedman, Girvin–Yang, Arfken; PDFKit keeps each page's
  text layout), with it ~60 MB, for ~1 s more per book.
- **In a helper process** (ContentsHelper.swift): PDFKit stops the program that asks where text sits on some pages
  (Shankar's QFT and Condensed Matter p310: CoreGraphics traps in `Selection::cacheRectsAndTransforms` for any selection
  there, after ".notdef: no mapping"; its text alone is fine; 428 of its pages carry the same odd NotoSans font, so no
  page tells beforehand). So `MadeContents.make` runs `ContentsHelper.read`: Lookup's own executable with
  `--contents-helper <job JSON>` (`ContentsHelper.runIfRequested()` right after OCR's in main.swift, and in the
  madecontents test app) prints `page <n>` before asking PDFKit about each page and `result <JSON>` (or `none`) at the
  end; if it dies, it's started again with that page skipped (`ContentsReading.read(skipping:looking:)`), up to 5
  times, 180 s each; a helper that can't start or keeps stopping → "Couldn't read". ~0.5 s more per book; the reading's
  memory stays out of Lookup. Over the 61 books it gives exactly what reading in-process did, and Shankar's book
  (which stopped the in-process reading) gets its 166 entries with p310 left out. Selecting text on such a page by
  hand is PDFKit's own problem and isn't covered. Make Links reads in-process still (it read Shankar's book fine).
- **The printed Contents' rows become links** (the owner's request, 2026-12-10) to their entries' places: each entry
  keeps its row's rect (`PrintedEntry.rect`, both lines of a wrapped title), `ContentsReading` turns the placed ones into
  `ReferenceLink`s (kind `.section`) unless the row meets a link the PDF has on that page (hyperref books keep theirs:
  Bruus, Zwiebach, Peskin, Tong's notes but a few rows), saved as `SavedContents.rowLinks`. `ReferenceLinks` puts them on
  the pages with the book's links (`linksToPut`: links + rows; reloaded on `MadeContents.didChange`), so Remove Links
  leaves them and Remove Table of Contents takes them. None when the PDF's own table of contents already matches.
- **Merge** (the owner's choice) with the PDF's own: entries matched by title (numbers aside) nearest by page, or a junk
  title on the same page; an own entry whose page holds its title is right and kept; else (or a junk title) fixed; a
  made entry without a match is added after its previous sibling, else under its parent; the PDF's extras stay. A PDF
  whose own is correct and complete is left unchanged ("already matches").
- **Stored** in the book's links.noindex file (`LinksFile.contents`, `LinksEntry.contents` = its count; links and
  contents are updated without touching each other, the entry goes when both are empty). `ContentsState` swaps its
  `root` (in-memory `PDFOutline` tree from `MadeContents.tree`; the PDF's own `ownRoot` untouched) and posts
  `ContentsState.changed`; `loadMade()` reads the store only when the panel has loaded (after the first draw), ⌘;,
  bookmark names or Copy Highlights ask. Section links use Lookup's entries (`MadeContents.outline`), remade when it
  changes. A changed file gets its contents (then links) remade on open.
- Measured 2026-12-10 over the owner's 61 text books: where a good own table of contents exists, ~99% of matched entries
  on the same page (Bruus 227/227, Zwiebach 189/189, Girvin–Yang 323/323); the 10 books without one get one (Tong's GR
  118/118 headings found, Freedman–Proeyen 373/385, Arfken 192/200, Weinberg QFT I 126/149); 1–12 s per book (Arfken).
- **From the headings** (HeadingFinder.swift, pure; `HeadingRules`; Plans/contents-from-headings.md; 2026-12-11): with
  no printed Contents page (or none with entries), `ContentsReading` reads every page's lines with their type
  (`headingPieces`: text through the line's ranges, size and boldness from `page.attributedString`, which has the same
  text; a line holding a picture's U+FFFC — an OCR'd page's scan — placed by its text's selection alone) and
  `HeadingFinder.entries` makes the table (`Result.fromHeadings`, `SavedContents.fromHeadings`, never merged). The
  owner's choices: automatic (no separate command); a PDF with its own table of contents is **left alone**
  (`MadeContents.Outcome.keptOwn`) unless half its titles are junk (`isUsableOwn`: Le Bellac's "CBO…" names); minor
  headings ("Problems", "References") included; a paper's title isn't an entry. The rules:
  - pieces joined on a baseline only when close (two columns stay apart; a heading number joins its title from
    farther); on a two-column page, each stretch of column lines left column first;
  - numbered: "3.2", "§105" (1–3 digits, so Landau's § past 99), "IV." / "A." (with the dot), "Chapter 3", "Appendix
    B", "B.2", "Part II"; a number alone over its title ("CHAPTER I" / "IDEAL FLUIDS", Le Bellac's "2"); a large title
    with its number after it ("The Quantum Hall Effect 1", Willsher); set apart = ×1.08 the page's type (the larger of
    the page's usual size and the book's), bold on a page that isn't, or space above (0.9 of its size, measured from a
    line's top minus 1.25 sizes when a symbol made it tall) and short or in capitals (revtex's "III. RESULTS" spans the
    column), or right under a heading just found (2.1 / 2.1.1); a title starting lowercase, a name ("E. M. LIFSHITZ"),
    no word of 4+ letters ("5 Vol. 360. A") or a run-in appendix sentence (kept as "Appendix B") isn't one;
  - each numbering (arabic, chapter, roman with its letters, appendix) keeps its longest chain where each number can
    follow the one before (`follows`: up by at most 2, or a first subsection), earliest on ties; one numbering of one
    heading isn't one (but for a chapter or appendix);
  - unnumbered: ×1.3 the type (chapter titles), a known word (`frontWords` / `backWords` / `minorWords`, "Preface to
    the Second Edition" by prefix) set apart, or capitals with space above and two words of 3+ letters;
  - a heading's second line: right below, in its type when that isn't the text's, or both in capitals; "ef- fect"
    joined; not after a known word, not a list item ("1)", "[1]", "a.");
  - never: the top 7% / bottom 5%; the page's top (bottom) line in text type at the height most pages' set-off top
    lines have (`Bands`: Willsher's heads at 9%; a page's first line of text isn't set off); a line near the top or
    bottom on the row of the printed page number (`Bands.offset`: printed − file page, agreed by a quarter of the
    pages; Landau's "§3 Hydrostatics 5" tight against the text) or starting/ending with the page label; a number twice
    on a page, the one near the edge (an OCR'd head whose number misread); a Contents or index page's list (only what's
    below it: Falkowski's short Contents then "1 Introduction"); the same unnumbered heading again within 3 pages;
    anything above the first paragraph (3 lines of 40+ characters) of the first page with text, but front matter; before
    the first numbered heading, only front and back matter.
  - Levels: parts, then chapters (or large titles bigger than the top numbered ones), then the numbers' depths; a
    paper's "A." under its "IV."; arabic numbers in a roman-numbered paper under the heading before them; front/back
    matter at the top numbered level; other minor headings under the chapter when sections are numbered within chapters
    (Le Bellac's "Exercises"), else under the section (Landau's PROBLEMS under its §).
  - Measured 2026-12-11 (`HEADINGS=1 contents-report`, an own entry counted when a heading with its title is on its
    page): Bruus 211/230, Zwiebach 221/232, Tong Fluid 103/105, Willsher 64/66, Gromov's thesis ~137/147, PRX Quantum
    21/23, Schwartz 248/269 (+ its subsections), Peskin 136/277; Landau all 16 chapters and §1–§141 but §138, PROBLEMS
    and its capital subheadings; Le Bellac 109 (chapters, sections, Exercises, appendices; chapter 5's title, whose
    number is a picture, as a large title); the papers without a table: their roman sections, letters, appendices,
    ACKNOWLEDGMENTS and REFERENCES. In the helper: Landau 7.4 s, 78 MB peak; Le Bellac 1.5 s, 37 MB.
- Checks: contents-builder (window-free; also the helper's output read back; headings from made-up pages: a book, a
  two-column paper, an old book with § and CHAPTER I, running heads with printed numbers, a Contents page) and the
  madecontents test app (quiet; `Checks/out/pdfs/contents.pdf`, `contents-own.pdf` and `contents-plain.pdf` — no page
  labels, words run together — and `headings.pdf` / `headings-own.pdf` — a paper with no Contents page, without and with
  its own table — from `tools/make_contents_pdf.py`; a helper made to stop on a page, `ContentsHelper.stopsAtForChecks`,
  and one that can't start); the developer tool `Checks/tools/contents-report` (`HEADINGS=1`: from the headings
  whatever the PDF has).

**Spots PDFKit loses** (LinkSpots.swift). A PDF link going to a "FitH"/"FitBH" or "FitR" place (often through a named
place in the /Names tree: all of David Tong's notes but Fluid Mechanics) comes out of PDFKit with only its page, so a
click and the preview land at the page's top. `LinkSpots.fill(pagesIn:)`, called from `ReferenceLinks.viewMoved` (so on
every move of any page view, for every PDF), looks once at each page in view ±1: links whose destination has no y get
the left/top their place gives in the file (read with CGPDF: the page's /Annots matched by /Rect, /Dest or /A /D, named
places from the catalog's /Dests and /Names /Dests tree, read once per document), set on the annotation in memory.
PDFKit writes the change into its copy of the page (`pageRef` then shows it), never into the file. "XYZ" places PDFKit
reads itself; a name only the catalog's /Dests knows gets no page from PDFKit and is left alone. Checks: link-spots
(window-free) and the links test app, on `Checks/out/pdfs/spots.pdf` (`tools/make_spots_pdf.py`).

**PDFKit's page analysis is off** (`ReaderView.turnOffPageAnalysis`: the private `documentAnalysisEnabled`, set in
`init` before any PDF, only if PDFKit responds to it). On by default, it scans the pages in view with Vision on
`PDFDocument.formFillingQueue` threads for form fields (and, with the `PDFKit2_OCR_Enabled` default, text in scanned
pages: one page in 12 s, and `page.string` stays empty, so it's no OCR for ⌘F). Lookup uses neither. It also cost memory: the memory check's window with 3 books used 391–474 MB with it on, 210 MB
off (77 vs 258–341 MB after closing two). With the owner's
scanned Chaikin–Lubensky and four other PDFs open it froze a window for 8+ minutes (the main thread waited in
`fetchAnnotationsWithCompletion` on a page the scan held), and finding "fields" on the first pages of kinetic.pdf and
Archisman.pdf it read `-[PDFView document]` on its queue. **Never override a `PDFView` property PDFKit may read off
the main thread** (`document`): Swift 6 checks a main-actor override's caller and stops the app (EXC_BREAKPOINT in
`@objc ReaderView.document.getter`). `ReaderView` reacts to `.PDFViewDocumentChanged` instead. Checks: page-analysis
(window-free; it also reads `document` on another thread).

**Updates and releases** (Updates.swift, main.swift, release.sh; Lookup ▸ Check for Updates…, Help topic `updates`).
Lookup is published on GitHub, not notarized (the owner's choice): a downloaded copy needs Open Anyway once (README),
then updates itself with Sparkle 2 (pinned exactly in Package.swift; tools in `.build/artifacts/sparkle/Sparkle/bin`).
- **In the app:** `UpdateChecker` (Updates.swift) is a protocol; `SparkleUpdates` in main.swift implements it with an
  `SPUStandardUpdaterController` made by `start()`, which `AppDelegate` calls `Updates.startDelay` (1 s) after launch,
  so Sparkle costs the first frame nothing. The menu item validates on `canCheckForUpdates`. Sparkle asks on the second
  launch whether to check automatically (daily) and keeps its own `SU…` keys in the app's defaults.
- **Info.plist:** `SUFeedURL` = `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml` (GitHub
  redirects to the latest non-pre-release's file); `SUPublicEDKey`, whose private half is in the owner's login keychain
  (`generate_keys --account lookup`; back it up with `-x <file>`: without it no installed copy accepts an update).
  The version is in both `CFBundleShortVersionString` and `CFBundleVersion` (Sparkle compares the latter;
  `./release.sh version X.Y.Z` sets both).
- **Bundle:** `build.sh` copies Sparkle.framework into Contents/Frameworks (the binary has an `@executable_path/
  ../Frameworks` rpath from Package.swift) and the licences into Contents/Resources/Licenses. App: ~8 MB.
- **release.sh:** needs a clean tree, the signing certificate and a real feed URL; `./build.sh universal`, zips with
  `ditto` into build/release/Lookup-X.Y.Z.zip, signs it with `sign_update --account lookup`, writes appcast.xml (one
  item; optional HTML notes file as its description), then prints the tag and GitHub release steps (both files
  attached to the release).
- **Never change** the bundle id `local.lookup.reader` (settings and Application Support data live under it) or the
  feed URL's repository without a redirect: installed copies would lose their data or their updates.

**Look.** `Theme` holds fixed dark colors and metrics measured from the owner's reference screenshot (sidebar #252525,
black page area, #3B3B3B selected row, 28pt rows on a 30pt pitch). Reader windows force `.darkAqua`.

**Preferences** (`UserDefaults`): `tabPosition`, `tabsHidden`, `contentsShown`, `showsSidebarAtLeftEdge`,
`warnsBeforeQuitting`, `splitStacked`, `searchesFolders`, `searchFolders`, `quickTapGoesBack`, `quickTapMilliseconds`,
`showsLinkPreviews`, `linkPreviewDelay`, `linkPreviewWidth`, `linkPreviewHeight`, `pageColors` (the theme's id),
`pageThemes`, `pageColorsLeaveFigures`, `copiesCleanText`, `contentsShowsBookmarks`, `contentsShowsHighlights`,
`highlightColors`, `highlightColor` (the one used last), `highlightsFollowPageColors`, `typesetsMath`, `mathShortcuts`,
`mathUsesTeX`, `texPath`, `texPackages`, `fixesWrongPDFLinks`
(changes post `Preferences.didChange`, and every window relayouts), `splitRatio`, `sidebarWidth`,
`contentsWidth`, `tabBarAnimationDuration` (used by both bars and the peek). The last session is under `"lastSession"`.

**Commands and shortcuts** — the single source of truth is `Commands` (Commands.swift):
- `MainMenu.add(_:to:)` creates a menu item for a `Command` and registers it with `ShortcutStore`, which applies the
  current key equivalent and keeps it in sync, including AppKit's auto-inserted ⌥ alternates (e.g. "Close All").
- `ShortcutStore` persists only overrides (JSON under `"shortcuts"`; an override with a nil shortcut means "none").
  Assigning a used shortcut takes it away from the other command. Built-in menu items (Quit, Settings…) can't be
  reassigned. Items needing Fn are ignored for conflicts.
- Settings ▸ Shortcuts and Help's shortcut list show `Commands.groups`. To add a customizable command: define it in
  `Commands` (and a group), add it in `MainMenu`, implement the `@objc` action on the right responder, and mention
  it as `{id}` in Help.md.
- **Shortcut encoding (verified empirically, don't change):** `key` = the event's `charactersIgnoringModifiers` and
  the mask = ⌘⌥⌃⇧. So ⇧⌘] is `"}"`+⇧⌘ (`"]"`+⇧⌘ never matches), ⌃⇧⇥ is `"\u{19}"`, and arrows are `"\u{F700}"…`.
  Non-Latin layouts are mapped to the Latin key via `UCKeyTranslate`. Tab without ⌘/⌃ is rejected because focus
  navigation consumes it before menus. Other ⌥-only shortcuts do work.

**Action routing.** Menu actions are nil-targeted. App-wide actions (open, settings, tab position, hide sidebar,
table of contents) live
on `AppDelegate`; tab actions live on `ReaderWindowController` and guard `isKey`. A panel like About is key but not
main, and AppKit would otherwise route ⌘W/⌘1 to the reader behind it. `AppDelegate.closeTab(_:)` is the ⌘W fallback
that closes non-reader windows such as Settings.
