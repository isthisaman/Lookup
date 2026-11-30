# Plan: Save a Copy (highlights, notes and a scan's text in a PDF other apps can read)

Planned 2026-11-30, after the owner asked "how can I save a PDF?". **Built first (2026-11-30), ahead of the stages
below:** File ▸ Save a Copy… copies the file as it is, and a PDF in a temporary folder (a browser's "open in") is then
read from the kept copy, its bookmarks, highlights and read text moving with it (CLAUDE.md, "Save a Copy"). The
checkboxes below would join that sheet. Choices marked (proposed)
are Claude's; the owner may change them. Questions are at the end.

## What it's for

Lookup never changes a PDF. Highlights, notes and bookmarks live in Lookup's own files, and the text read from a scan
lives in a hidden copy only Lookup uses. So nothing Lookup adds can leave Lookup: send the PDF to someone, or open it
in Preview, Skim or on an iPad, and it's the bare file. **Save a Copy…** writes a *new* PDF that carries:

- **highlights and notes** as real PDF annotations, which Preview, Skim, Acrobat and iPad apps show and list;
- for a scanned book you've had Lookup read, **its text**, so other apps can search, select and copy it too.

The original stays exactly as it was, byte for byte.

## What was measured (probes, 2026-11-30, on the owner's books and the check PDFs)

**Saving with PDFKit** (`PDFDocument.write(to:)` on a document opened from its file):
- Keeps the table of contents, printed page numbers (labels), links (Pathria's 3,261, Kardar's 1,200, same targets),
  form fields, turned pages, crop boxes and the catalog's entries (metadata, named destinations, open action).
- Fast and doesn't grow the file: Pathria 0.14 s (6.3 → 7.6 MB), Nielsen–Chuang 7.6 → 7.6 MB, a whole scanned book
  with a highlight added 0.1 s (Chaikin–Lubensky 5.66 → 5.68 MB, Weinberg 28.1 → 28.1 MB).
- **Highlights and notes go in cleanly:** a Highlight annotation with one quad per line, its colour and the note as its
  text, and a Text (sticky note) annotation, both read back by PDFKit and by CoreGraphics with an appearance stream
  (`/AP`), so other apps draw them as Lookup made them. Accents and `$…$` come back as typed.
- PDFKit **drops pop-up annotations** when saving (the Text and Highlight keep their text; other apps make their own
  pop-ups).
- PDFKit **drops changes to the table of contents**: entries added to an existing one, or a new one in a PDF without
  one, are gone after saving (Kardar 83 → 87 in memory → 83 saved; Weinberg 0 → 4 → 0). CLAUDE.md already notes this
  for `outlineRoot`.
- **PDFKit saves a page subclass's own drawing into the page.** A test subclass's red square came out in the saved
  page. So Lookup must never save the documents it shows: their `ThemedPage`s would put the page colours and Lookup's
  own highlight drawing into the file, and a read scan's shown document is the invisible-text copy. Saving always
  starts from a fresh `PDFDocument` of the file, with no delegate.

**Putting a scan's text in** is the hard part:
- Drawing the text into each page (a page subclass that draws the scan plus the invisible words, saved by PDFKit) does
  put text in, keeping contents, links, annotations, turned pages and crop boxes, **but loses the printed page
  numbers** (i, ii… became 1, 2…) **and redraws the pictures**: Chaikin–Lubensky 5.6 → 50.6 MB (9×, its pages are
  JBIG2), Weinberg 28 → 44 MB, 4–5 s each. CoreGraphics redrawing pages into a new PDF grows them the same way (20
  pages of Chaikin: 157 KB in the book, 1.5 MB redrawn). So neither PDFKit nor CoreGraphics can do this well.
- **Text in its own layer works:** text inside a form object (a PDF "XObject") drawn after a page's own content is
  page text for PDFKit: found by search, selected and placed right, even when the page's own content leaves its
  drawing settings changed (wrapped in q … Q). It survives a later PDFKit save with highlights added.
- That layer can be **added at the end of the file** (an "incremental update", the way Preview saves its own edits):
  the original bytes stay untouched and only the text is added (~13.5 KB per page, as Lookup's text copy: Chaikin's is
  10 MB, so ~16 MB in all).
- The owner's 146 PDFs: none encrypted; 72 keep their index as a plain table, 74 as compressed streams (nearly all with
  objects packed into streams, PDF 1.5); many already end in such updates (one has 50). Of the 29 scans, 22 use plain
  tables and 7 compressed streams. So Lookup's reader of the file's index must handle both kinds.

