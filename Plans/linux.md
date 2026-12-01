# Plan: Lookup on Linux

Planned 2026-12-01, after the owner asked whether Lookup could run on Linux. The owner doesn't read on Linux yet but
will need Lookup there every day later. Choices marked (proposed) are Claude's; the owner may change them. Questions
are at the end.

## The owner's choices

- **No rewrite of the Mac app** (2026-12-01). It stays Swift + AppKit + PDFKit: its launch speed, memory and Mac
  feel come from that, and a cross-platform toolkit would make it worse to gain Linux.
- **A separate Linux app later**, sharing Lookup's plain logic with the Mac app, started early enough to be usable
  before it's needed every day. Until then, Sioyek or Zathura on Linux.
- **From now on, new logic is written as plain Swift outside the AppKit files** (window-free, with window-free
  checks), so it carries over.

## What was measured (2026-12-01)

- `Sources/Lookup`: 44 files, ~17,600 lines. 38 import AppKit, 21 PDFKit; also Vision (Read Text), Accelerate
  (page colours), CoreText (the OCR text copy), Carbon (shortcut keys on non-Latin layouts), CryptoKit, `os`, Sparkle.
  Only `Preferences`, `FolderSearch` and `OCRLayout` (~530 lines) need nothing but Foundation.
- `Sources/SwiftMath` (~12,000 lines) draws with CoreText and CoreGraphics. `Checks` ~10,500 lines; quiet mode
  swizzles `NSWindow`.
- **Already plain (~1,700 lines; no AppKit, PDFKit or drawing names inside):** `TabSearchMatcher` + `FoldedText`,
  `FindMatcher`, `BookmarkMatching` / `BookmarkNaming` / `Bookmark` / `BookmarkedFile`, the highlight model
  (`TextPiece`, `PageRect`, `PageNote`, `HighlightChange`, `HighlightColor`, `HighlightExport`, `PageMarks`),
  `NavigationHistory`, `ReadingPosition`, `Session`, `RecentlyClosed`, `PageNumbers`, `MathText`'s rules,
  `PageTheme`, `FolderScan`, the OCR words / journal / entry types, `HelpDocument` + `HelpSearch` (Help.md's
  reader).
- **Plain after a small split (~1,650 lines; one or two AppKit / PDFKit names each):** `ContentsIndex`
  (`PDFOutline` → a list of plain entries), `CleanText` (paragraph rules over plain lines; the spell check passed in),
  `SplitLayout` (`startsGesture` takes `NSEvent`), `LinkPreviewLayout` (only `NSPoint`/`NSRect`/`NSSize`), `OCRLayout`,
  `BookmarkKey` and the three stores (`BookmarkStore`, `HighlightStore`, `OCRStore`: only the key is made from a
  `PDFDocument`), `OCRStaleness`, `PageLayout`, `Preferences`, `SaveCopy`'s file handling.
- So about **a fifth of the code can be shared**; the rest (windows, views, menus, the page view, drawing) is
  written again for Linux. The Help text (Help.md) and the saved files' formats (bookmarks.json, highlights.json,
  the session) can be the same on both.

## The Linux app (proposed)

**Swift 6 + GTK 4 + PDFium**, in this repository:
- **Swift:** one language for both apps, and the shared core is used as is. swift.org ships Swift 6 for the common
  distributions; Foundation, `UserDefaults`, `JSONEncoder`, `FileManager` and `NSRegularExpression` exist there.
  `CryptoKit` → swift-crypto (same API), `OSAllocatedUnfairLock` → `Synchronization.Mutex`.
- **GTK 4** through Swift's C interop (a module map over `gtk4` from pkg-config). Community wrappers (adwaita-swift,
  SwiftCrossUI) are young; stage 0 decides whether one is worth using.
- **PDFium** (BSD licence, fits Lookup's MIT; prebuilt Linux libraries are published) for pages, text, contents,
  links, printed page numbers (`FPDF_GetPageLabel`) and the PDF's ID (`FPDF_GetFileIdentifier`, which
  `BookmarkMatching` uses). Poppler (GPL) and MuPDF (AGPL) would put the Linux app under their licence. **PDFium isn't
  thread-safe**: every call goes through one worker thread.
