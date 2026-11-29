# Plan: reading the text of scanned books (OCR)

Planned 2026-11-29; built 2026-11-30 on the branch `ocr` (see CLAUDE.md, "Reading scanned books' text"). Choices
marked (proposed) are Claude's; the owner may change them. The questions at the end took the proposed answers when the
owner said "build ocr" (question 1 answered: both menus).

## The owner's choices

- **Scanned books should work like normal PDFs:** ⌘F finds words, selecting and clean copying work, highlights and
  notes on the text work, ⌘E works. Search-only (option A) is out.
- **The owner's PDFs are never changed** (option B): Lookup keeps a hidden copy that holds only the text.
- **Only when the owner asks.** Nothing reads a book by itself: not at launch, not when a book opens.

## Why it matters

29 of the 144 PDFs in ~/Drive/Books are scans with no text at all: 12 big textbooks (Di Francesco 908 pages,
Chaikin–Lubensky 719, Weinberg 685, Goldstein 647, Griffiths 596, Schiff 563, Carroll 526, Rana–Joag 479, Topological
Phases 393, Quantum Fields in Curved Space 348, Griffiths solutions 250, CMP/output 179; about 7,000 pages) plus
scanned or handwritten notes and problem sets. In them today ⌘F finds nothing, nothing can be selected or copied,
and only free notes work (a highlight needs text). Another 31 PDFs have some pages without text (figures, inserted
scans).

## What was measured (probes on 10 pages each of Chaikin–Lubensky and Weinberg)

- macOS's own text recognition (Vision, "accurate", nothing to install): **about 0.13 s per page**, so ~1.5–2 min
  for a 700-page book, once. The very first use on this Mac loads the model (~25 s, measured on 27 Nov).
- Invisible text written behind each page reads back as the page's text: PDFKit's find locates words and selection
  works.
- **A copy that redraws the scans is 2–10× the book** (macOS re-compresses the images: Chaikin 10×, Weinberg 2×).
  **A copy holding only the invisible text is ~9 KB per page**: ~6 MB per big book, ~60 MB for all 29.
- Placing one stretched run per line gave stray spaces inside words ("fi ll", "prim itive"); one run per word fixes
  that (to verify: see step 0).
- Equations come out garbled. Prose, headings and captions read well.
- PDFKit's own OCR (inside its page analysis, now switched off) read one page in 12 s and its text never reached
  `page.string`: no shortcut.

## What you'll see (proposed)

**Starting it.** Edit ▸ Find ▸ **Read Text** (no default shortcut; one can be set in Settings ▸ Shortcuts). It's
enabled only for a PDF that's mostly scanned and has no text copy yet. While that book is being read, the item reads
**Stop Reading Text**.
- **Also in the File menu** (the owner, 2026-11-29): File ▸ Read Text, in its own group below Restore Last Session,
  enabled and titled the same way (Read Text / Stop Reading Text). Forget Text stays in Edit ▸ Find only (proposed).
  - How: `ShortcutStore` keeps one menu item per command (`menuItems[command.id]`), so the File item is a second
    plain `NSMenuItem` with the same action, not registered. Validation goes by the action, so both items get the same
    enabled state and title. The shortcut, if one is set, shows on the Edit ▸ Find item only, and Help's menu path
    names Edit ▸ Find. Showing it on both would mean letting `ShortcutStore` keep several items per command (shared
    code, so the full quiet suite).
- **When ⌘F finds nothing in a scanned book,** the find bar says so and offers the same thing: "No text in this
  scanned PDF — Read Text". It only offers; nothing starts until you click.

**While it reads.**
- The book stays open and readable exactly as now.
- Progress shows in the find bar's row ("Reading text · 312 of 719 — Stop") when it's open, and in a small box at the
  bottom left of the page, styled like the page box, with a × to stop. The title banner says when it starts and when
  it's done ("“Chaikin–Lubensky” now has text").