## What you'll see (proposed)

- **File ▸ Save a Copy…** (⇧⌘S, can be changed in Settings ▸ Shortcuts), for the tab in the half you're in. It opens
  the usual save sheet on the window, in the PDF's own folder, named like "Toshi (annotated).pdf" (wording is a
  placeholder until the owner gives theirs).
- Under the file name, checkboxes for what goes in:
  - **Highlights and notes** (on; greyed out when the PDF has none);
  - **Text read from the scan** (on; shown only for a scanned book Lookup has finished reading).
- Choosing the original itself (or another name for the same file) is refused in the sheet: "Lookup never changes your
  PDFs. Choose another name." Replacing some other file asks first, as usual.
- While it saves (a big scan with its text: a few seconds), the title banner says "Saving…"; then
  "Saved: Toshi (annotated).pdf". If something goes wrong, an alert says so and nothing is left behind.
- A typed note or a rename that's in progress is saved first, as quitting does.

**In other apps:** each highlight is a highlight of its colour (the palette's colour, not changed by page colours),
with its note as the highlight's comment; a free note is a sticky note at its spot. A highlight running over two pages
becomes one highlight per page, the note on the first. Math in notes is saved as typed (`$…$`). Bookmarks don't go
in (see the questions).

**Opening the copy in Lookup:** it's a new file, so Lookup's own highlights for the original don't show on it (the
original's path still exists, so `BookmarkMatching` won't claim the copy). Its saved highlights are drawn by PDFKit as
any PDF's annotations, and Lookup's highlight tools don't edit them. A copy with a scan's text opens as a normal PDF
with text (no Read Text needed).

## How it works

**Stage 1: highlights and notes (PDFKit only).**
- `SaveCopy` (new file, SaveCopy.swift). `SaveCopy.annotations(for: AnnotatedFile, palette:, pages:)` builds, per page,
  the annotations to add (pure apart from making `PDFAnnotation`s, so a window-free check can test it):
  - a `Highlight`'s `rects` (page space, one per line) grouped by page → one `.highlight` annotation per page:
    bounds = the union, `quadrilateralPoints` relative to the bounds' origin (PDFKit's convention; saved as absolute
    `/QuadPoints`), `color` = the palette colour, `contents` = the cleaned note (first page only), `modificationDate`;
  - a `PageNote` → a `.text` annotation at `iconRect`, its colour and text;
  - no author (`/T`) unless the owner wants one (question 2).
- `SaveCopy.write(original:to:including:)` runs on a background queue: opens a **fresh** `PDFDocument(url:)` (never the
  shown one), adds the annotations, writes to a temporary file in the destination folder, checks it (opens, same page
  count, the annotations are there), then moves it into place (replacing only after the sheet asked). The original is
  only ever read.
- `ReaderWindowController.saveCopy(_:)` (guards `isKey`) ends typing, finds the tab's `source` and its
  `AnnotatedFile` (`HighlightStore.shared`, by the same key the panel uses), shows the `NSSavePanel` sheet with the
  accessory view, refuses the original (`panel(_:validate:)`, comparing resolved paths and `BookmarkKey.fileID`), then
  calls `write`. A command `saveCopy` in Commands (File group) and MainMenu, `{saveCopy}` in Help.md.

**Stage 2: a scan's text (Lookup's own small PDF writer).**
- **Which text:** only pages Lookup *read* (`OCRPageText.source == .recognised` in the `.words` file). Pages that
  already had text keep only their own, or search would find every word twice. Offered only for a finished copy
  (`OCREntry.complete`); a copy matched by its pages after the file changed (`fileChanged`) is fine, since its pages are
  the same.
- **Reading the original's structure** (PDFFile.swift, new): memory-map the file; find `startxref`; read the index as a
  plain table or a compressed stream (`/W`, `/Index`, Flate with PNG predictors), following `/Prev` and `/XRefStm`;
  find objects in object streams (`/ObjStm`, `/N`, `/First`); a small tokenizer for PDF objects (dictionaries, arrays,
  names with `#xx`, literal and hex strings, numbers, references, booleans, null; streams skipped by `/Length`, itself
  maybe a reference). It walks the page tree for each page's object number and dictionary, with inherited
  `/Resources`, `/MediaBox`, `/CropBox`, `/Rotate`.