- **Not chosen:** Qt 6 + QtPdf (also PDFium, more of a ready page view, at home on KDE, but C++ with no shared code;
  the fallback if GTK from Swift proves too painful in stage 0); Rust or a web stack (Electron, Tauri + pdf.js): a
  second language, and a web stack is heavier and slower on big books.

**What PDFKit gave for free and the Linux app must build** (the long pole):
- **The page view:** a GTK widget in a scrolled window that lays pages out (single / continuous / two-up / cover
  alone), renders tiles on PDFium's worker thread at the screen's scale (fractional scaling too), shows them as GPU
  textures, keeps only what's on screen plus a margin, and zooms (Ctrl+= / Ctrl+−, pinch). Only the 3 most recently
  used tabs keep a view, as on the Mac.
- **Text:** a page's text and each character's box (`FPDFText_*`), giving selection, Copy, find highlights and
  `CleanText`'s lines. Links and destinations (`FPDFLink_*`), contents (`FPDFBookmark_*`).

**Mac pieces and their Linux counterparts:**

| Mac | Linux |
|---|---|
| AppKit windows, views, menus, events | GTK 4 |
| PDFKit | PDFium + Lookup's own page view |
| Vision (Read Text) | Tesseract (Apache licence), in the same helper-process design; the invisible-text copy written with PDFium's editing calls |
| vImage (page colours) | the same formula (`recolourPixels`) as a plain pixel loop; the formula moves to the core |
| CoreText / CoreGraphics in SwiftMath | TeX fallback first (pdflatex → drawn by PDFium); porting SwiftMath's drawing to FreeType/HarfBuzz/Cairo last, or never |
| `NSSpellChecker` (hyphens in Copy) | Enchant or Hunspell dictionaries |
| Carbon `UCKeyTranslate` | GTK's key values |
| Sparkle + signing | AppImage and/or Flatpak (stage 4) |
| Application Support | `~/.local/share/lookup` (XDG) |

**Linux differences to design for:**
- **No menu bar at the top of the screen.** Proposed: an in-window menu bar with the Mac's menus (so `Commands`
  and Help's menu paths stay true), plus a command palette in the ⌘K bar's look that finds commands and Help topics
  (instead of Help ▸ Search).
- **Keys:** ⌘ becomes Ctrl. Lookup's own ⌃ shortcuts then collide: ⌃W (Open in New Window) with ⌘W (Close Tab),
  ⌃⇧T (Restore Last Session) with ⇧⌘T, ⌃⇧W (Merge All Windows) with ⇧⌘W; ⌃⌘S / ⌃⌘C / ⌃⌘\ need a home too.
  ⌃⇥'s quick tap stays Ctrl+Tab, as in Linux browsers. Proposed: ⌃X → Alt+X and ⌃⌘X → Ctrl+Alt+X, checked against
  the owner's desktop's own shortcuts; the menu bar then opens with F10, not Alt + a letter. All still changeable in
  Settings.
- **Wayland** (most distributions now): an app can't place its windows or read the pointer outside them. Sessions
  bring back window sizes but not positions; new windows aren't cascaded; peeking, the swap button and link previews
  re-check the pointer only through enter / leave / motion events, never by asking where it is. Under X11 both work.
- **Files:** no Downloads prompt. Inside Flatpak, files opened through the file chooser get a different path
  (`/run/user/…/doc/…`), which breaks matching by path for bookmarks and highlights; one reason to start with AppImage.
- **Look:** the fixed dark `Theme` through GTK CSS on reader windows.

## Checks on Linux (proposed)