- One book at a time; a second request waits its turn.
- Pages read so far are kept, so stopping, closing the tab or quitting never wastes the work: Read Text later carries
  on where it stopped.

**When it's done.** The book switches to its text in place, at the same spot, in every tab and window showing it
(split halves included), with a brief redraw of the page. From then on, and every time you open that book:
- ⌘F finds words, selecting and copying work (Copy's paragraph clean-up too), highlights and notes work on the text,
  ⌘E works.
- The table of contents, printed page numbers and links stay as they were: they still come from your file.
- Your bookmarks, highlights and notes stay tied to your file, as now.

**Forgetting.** Edit ▸ Find ▸ **Forget Text** (asks first) deletes the copy; the book goes back to a plain scan.
Highlights made on its text stay drawn where they are, but can't be extended or copied as text until it's read again.

**Opening a book that has its text.** It opens straight on the text: no switch, no flash. Nothing extra runs at
launch.

**Limits.** Equations, chemical formulas and tables of numbers come out as garbled text (searchable words around them
are fine). Handwritten notes go through the same reader; expect weaker results there. The text follows Lookup, not the
file: other apps (Preview, Spotlight) still see a plain scan.

## How it works

### One rule: the file is the original, what's displayed is the copy, structure comes from the original

- **The original** (your file) is the identity: `ReaderTab.url`, the tab's title and window title, Show in Finder,
  recent documents, ⌘K's "already open", sessions and ⇧⌘T, bookmark and highlight keys, the OCR store's key.
- **The copy** is what's displayed: the PDFView's document, page strings, selection, find, copying, highlight text
  pieces and page marks.
- **Structure** comes from the original: the outline, page labels, link annotations and figures.
- Page indices and page-space points are identical in both by construction (same page count, same media and crop
  boxes including their origins, same rotation), so `ReadingPosition`, bookmarks, highlight rects, notes, history and
  sessions need no change.

### ReaderTab and the documents

- `ReaderTab` keeps `let url` (original), gains `let source: PDFDocument` (the original) and makes `document` the
  displayed one: `private(set) var document` (the copy once read, else `=== source`), with `isRecognized` and one
  `useDocument(_:)` that swaps it and replaces `pageText`. The `ReaderTab` object itself stays the same across a swap:
  the find bar, ⌘K targets, the split partner, ⌃⇥'s order and the contents panel all hold tabs by identity.
- The copy `PDFDocument` carries an associated object pointing at its original (`structure`, self when there's no
  copy), so code that only has a view or a page can reach it: `pageLabel(at:)`, `PDFDestination.moved(to:)` (same page
  index, same point and zoom, on the displayed document).
- `contents` (ContentsState) is built from `source`; `bookmarkKey` (path, permanent ID, page count, file number) from
  `source`, so the copy's own random PDF ID never leaks into the stores; `pageText` reads the copy's file;
  `removeTab` / Close Other Tabs compare and `forget` by `source`.
- Labels come from the original at the known places: bookmark names, Copy Highlights and Notes, ⌘;, the page box and
  typing a page number. (Not by overriding `PDFPage.label`: PDFKit might call it off the main thread.)
- `AppDelegate.loadDocument` returns the pair `{source, document}`. A URL inside the OCR store is refused or mapped to
  its original, and no copy URL ever reaches recent documents, `SavedTab` or `ReaderTab.url`.

### Drawing the scan under the copy's text

- The copy's pages hold only invisible text. A `ScanSource` (the original's `CGPDFDocument`, an unfair-lock-guarded
  page cache, `@unchecked Sendable`) hangs on the copy as an associated object, set on the main thread before any view
  sees it. `ThemedPage` finds its original page through it (cached on the page as an associated object: `ThemedPage`
  must keep no stored properties) and, wherever it called `super.draw` (four places in PageColors.swift), draws the
  original `CGPDFPage` instead, through the copy page's transform and clipped to its box. Nothing on the tile threads
  touches `@MainActor` state or `page(at:)` / `index(for:)`.
