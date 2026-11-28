# Plan: highlights and notes

Planned 2026-11-28 (shortcuts, colour names and defaults settled 2026-11-29), not built. The owner's choices came from a mockup: the panel's Highlights side, the pencil mark,
the note shown on hover, and the right-click menu. Choices marked *(my pick)* are Claude's, and the owner may change
them.

## The owner's choices

- **Making a highlight: both.** Select text, then ⇧⌘H or right-click ▸ Highlight, *and* a marker mode in which every
  selection becomes a highlight at once. One key for both (2026-11-29): ⇧⌘H with text selected highlights it, ⇧⌘H
  with nothing selected starts marker mode.
- **Notes: option B.** A note can belong to a highlight (a small pencil at its end, the note shown on hover), *and*
  free notes can be pinned anywhere on a page (a note icon there), not tied to any text. ⇧⌘N for both.
- **Colours the user can edit**, with the last one used remembered. Names are optional.
- **A setting** for whether highlights take on the page colours (Sepia, Dark, the owner's themes) or keep their
  original colours. **On by default** (confirmed).
- **The Edit menu** holds the commands (confirmed).
- ⇧⌘H and ⇧⌘N are free: Lookup doesn't use them, and the owner's own overrides are only ⇧⌘S and ⇧⌘C.
- Not answered, so the recommendations stand: they're kept in Lookup's own file, never written into the PDF (like
  bookmarks), and listed as a third side of the contents panel. ⌘; searches them; ⌘K doesn't.

## What the owner will be able to do

**Making highlights**
- Select text, then press ⇧⌘H or right-click ▸ Highlight. It uses the colour used last. Plain selecting still just
  selects, so copying is unchanged.
- **Marker mode:** ⇧⌘H with nothing selected starts it. While it's on, every selection becomes a highlight the
  moment the mouse button is let go. That includes double-clicking a word.
  - **The marker palette** (the owner's idea, 2026-11-29): while marker mode is on, a vertical box sits at the
    right edge of the page, halfway down. It replaces the "Highlighting" pill that was planned here: the box itself
    shows marker mode is on.
    - **Colours:** one round swatch per highlight colour (1 to 8, in the Settings order), the colour in use ringed.
      Clicking one makes it the colour for the next highlights (and the "last used" colour). The pointer resting on
      a swatch shows its name, if it has one. Keys 1–8 pick a colour too, while marker mode is on (confirmed).
    - **Note button** (a pencil, under a thin line): turns note mode on or off (confirmed). While it's on, a
      selection becomes a highlight with its note box already open, and a click on the page without dragging puts
      a free note there. Clicking the pencil again, or Esc, goes back to plain highlighting.
    - **Close button** (×) at the bottom: ends marker mode (confirmed).
    - **Look:** the find bar's style (dark, rounded, thin border, shadow), about 36pt wide. It's placed against the
      window's right edge, clear of the scroll bar, so it doesn't drift while the bars slide (as the find bar is).
      In a split it sits on the half you're in. It's over the pages and under the ⌘K bar; the find bar (top right)
      and the page box (bottom right) don't reach the middle, so they never overlap it.
  - Esc (note mode first, then marker mode), ⇧⌘H again with nothing selected, or the palette's × turns it off.
  - It's per window and ends when the window closes *(my pick)*. Links still work while it's on.
- **Right-clicking a highlight** gives its colours, Add/Edit Note, Copy Text and Remove Highlight.
- **Overlaps:** highlighting text that's already partly highlighted joins them into one highlight in the new colour.
  Any notes are kept, joined with a blank line *(my pick)*.
- ⌘Z undoes adding, removing, recolouring, note edits and moving a note (the window's undo manager, as bookmarks do).

**Notes**
- **On a highlight:** ⇧⌘N on a selection highlights it and opens a small note box. ⇧⌘N with the pointer on a
  highlight with nothing selected opens that highlight's note *(my pick)*.
  - The highlight gets a small pencil at its end.
  - Resting the pointer on the pencil shows the note in the link preview's look (2pt dark frame), after the link
    preview wait from Settings.
  - Clicking the pencil opens the note for editing.
- **Free notes:** right-click on the page ▸ Add Note Here, or ⇧⌘N with nothing selected, which puts the note at the
  pointer (or at the reading spot's left margin if the pointer isn't over the page).
  - A small note icon in the note's colour sits at that spot, sized in page points so it follows the zoom.
  - Resting on it shows the note, clicking edits it, dragging moves it.
- **The note box:** several lines (Return makes a new line). It saves as you type, written to disk 0.5 s after the
  last key and on window close or quit *(my pick)*. Esc or clicking elsewhere closes it.
- **Empty notes:** a free note left empty is removed. Emptying a highlight's note just removes the pencil.

**Colours**
- Five defaults: yellow, green, blue, pink, purple. **Names are optional** (the owner's choice): the defaults have
  none, and a colour can be given one ("Important", "Question", …) or not. Menus and the colour list show the colour
  itself, with its name beside it if it has one; VoiceOver reads the name, else the colour ("yellow").
- **Settings ▸ Highlights** (a new page with its own Help topic) holds the colour list, built like the page-colours
  list (`PageThemesView`):
  - + / − / Edit… with a colour well and an optional name; 1 to 8 colours. The order is the menus' order.
  - Highlights refer to a colour by id, so changing a colour repaints every highlight that uses it.
  - − on a colour in use first says how many highlights use it, then moves them to the first colour.
  - Restore Defaults resets the setting below but keeps the owner's colours (as page themes do).
- **"Highlights take on the page colours"** (checkbox; default On, confirmed):
  - **On:** highlights are drawn before the page is recoloured, so they change with the theme. On Dark they become a
    darker tint, with light text.
  - **Off:** highlights keep their exact colour, like a marker on paper. After recolouring, the page is drawn again
    inside the highlight's outline on white, then multiplied by the colour, the same way "leave figures alone" works.
    On Dark this shows dark text on the bright colour.

**The list (contents panel: Contents | Bookmarks | Highlights)**
- **Rows:** a colour bar, the highlighted text in up to 2 lines, the note under it in up to 2 lines, and the page on
  the right. Free notes show with their icon. Everything is in page order, then top to bottom as shown.
- **Current row:** the highlight or note at the reading line is marked, by the same rule as bookmarks and the
  current chapter.
- **Using it:**
  - Click jumps there (`recordingJump`, so ⌘[ comes back).
  - Return or double-click edits the note.
  - ⌫ removes the highlight or note, and ⌘Z brings it back.
  - Right-click gives the colours, Copy Text and Remove.
- **Narrow panel:** at the panel's narrowest (160pt) the switch can't fit three words, so it shows icons there.
- The side last used is remembered (`Preferences.contentsShowsBookmarks` becomes a three-way value).

**Searching and copying out**
- ⌘; also lists highlight text and notes (new `TabSearchCandidate.Kind`s), and is renamed "Search Contents,
  Bookmarks and Highlights…". ⌘K stays tabs and files.
- **Copy Highlights and Notes** (Edit menu and the list's right-click menu) copies the whole PDF's highlights and
  notes as text, grouped by contents chapter with printed page numbers:
  ```
  ## 3.1 Transport coefficients
  - p. 16: "the heat flux is proportional to the gradient of temperature"
    Note: Check this against eq. 3.2
  ```

**Menus:** the Edit menu gets a Highlights section (confirmed). Every item is a `Command`, so it can be reassigned in
Settings ▸ Shortcuts:
- Highlight ⇧⌘H. One command, so one shortcut: its menu title follows what it will do (set in validation): "Highlight"
  with text selected, "Start Marker Mode" with nothing selected, "Stop Marker Mode" while it's on.
- Add Note ⇧⌘N (on a selection: highlight + note; on nothing: a free note at the pointer).
- Highlight Colour ▸ (the colour list, ticked)
- Copy Highlights and Notes (no shortcut)

## How it's built

- **Model and store** (`Highlights.swift`):
  - A `Highlight` has: id, colour id, pieces (page index + `NSRange` in `PDFPage.string`, from
    `PDFSelection.range(at:on:)` / `numberOfTextRanges(on:)`), its outline per page (line rects in page space, so
    drawing never needs text layout), its text (cleaned with `CleanText`), an optional note, created and modified
    dates.
  - A `PageNote` (free note) has: id, colour id, page, point in page space, text, dates.
  - The store is like `BookmarkStore`, in its own `highlights.json`, so a damaged file can't take the bookmarks with
    it. An unreadable file is moved aside, never written over.
  - PDFs are found with `BookmarkKey` / `BookmarkMatching` (path, else permanent ID + page count + file number), so a
    renamed or moved PDF keeps its highlights. Those types may be renamed to something general, such as
    `DocumentKey`.
  - The store posts `didChange`, and every open document of that file refreshes, including separate
    `PDFDocument`s of one file in two windows.
- **Making the outline:** from `currentSelection.selectionsByLine()`, one rect per line in page space. A line with
  null or empty bounds is skipped before PDFKit is asked anything (the Schwartz p535 crash; CopyText already guards
  this way).
- **Drawing:** in `ThemedPage.draw`. PDFKit draws pages on background threads, so each page carries its own list
  (rects + colour, note icons) as an associated object behind a lock, set on the main thread. `ThemedPage` must keep
  no stored properties.
  - Highlights are multiplied over the page, so the text stays dark on light paper.
  - With "take on the page colours" On, they're drawn inside the `drawRecoloured` closure; Off, as described above.
  - Note icons are drawn last.
  - Link previews draw through the same pages, so they show highlights for free. Find highlights and selections
    stay PDFKit's, on top.
- **Redrawing after a change:** try `PDFView.annotationsChanged(on:)` for just that page first; else `needsDisplay`,
  the nudge page colours use.
- **No PDFKit annotations,** so Lookup stays clear of PDFKit's annotation machinery (`fetchAnnotations` / form
  analysis, the freeze lead with the owner's scanned books).
- **Hit testing** (right-click on a highlight, hover on a pencil or note, dragging a note) uses the stored rects in
  `ReaderView` (`mouseDown`/`mouseUp`/`mouseMoved`/`menu(for:)`), next to the link code. Hovering reuses the link
  preview's timer and pointer checks.
- **Marker mode:** `ReaderView.mouseUp` with a non-empty `currentSelection` highlights it and clears the selection
  (in note mode, also opens its note; a click without dragging puts a free note there). First check that mouseUp
  reaches `ReaderView` after a drag selection: PDFKit handles a press on a link in a loop of its own (found with the
  Back fix) and may do the same while selecting; if so, act on `.PDFViewSelectionChanged` once the button is up.
- **Marker palette** (`MarkerPalette`, a small view of its own): made the first time marker mode starts (no launch
  cost), a subview of `ReaderContentView` placed like the find bar (against the window's right edge, vertically
  centred on the current half's page area, re-placed in `relayout()`), hidden when marker mode ends. Swatches are
  rebuilt when the colour list changes (`Preferences.didChange`). Its buttons call the same actions as the menu items,
  so the checks can press them directly.
- **Launch:** the file is read on a background queue after the first window draws. A page drawn before that is
  redrawn once if its PDF has highlights. Measure ms to first window (`LOOKUP_TIMING`) and the footprint with a PDF
  holding ~500 highlights.
- **Not covered:**
  - Annotations already in a PDF from Preview or Skim still show (PDFKit draws them), but aren't listed or editable.
  - A PDF replaced by a different version of the same length may show its highlights in the wrong place (like "no
    reload when a PDF changes").

## Order of work (branch `highlights`, one session; each step builds on the store)

1. **Store and model,** with a window-free check `highlights-store`: saving, the unreadable file moved aside, page
   order, overlaps joining, a removed colour's highlights moving, moved and renamed files, the
   Copy Highlights and Notes text, ⌘; ranking with the new kinds.
2. **Drawing:**
   - colours and the "take on the page colours" setting
   - checked by drawing pages into a bitmap and reading pixel colours on Normal, Sepia and Dark, with the setting on
     and off
3. **Making highlights:** ⇧⌘H (highlight, or marker mode with nothing selected), the marker palette (colours,
   note mode, ×, keys 1–8), the right-click menus (on a selection, on a highlight, on the page), Undo.
4. **Notes:** the pencil, the note on hover, the note box, and free notes (add, show, edit, drag, remove).
5. **The list:** the panel's Highlights side, ⌘;, Copy Highlights and Notes.
6. **Settings and Help:** Settings ▸ Highlights (`SettingsList`, new page + Help topic `settings=highlights`), Help.md
   sentences for every command, and a CLAUDE.md section. Claude drafts the user text; the owner polishes it.
7. **Checks:**
   - A new quiet test app `highlights` (including the palette: where it sits, alone and in a split, during bar slides,
     and its buttons). Menu actions are called through what they call, since a quiet window is never
     key; hover is driven by calling `mouseMoved` directly, as the link preview checks do.
   - The full quiet suite, because this touches shared code (`ThemedPage`, `ReaderView`, Preferences, Commands).
   - A focus run for typing in the note box and the right-click menus, only when the owner is away from the Mac.
   - Then rebuild, measure launch and memory, and offer to relaunch.

## Later

- "Save a Copy with Highlights…", so other apps see them. Note that PDFKit's `write(to:)` has dropped an outline
  here, so check a written copy keeps the table of contents.
- Showing only one colour in the list.