- The core's window-free checks run there unchanged (plain executables, as now).
- GUI test apps run on a **headless display** (Xvfb, or a headless Wayland compositor such as weston's), so they never
  show on the owner's screen and no quiet mode is needed.
- Building and testing need a Linux machine or a VM (on this Mac: an ARM Ubuntu VM is enough for development); this
  Mac's tools can't build GTK apps for Linux.

## Stages

0. **Probes on Linux** (a VM or the owner's machine; nothing in the Mac app changes). Results go in this plan.
   - Swift 6 there: build the plain logic (copied) and run its window-free checks. Watch accent folding, `NSString`
     search options (case and accents ignored), `FileManager` attributes (the file number "volume:inode" →
     `st_dev:st_ino`), and where `UserDefaults` saves (else a JSON settings file behind the same `Preferences`).
   - PDFium on the owner's heavy books (Pathria, Kardar, Chaikin–Lubensky, Weinberg): time to first page, render time
     per page at 2×, memory; each page's text against PDFKit's `page.string` (⌘F, Copy and the highlights' text
     pieces depend on it); contents, labels, links, the ID.
   - GTK 4 from Swift: one window scrolling PDFium tiles. Launch time, memory, smooth scrolling and pinch zoom on the
     owner's desktop.
   - Tesseract on 10 pages each of Chaikin–Lubensky and Weinberg, against Vision's words in the Mac's OCR store.
   - Go / no-go on the stack (or Qt instead).
1. **`LookupCore` on the Mac** (no visible change). A SwiftPM target that may import only Foundation, using `package`
   access rather than `public`; the ~1,700 plain lines move in, the ~1,650 near-plain ones are split. The Mac app
   imports it; checks.sh compiles it along (as it does SwiftMath), and window-free checks that test only core logic
   compile just the core. Touches `Preferences`, `ReadingPosition` and sessions, so the full quiet suite runs; launch
   and memory measured unchanged. From then on new logic goes into the core when it can.
2. **Linux reader basics.** `Package.swift` builds the Mac app on macOS and the Linux app on Linux (`#if os(…)` in the
   manifest), both over `LookupCore`. Open (file chooser), the page view, zoom, Fit Page, the page box with typed
   pages, tabs (own sidebar, left, as on the Mac), Ctrl+Tab, the ⌘K bar (tabs and recent PDFs), the contents panel,
   back / forward, the find bar (`FindMatcher` over text read in the background), Reopen Closed Tab, sessions, a
   minimal Settings. Launch and memory measured against the Mac app's. Usable alongside Sioyek from here.
3. **The rest, in the order the owner misses them** (question 7): split view, bookmarks, highlights and notes (same
   files and formats), link preview, clean Copy, page colours, page layout, Search Folders, Help (Help.md shared), Save
   a Copy, Read Text, LaTeX in notes, windows (move / merge / name).
4. **Packaging and updates:** AppImage first (Swift's standard library linked in statically; one file, no portal paths),
   Flatpak later if wanted; Linux builds attached to the same GitHub releases; a `release-linux.sh`.

Start stage 2 a few months before Linux becomes daily reading: the page view takes longest, and the owner should live
with it for a while before relying on it.

## Later, or not covered

- **Bookmarks, highlights and read text following a PDF between the Mac and Linux.** The formats are shared, and
  `BookmarkMatching` already falls back to page count + the PDF's ID when the path doesn't exist, so the same PDF on
  another machine could find its entries. Syncing the files themselves (both apps writing them) is its own plan.
- Contributing to an existing Linux reader instead: not planned (different language, licence and design).

## Questions for the owner (proposed answers)

1. Your Linux machine: distribution, desktop (GNOME, KDE, other), Wayland or X11, Intel/AMD or ARM, screen scaling?
   (A KDE desktop tilts toward Qt.)
2. Roughly when will Linux be daily reading? (Decides when stage 2 starts; stages 0 and 1 can come any time.)
3. Menus: **in-window menu bar + command palette** (proposed), or a header-bar menu + command palette only.
4. Keys: **⌘ → Ctrl, ⌃ → Alt, ⌃⌘ → Ctrl+Alt** (proposed).
5. Packaging: **AppImage first** (proposed), Flatpak, or a distribution package.
6. Same repository (**proposed**) or a separate one.
7. Order of stage 3: which Lookup features would you miss first on Linux?
8. Should stage 1 (`LookupCore`) happen soon, between features (proposed: yes; it also keeps new logic from slipping
   into AppKit files), or wait for stage 0?