- Page colours, "leave figures alone" (`PageFigures` scans the original page's content), highlights and note icons
  keep working, aligned because everything uses the copy page's transform.
- Link previews draw from the copy (scan plus marks).
- If CoreGraphics' drawing doesn't match PDFKit's own (interpolation, annotation appearances), fall back to drawing
  a second, delegate-less PDFDocument of the original with `page.draw(with:to:)`, prefetched on the main thread.
- A copy page with no scan source must never be shown: the loader guarantees it, and a stale or mismatched copy is
  never displayed (the original opens as today).

### Structure from the original

- **Contents:** unchanged objects (the original's outline). Only jumps cross documents: contents clicks and ⌘;'s
  chapter results go through `PDFDestination.moved(to:)`. The panel's highlight, bookmark naming, ⌘; and Copy
  Highlights and Notes' chapters keep working on page indices, which match.
- **Links:** when the copy opens, and before any view shows it, each original link annotation is recreated on the
  copy's page (fresh `PDFAnnotationLink`s, destinations and GoTo actions moved to the copy's pages; URL actions as
  they are). PDFKit's own link handling, the Back history after a link, link previews and marker mode then work
  unchanged. Other annotations from other apps aren't copied.
- **Rotation:** CoreGraphics can't write a page's /Rotate, so the copy's page rotation is set from the original when
  it opens (or fixed up once after writing; step 0 decides).

### Reading the pages (the engine)

New files, with the pure parts window-free and checkable: `OCRLayout.swift` (data, reading order, word placement),
`OCRWriter.swift` (the copy), `OCREngine.swift` (rendering, Vision, the job), `OCRStore.swift` (index, files,
matching, staleness).

- **Which pages:** pages without text (fewer than ~20 letters, or a whole-page image with little text) go to Vision.
  Pages that already have text carry their own words into the copy through the same writer (word boxes from
  `page.selection(for: range)?.bounds(for: page)`, not `characterBounds(at:)`: on a page whose text is an old OCR
  layer the latter reported the wrong place, measured on Sakurai 2026-11-29: "(1.1.1)" at x 209, really 520), so
  mixed PDFs keep exact text on those pages and the copy always has every page.
- **Rendering:** never through the tab's document (that would add the page colours and highlights). A private,
  delegate-less `PDFDocument` of the file, reopened every 10–20 pages so decoded scans don't pile up; a grayscale bitmap
  at 2.5× (about 180 dpi), capped near 10 MP; one page at a time in an autorelease pool.
- **Vision:** `VNRecognizeTextRequest`, revision pinned (3), accurate, language correction on, English plus the
  owner's main spelling language if supported, no automatic language detection (math pages confuse it), optionally
  the outline's titles as custom words. Per word: `boundingBox(for:)` quads (skew and sideways text kept). Handwriting
  goes through the same request. A page-level error records an empty page and carries on.
- **Alternative to try:** macOS 26's `RecognizeDocumentsRequest` gives paragraphs, lines and words in reading order;
  if it's fast enough it could replace the hand-made reading order (step 0).
- **Reading order:** PDFKit's page text follows drawing order, so the writer draws in reading order: split lines at
  wide gaps (Vision can merge across a narrow column gutter), then a recursive cut into blocks (headings, columns,
  figures and captions), blocks top to bottom, columns left to right, lines top to bottom, words left to right.
- **Placing the invisible text:** CGPDFContext, text drawing mode invisible, one font (Helvetica), ligatures and
  kerning off, ligature characters (ﬁ, ﬂ…) turned into letters first. One font size per line from its height; one run
  per word stretched to the word's box; an explicit space between words filling the gap exactly, so PDFKit adds no
  extra spaces and drops none; a turned text matrix for words at an angle. Each page keeps the original's media and
  crop boxes.
- **Background work:** one job at a time app-wide, on a utility-priority queue, with a system "activity" so App Nap
  doesn't slow it while the owner is in another app. A stop flag is checked between pages (~0.2 s each). Progress goes
  to the main thread at most a few times a second.
- **Writing:** each page's result is appended to a journal as it's read (so stopping or quitting loses nothing); at the
  end the whole copy is written in one pass (~1 s for 900 pages) to a temporary file and renamed into place. The raw
  results are kept compressed beside it, so a later fix to reading order or placement can rewrite the copy without
  reading the book again.
- **Memory:** measured before, at the peak and after a job. If Vision keeps a large model in memory afterwards, the
  engine moves into a small helper process that ends with the job (decided on measurements, not up front).

### Storage, and knowing the copy still belongs to its file

- `Application Support/<bundle id>/ocr.noindex/` (Spotlight skips it; not Caches, which macOS may empty and which
  would orphan highlights made on the text): `index.json`, and per book `<uuid>.pdf`, `<uuid>.words`, `<uuid>.json`
  (metadata) and a journal while reading. Test apps use their own folder.
- An entry is found like bookmarks (`BookmarkMatching`: path, then file number, then permanent ID, with the same page
  count), so a renamed or moved book keeps its text.
- Still current? Size and modification date as recorded → yes. Otherwise, off the main thread and never on the first
  frame, a SHA-256 of the file: equal → yes (dates updated). Different but the same pages (count, boxes, rotation),
  e.g. re-saved by Preview → used, marked "the file changed since its text was read". Pages differ → not used; Read
  Text offers to read it again. Nothing is deleted silently.
- Metadata stamps the copy's format, the layout version and the engine (API, revision, settings, macOS version).
  Nothing upgrades by itself; reading again writes a new copy and then removes the old one once no tab uses it.

### When the copy is ready (and Forget, the reverse)

For every tab in every window whose `source` is that original (duplicates and other windows included): a tab without
a view just gets `useDocument`; a loaded view keeps its spot (position, zoom, Fit Page, layout), closes a note box
first, swaps to the new document and goes back to the spot; highlights are attached to the new document under the
original's key; an open find bar on that tab reopens with the same query; the contents panel refreshes. A view with a
note box being typed in, a page number being typed, or the mouse held down waits until that ends. Highlights' text
pieces are rebuilt from their rects against the new text (so highlights made before still extend and copy).

## Checks

- **A scanned test PDF:** a tool (`Checks/tools`) renders known text pages to images and writes an image-only PDF:
  two columns, a figure with a caption, a page turned 90°, a page with an offset crop box, a page that keeps real text
  (mixed), handwriting-like text, plus an outline, page labels and one internal link (added by hand, as
  make_toc_pdf.py does).
- **Window-free:** `ocr-layout` (reading order, word placement maths, ligatures), `ocr-writer` (synthetic results →
  copy → read back: words without inner spaces, order, find, one line per drawn line, boxes and rotation equal to the
  original's), `ocr-store` (index, matching after a rename, staleness cases, versions, an unreadable index set aside),
  `ocr-engine` (real Vision on the test PDF: expected words found, matched loosely, since recognition varies across
  macOS updates).
- **Test app `ocr` (quiet):** Read Text on the test PDF through `readText(of:)` (no key-window check), wait, then:
  the tab switched in place at the same spot, ⌘F finds words, clean copy, a highlight on OCR'd text, contents clicks,
  page labels, the link and its Back, bookmarks and highlights still keyed to the original, page colours drawn,
  duplicates in a split switched too, stop and carry on, Forget, and a restored session opening straight on the copy.
- **Measured:** launch time with an OCR'd book in the session (`LOOKUP_TIMING`), memory before / peak / after a job,
  speed per page, copy size per page.
- What can't be checked quietly: how the progress box and find-bar row look (focus run or by eye).

## Step 0 results (probes, 2026-11-30)

- **Vision, classic request** (accurate, revision 3): 0.13–0.15 s per page; one box per word works (6 of 3,340 words
  came back as wide as their line).
- **Placing the text:** a horizontal stretch to the word's box made PDFKit split words after wide letters ("tem
  perature", 10 of 1,491 words): it measures letters without the stretch. **Font size chosen so the word is exactly as
  wide as its box, and only a vertical stretch to the line's height: 0 of 1,491 split**, the closest selection fit, and
  ~13.5 KB per page (~10 MB for a 700-page book).
- **Reading order:** PDFKit's page text follows the drawing order, even for two columns on the same baselines, so the
  writer decides it.
- **Boxes and rotation:** a crop box away from 0,0 comes back as written (to float rounding: 381.600006 vs 381.6, so
  compare with a tolerance). Setting `rotation` on the copy's page after opening keeps its text and selection.
- **`go(to:)` with another document's destination goes nowhere,** so jumps must be moved to the copy (as planned).
- **Drawing the original's `CGPDFPage` matches PDFKit's own drawing pixel for pixel** (6 scanned books, 0 pixels
  different) and is a little faster. No fallback needed.
- **`RecognizeDocumentsRequest`:** right column order and word boxes, but 0.55 s per page on Weinberg's Gravitation
  (the classic request: 0.13) and ~39 s on first use. Not used: Lookup's own reading order instead.
- **Memory:** Vision adds ~80–90 MB while reading and keeps ~20–30 MB after the job (the book let go), for as long as
  the process lives. **So reading runs in a helper process:** Lookup's own executable started with `--ocr-helper`
  (no second target, nothing extra to sign). It reads, writes the journal and the copy, reports progress on stdout and
  exits; Stop ends it. Lookup itself never loads Vision.
- **`characterBounds(at:)` disagrees with selection bounds for ~97% of words,** even in a typeset book (Kardar), and
  is plainly wrong on an OCR layer (Sakurai). Pages that already have text take word boxes from
  `page.selection(for: range)?.bounds(for: page)`: 13–18 µs per word.
- **The 29 scanned books:** tables of contents only in Chaikin (16 entries) and Schiff (564), page labels only in
  Chaikin, no links, no turned pages. **Rana–Joag has 29 Ink annotations** (pen marks on 6 pages): drawing the
  original's page content doesn't draw annotations, so **all of the original's annotations are copied onto the copy's
  pages** (not only links; Popup and Widget skipped), or they'd vanish.

## Steps

0. **Probes first** (settle what the maps couldn't establish without running anything): per-word boxes from Vision;
   that per-word runs plus explicit spaces read back cleanly; two-column order in `page.string`; crop-box offsets and
   rotation round-tripping; what `PDFView.go(to:)` does with another document's destination; CoreGraphics' drawing of
   a scan matching PDFKit's; `RecognizeDocumentsRequest`'s speed and order; Vision's memory during and after a job;
   whether any of the 29 books have outlines, labels or links (they shape how much structure work matters); the speed
   of per-word selection bounds on a page with existing text (if slow, use `characterBounds` only where a few sample
   words agree with their selection bounds).
1. **Engine, writer, store**, with no interface; window-free checks.
2. **Displaying a copy:** `ReaderTab` split, drawing the scan, structure from the original; the test app.
3. **The interface:** Read Text / Stop / Forget, the find-bar offer, progress, switching in place; Help.
4. **Measure and run everything:** memory, launch, the full quiet suite, a focus run.

## Questions for the owner

1. **Where the command goes:** answered 2026-11-29: both Edit ▸ Find and the File menu. Still open: its names
   ("Read Text", "Stop Reading Text", "Forget Text")?
2. **Closing the tab while it reads:** stop (and carry on next time from where it stopped, proposed) or keep reading
   in the background until done?
3. **PDFs with only some scanned pages** (31 of them): offer Read Text only for mostly scanned PDFs (proposed), or for
   any PDF with pages without text (reading just those pages)?
4. **Equations:** keep everything Vision returns (proposed: garbled formulas are still near searchable words), or drop
   very low-confidence text?
5. **Wording** of the find-bar offer, progress and Help: yours, or placeholders for now?