- **The text layer for a page** comes from Lookup's text copy (written by `OCRWriter`, so the word placement already
  checked there is reused): the copy page's content stream becomes a form object (`/BBox` = its media box, its own
  `/Resources`), and the fonts it uses are copied over once for the whole book (the copy's objects renumbered; the
  copy is CoreGraphics' output, PDF 1.3 with a plain table and one subset font).
- **The update appended to a copy of the original's bytes:** one shared stream `q`, one shared stream
  `Q q /LkText Do Q`, per read page its form object and a new version of its page dictionary: its own entries copied as
  written, except `/Contents` = [`q`, the old contents…, the tail] and `/Resources` = its resolved resources plus
  `/XObject /LkText` (a name chosen not to clash). Then an index for the new objects in the original's kind (a plain
  table, or an uncompressed index stream), with `/Prev` and the same `/Root`, `/Info` and `/ID`. A file that was
  "fast web view" (linearized) simply isn't any more, as after Preview saves it.
- **Both chosen:** the update is written first to a temporary file, then stage 1 opens *that* with PDFKit and adds the
  annotations (PDFKit keeps the text layer: measured).
- **Checked before it's kept:** the result opens in PDFKit and CoreGraphics, has the same page count, labels, contents
  entries and links as the original, and a sample of read pages has the copy's words in `page.string`. If Lookup's
  reader can't follow the file (a damaged index PDFKit repairs quietly, an encrypted file — none of the owner's are) or
  the check fails: the temporary file goes, and an alert offers to save without the text (question 5).

## Stages

1. Highlights and notes: SaveCopy.swift, the command, the sheet, Help. Checks below. Small; nothing at launch.
2. A scan's text: PDFFile.swift (reading), the update writer, wiring into stage 1. Measured on the owner's 29 scans
   (read-only; only the saved copies in Checks/out), time, size and peak memory, before it's offered.
3. (Only if the owner wants it) bookmarks as contents entries: PDFKit drops changes to the contents, so this would need
   the stage 2 writer to rewrite the `/Outlines` tree. Not planned unless asked.

## Checks

- **save-copy** (window-free, new): builds annotations from hand-made `AnnotatedFile`s (two lines, a highlight over a
  page break, a note with math, a free note, a turned page, the crop-boxed page) on `scanned.pdf`, `labels.pdf` and
  `toc.pdf`; saves; reads back with PDFKit and with CoreGraphics: absolute `/QuadPoints` match the rects, colours,
  texts, `/AP` present; contents, labels, links, the Ink annotation, rotations and crop boxes kept; the original's
  SHA-256 unchanged; saving onto the original refused. Stage 2 adds: the update written for `scanned.pdf` with its text
  copy (made as ocr-engine makes it): known words found on read pages, page 5 (real text) not doubled, everything
  above still kept, the original's picture streams byte-identical in the result, and a copy of `scanned.pdf` saved with
  a compressed index (a `make_scanned_pdf --xref-stream` variant) gives the same result.
- **pdf-file** (window-free, stage 2): the tokenizer and index reader on hand-written cases (plain table with several
  sections and `/Prev`, index stream with predictors, object streams, a reference as `/Length`, hybrid `/XRefStm`).
- The `ocr` test app gets one more step: Save a Copy with the text through `SaveCopy.write`, the sheet left out (a
  quiet window can't show one).
- Then rebuild, measure launch (unchanged: nothing runs at launch) and memory while saving Chaikin–Lubensky, and offer
  to relaunch.

## Questions for the owner (proposed answers)

1. Name and place: **File ▸ Save a Copy…, ⇧⌘S** (proposed). Also in the tab's right-click menu? (proposed: no)
2. Author on the saved notes (other apps show it): **none** (proposed), or the Mac's user name as Preview does.
3. A highlight's note in other apps: **the highlight's own comment** (proposed), or also a sticky note at the pencil.
4. Bookmarks: **left out** (proposed; they've never gone in the PDF), or stage 3.
5. When the text can't be added to a file: **say so and offer to save without it** (proposed), or save it the
   bigger way (pictures redrawn, printed page numbers lost).
6. The suggested file name (placeholder "Toshi (annotated).pdf"): your wording.
