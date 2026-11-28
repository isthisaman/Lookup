# Plan: highlights and notes

Planned 2026-11-28, not built. The owner's choices came from a mockup: the panel's Highlights side, the pencil mark,
the note shown on hover, and the right-click menu. Choices marked *(my pick)* are Claude's, and the owner may change
them.

## The owner's choices

- **Making a highlight: both.** Select text, then ⌃⌘H or right-click ▸ Highlight, *and* a marker mode in which every
  selection becomes a highlight at once.
- **Notes: option B.** A note can belong to a highlight (a small pencil at its end, the note shown on hover), *and*
  free notes can be pinned anywhere on a page (a note icon there), not tied to any text.
- **Colours the user can edit**, with the last one used remembered.
- **A setting** for whether highlights take on the page colours (Sepia, Dark, the owner's themes) or keep their
  original colours.
- Not answered, so the recommendations stand: they're kept in Lookup's own file, never written into the PDF (like
  bookmarks), and listed as a third side of the contents panel. ⌘; searches them; ⌘K doesn't.

## What the owner will be able to do

**Making highlights**
- Select text, then press ⌃⌘H or right-click ▸ Highlight. It uses the colour used last. Plain selecting still just
  selects, so copying is unchanged.
- **Marker mode** (⌃⇧⌘H *(my pick)*): while it's on, every selection becomes a highlight the moment the mouse button
  is let go. That includes double-clicking a word.
  - A small pill in the highlight's colour at the top of the page says "Highlighting", so it's clear it's on.
  - Esc or ⌃⇧⌘H turns it off.
  - It's per window and ends when the window closes *(my pick)*. Links still work while it's on.
- **Right-clicking a highlight** gives its colours, Add/Edit Note, Copy Text and Remove Highlight.
- **Overlaps:** highlighting text that's already partly highlighted joins them into one highlight in the new colour.
  Any notes are kept, joined with a blank line *(my pick)*.
- ⌘Z undoes adding, removing, recolouring, note edits and moving a note (the window's undo manager, as bookmarks do).

**Notes**
- **On a highlight:** ⌃⌘N on a selection highlights it and opens a small note box.
  - The highlight gets a small pencil at its end.
  - Resting the pointer on the pencil shows the note in the link preview's look (2pt dark frame), after the link
    preview wait from Settings.
  - Clicking the pencil opens the note for editing.
- **Free notes:** right-click on the page ▸ Add Note Here, or ⌃⌘N with nothing selected, which puts the note at the
  pointer (or at the reading spot's left margin if the pointer isn't over the page).
  - A small note icon in the note's colour sits at that spot, sized in page points so it follows the zoom.
  - Resting on it shows the note, clicking edits it, dragging moves it.
- **The note box:** several lines (Return makes a new line). It saves as you type, written to disk 0.5 s after the
  last key and on window close or quit *(my pick)*. Esc or clicking elsewhere closes it.
- **Empty notes:** a free note left empty is removed. Emptying a highlight's note just removes the pencil.

**Colours**
- Five defaults, each with a name the owner can change ("Important", "Question", …): yellow, green, blue, pink,
  purple.
- **Settings ▸ Highlights** (a new page with its own Help topic) holds the colour list, built like the page-colours
  list (`PageThemesView`):
  - + / − / Edit… with a colour well and a name; 1 to 8 colours. The order is the menus' order.
  - Highlights refer to a colour by id, so changing a colour repaints every highlight that uses it.
  - − on a colour in use first says how many highlights use it, then moves them to the first colour.
  - Restore Defaults resets the setting below but keeps the owner's colours (as page themes do).
- **"Highlights take on the page colours"** (checkbox; default On, unconfirmed):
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

**Menus:** the Edit menu gets a Highlights section *(my pick)*. Every item is a `Command`, so it can be reassigned in
Settings ▸ Shortcuts:
- Highlight ⌃⌘H
- Add Note ⌃⌘N
- Marker Mode ⌃⇧⌘H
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
- **Marker mode:** `ReaderView.mouseUp` with a non-empty `currentSelection` highlights it and clears the selection.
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
3. **Making highlights:** ⌃⌘H, the right-click menus (on a selection, on a highlight, on the page), marker mode,
   Undo.
4. **Notes:** the pencil, the note on hover, the note box, and free notes (add, show, edit, drag, remove).
5. **The list:** the panel's Highlights side, ⌘;, Copy Highlights and Notes.
6. **Settings and Help:** Settings ▸ Highlights (`SettingsList`, new page + Help topic `settings=highlights`), Help.md
   sentences for every command, and a CLAUDE.md section. Claude drafts the user text; the owner polishes it.
7. **Checks:**
   - A new quiet test app `highlights`. Menu actions are called through what they call, since a quiet window is never
     key; hover is driven by calling `mouseMoved` directly, as the link preview checks do.
   - The full quiet suite, because this touches shared code (`ThemedPage`, `ReaderView`, Preferences, Commands).
   - A focus run for typing in the note box and the right-click menus, only when the owner is away from the Mac.
   - Then rebuild, measure launch and memory, and offer to relaunch.

## Later

- "Save a Copy with Highlights…", so other apps see them. Note that PDFKit's `write(to:)` has dropped an outline
  here, so check a written copy keeps the table of contents.
- Showing only one colour in the list.
