# Plan: tables of contents and equation links

Planned 2026-11-29, not built. The owner asked for this because many books have no table of contents, and in some
the entries or links go to the wrong place. Their `linkify_pdf.py` (repo root) does it for Sakurai with settings typed
in by hand (an 18-page offset, page ranges, the equation format) and writes a new PDF. This plan does it inside
Lookup for any book: by Lookup alone where that's reliable, and with Claude's help where it isn't. Choices marked
*(my pick)* are Claude's, and the owner may change them.

**Revised 2026-12-09** after studying how Sioyek does it (its source, and its rules tried on the owner’s books; see
"How Sioyek does it"). The main change is a new stage 3, **Lookup's own links**, built first: choose Make Links
once for a book and its equation numbers, figures, sections and citations become links, found by Lookup itself,
working like the PDF's own. Claude moves to stages 4–5, only for books where Lookup alone does poorly. The owner's
decisions are at the end.

## The owner's choices

- **Only when I ask.** Lookup never builds, checks or sends anything on its own. A command does it. Stage 3's Make Links is
  the asking, once per book.
- **Use Claude (or another model) for what Lookup can't do reliably on its own** (the owner, 2026-11-29: "everything
  can't be done locally reliably"): reading a messy Contents page, and working out how a book numbers and refers to
  its equations.
- **PDFs that would need OCR are not compatible** (the owner, 2026-11-30: "simply say pdf is not compatible … and
  bypass the problem"). A scan with no text of its own gets a message instead of a table of contents or equation
  links. This holds even after Lookup has read its text (Plans/ocr.md), so this feature and OCR never meet. A PDF
  whose file already carries a text layer, even one made by OCR elsewhere (Sakurai, Weinberg QFT, Griffiths Particle
  Physics), has text of its own and is compatible.
- Not answered, so the recommendations stand: what Lookup builds is saved in Lookup's own files and never written into
  the PDF (like bookmarks and highlights), and the work comes in stages (below). Claude only, not other models, to
  begin with *(my pick)*.

## The idea: Claude proposes, Lookup checks

- **Claude does the judgement:** it reads the Contents pages (as images, so OCR mistakes don't matter) and returns the
  entries, or it looks at a few sample pages and returns *rules*: what an equation number looks like, where it sits,
  and how the text refers to it.
- **Lookup does everything exact, and checks Claude's answer before using it:** it finds each heading on its page,
  and every equation number and reference on every page, with positions. Whatever doesn't check out isn't used, and
  Lookup says how much that was.
- **Never the whole book:** a 600-page book is ~400,000 tokens per pass (dollars, slow), and models are poor at exact
  positions. Contents pages and a few sample pages cost cents, and rules cover every page.

## How Sioyek does it (read from its source, 2026-12-09)

Sioyek (GPL-3.0, C++ on MuPDF) does this with fixed rules and no links: nothing is written into the PDF or saved. Its
code is not copied here (Lookup is MIT); only the ideas, which Lookup builds in its own way.

- **One pass over the whole book when it opens** (a background thread, every page's text with character boxes). It
  collects:
  - **Equation numbers:** text like `(2.3)` or `(1.4.53)` (digits and dots only) counts as an equation's number when
    the character before it is more than 5 widths of "(" to its left (a displayed equation's number stands apart
    from the equation). A number found more than once keeps every place.
  - **Bibliography entries:** `[12]`, `[Ein05]` within the first 3 characters of a line.
  - **"Generic" targets:** a line that *starts* with a capitalised word of 3+ letters and a number: "Figure 3.2",
    "Table 1", "Theorem 4.1" (captions and statements).
  - **A table of contents, only for a PDF without one** (on by default, up to 5,000 entries): every text block of
    6–59 characters that starts like "1.2." or "IV.", nested by the numbering ("1.2" goes under "1."). It can be
    exported as JSON or written into a copy of the PDF.
  - The whole text as one string, for the searches below.
- **At a click** (middle-click jumps; right-click shows a floating preview, Tab steps through several candidates),
  the text under the pointer is matched, in this order:
  1. a word of 3+ letters and a number ("Fig. 3.2"): the generic targets with that number, best first by how many
     leading letters the words share (Fig ↔ Figure);
  2. `(2.3)`: the equation with that number, on the page nearest the current one;
  3. `[12]`: the bibliography entry;
  4. inside selected text (author–year, "Smith et al. 2010"): the selection's longest word searched in the whole
     text, the other words checked within the next 400 characters, then the closest entry on that page;
  5. an abbreviation such as "QFT": its first "(QFT)" in the book, with the words before it whose initials spell it
     highlighted.
  If nothing matches, a middle-click on a paper's title in the bibliography searches for it on the web.
- **What it misses:** an equation number alone on its line in the text order (the character before it is the end of
  the line above, often not far enough left), numbers on the left (an open pull request, #783, not merged; the
  maintainer doubts it works for all PDFs), section references (headings read "3.6 Title", not "Section 3.6", so
  "Section 3.6" matches some other line that starts with those words), OCR'd text with split numbers. Its contents
  rule picks up the printed Contents page itself (entries pointing at the Contents page), copyright lines
  ("530.1 43—dc20") and exercises ("2.1) Verify that…").

**Sioyek's rules on the owner's books** (re-implemented with PDFKit in a scratch prototype; Sioyek reads MuPDF's
blocks, so its own results may differ a little; checked against each PDF's own internal links where it has them):

| | Sioyek's equation rule | + "alone on its line, right 40% of the page" |
|---|---|---|
| Sakurai (1,116 equation links, made by `linkify_pdf.py`) | 959 right (86%), 1 wrong page, 156 not found | **1,065 right (95%)**, 1 wrong page, 50 not found |
| Schwartz QFT (73 links) | 53 right, 2 wrong page, 18 not found | 60 right, 2 wrong page, 11 not found |
| Peskin (73 links) | 48 right, 1 wrong page, 24 not found | 50 right, 1 wrong page, 22 not found |

- What's still missed: numbers that aren't in the page's text at all (Sakurai's "(1.1.9)", Peskin's "(4.86)": OCR
  lost them), and OCR'd numbers with spaces (Weinberg QFT I: 212 numbers found in 632 pages).
- **A PDF's own links can be wrong:** in Tong's Fluid Mechanics, 10 of 18 equation links go 1–2 pages before the
  equation, while the rule finds the right page ("∂ρ/∂t + ∇·(ρu) = 0 (1.2)" is on p. 13; the link goes to p. 11).
- **Figures and sections:** captions are found ("Figure 3.2"); sections aren't (Tong GR's "Section 4.5" went to p. 11).
  Sections should go to the table of contents entry with that number instead.
- **Contents rule:** finds most numbered headings of a book that has a table of contents (Peskin 88 of 96, Schwartz
  163 of 171, Zwiebach 158 of 164, Nielsen–Chuang 207 of 217) but with as many junk entries or more (93, 558, 100,
  257), and on Tong's notes almost every entry points at the Contents page. Stage 1's way (read the printed Contents
  page, then find each heading) stays.
- **Speed:** the whole pass took 0.6–3.8 s per book (Schwartz, 863 pages, the slowest) with PDFKit.

## What was measured (2026-11-29, ~/Drive/Books, 144 PDFs)

- 12 books of 100+ pages with text have no table of contents (Sakurai, Weinberg QFT, Arfken, Supergravity, Shankar
  QFT, Landau Fluids, Ramond, Kleppner…). In 10 of them a printed Contents page was found automatically. 29 PDFs are
  scans with no text: not compatible (see the owner's choices).
- Wrong or poor ones: Griffiths Particle Physics (every entry one page early), Le Bellac (entries named
  "CBO9780511721700.003"…), Preskill (5 entries named after files), Lectures on Phase Transitions (scraps of OCR
  text), chapters only in Munkres, Weinberg II, Shankar QM and Vanderbilt. In Coleman, every link on the printed
  Contents page goes to page 1.
- **Lookup alone** (a prototype with no per-book settings): Sakurai 74 of 81 entries land exactly on the heading (the
  18-page offset worked out by itself), Supergravity 381 of 385, Girvin–Yang 366 of 368. Against ~50 books whose own
  table of contents is good: 94% of entries on the same page, 95% within one. About 1.5 s per book, 7.8 s at most.
  Weak on OCR'd Contents pages (Weinberg 102 of 142, with junk lines among them) and misleading page labels (Arfken 75
  of 201).
- **With Claude** (each test one request with only the pages Lookup would send):
  - Weinberg's 11 Contents page images → 136 clean entries; Lookup placed **132 of 136** on the heading line.
  - Sakurai's equations, from 4 sample pages: Claude's rules, applied by Lookup to the whole book, found 2,446
    equation numbers (140 found twice, 12 out of order) and resolved **1,274 of 1,341 references (95%)**. The owner's
    hand-tuned rules from `linkify_pdf.py`: 2,458 (226 twice, 17 out of order), 1,186 of 1,242 (95%). Claude also
    named the gap: a reference that ends a line sits as far right as an equation number (a cue: the number standing
    alone on its line).
- **Positions on OCR'd pages:** `page.characterBounds(at:)` reports the wrong place (Sakurai's "(1.1.1)" at x 209,
  really 520). `page.selection(for: range)?.bounds(for: page)` is right. Use that everywhere here.

## What the owner will be able to do

### Stage 1: a table of contents from the printed Contents page (Lookup alone)

- **View ▸ Contents and Links ▸ Make Table of Contents** *(my pick: a submenu, since the stages add several items)*,
  no default shortcut (can be set in Settings ▸ Shortcuts). The contents panel's empty state ("No table of contents")
  gets a button that does the same. Right-clicking the contents list gives Make Table of Contents again (to rebuild
  it) and **Use the PDF's Own Table of Contents**.
- **A scanned PDF** (no text of its own): every Contents and Links command answers with a sheet: "“Goldstein” is a
  scan without text, so Lookup can't make a table of contents or link equations for it." *(my pick: a sheet with OK,
  since a banner goes by too fast to read)*. The panel's empty state shows no button for it.
- **Where it reads from:** the page in view if it looks like a Contents page; otherwise the first 45 pages. So when
  Lookup can't find the Contents page itself, go to it and choose the command again.
- **While it works** (1–2 s, up to ~8 s): the panel opens and says "Reading the Contents pages…" with a spinner. You
  can keep reading. Closing the tab stops it.
- **The result:** the entries nested as in the book (numbering gives the levels: 3, 3.4, 3.4.1; entries such as
  Problems take their level from how far they're indented), each going to the heading itself, not the page top. The
  title banner says "Made a table of contents: 81 entries, 74 found on their pages". Everything that uses the table of
  contents uses it: the current-chapter highlight, ⌘;, automatic bookmark names, Copy Highlights and Notes.
- A line under the list says "Made from the printed Contents (pp. v–vii)" (or "…with Claude") *(my pick)*.
- **A PDF that has its own table of contents:** Lookup's replaces it, in Lookup only *(my pick)*; Use the PDF's Own
  Table of Contents goes back (⌘Z brings Lookup's back).
- **When it can't:** "Couldn't find a printed Contents page. Go to it and choose Make Table of Contents again." An
  entry whose heading isn't found goes to the top of the page the Contents page gives, shifted by the book's offset.

### Stage 2: a clickable printed Contents page (Lookup alone)

- While Lookup's table of contents is in use, each line on the printed Contents page works as a link: the pointing
  hand, the link preview, a click goes there, ⌘[ comes back. Where the PDF has its own link on that line, Lookup's wins
  *(my pick)*, which fixes Coleman's.

### Stage 3: Lookup's own links (Lookup alone; decided 2026-12-09)

The owner's design, replacing the earlier ⌘-click idea: choose once per book, and Lookup's links then behave exactly
like the PDF's own (pointing hand, the link preview, a click goes there, ⌘[ comes back).

- **View ▸ Contents and Links ▸ Make Links** (no default shortcut). Once stage 1 exists it opens a small sheet:
  ☑ Links, ☑ Table of contents (ticked when the PDF has none; unticked, "replaces the PDF's own", when it has one).
  Until then it makes links straight away. **Remove Links** takes them away. Only when asked: nothing is made on
  opening a book.
- **While it works** (1–6 s on the owner's books): the title banner says "Making links in “…”…", then "Made 1,065
  links in “…”" (or "Found nothing to link in “…”"). Closing the book meanwhile doesn't stop it: the links are kept
  for next time.
- **Remembered per book:** a book with links gets them back when it opens again, after the window has drawn. A file
  that changed (other pages) gets its links made again in the background; the owner asked for them once.
- **What becomes a link** (details in "What the first version finds" below): equation numbers, figures / tables /
  theorems and the like, sections and chapters (through the PDF's own table of contents, until Lookup makes one), and
  bracketed citations.
- **The PDF's own links stay as they are.** First version: Lookup only adds links where the PDF has none (no clash
  is possible). Second step: a link of the PDF's that fails a check (the page it goes to doesn't show what it names,
  as in Tong's Fluid Mechanics, 10 of 18 one or two pages early) is replaced, per a setting **When a PDF's own link
  points to the wrong place: ● Use Lookup's (default) ○ Keep the PDF's**; links that check out are always kept.
- Scanned books (no text of their own): the "not compatible" sheet, as in stage 1.
- Nothing is drawn on the page.

#### What the first version finds

- **Equations:** "(2.3)", "(1.4.53)", "(2.3a)", "Eq. 2.3", "eqs. (2.3) and (2.5)", "(2.3)–(2.5)" (each number).
  Target: the equation's own number: text matching the number pattern whose text before it on its line ends more than
  5 widths of "(" to its left (Sioyek's rule), or that's alone on its line in the right 40% of the text area. Lands a
  little above the number's line, so the equation shows. A number found twice: the nearest one at or before the
  reference's page, else the nearest after. A plain number "(12)" links only after an equation word ("Eq.", "eqs.",
  "equation"), so list items "(3)" and years "(1995)" never do.
- **Equation numbers without parentheses** (added 2026-12-10, the owner's Cooper–Halperin–Ruzin 1997 paper: its text
  lost the parentheses, drawn in a font PDFKit can't read): in a PDF with fewer than 10 "(n)", a bare number ending a
  line right after the equation's end, lined up with 3+ others at a column's edge, counts. Two-column books are read
  left column first. On that paper: 108 numbers, 149 of 161 references linked (before: none).
- **Figures, tables, theorems…:** a word and a number ("Fig. 3.2", "Table 1", "Theorem 4.1", "Exercise 4.5",
  "Appendix B"). Target: a line starting with that word (or one sharing its start: Fig ↔ Figure) and number, the
  caption-looking one first (followed by ":" or "."). A figure's lands with the space above the caption (the figure)
  in view.
- **Sections and chapters:** "Section 3.6", "Sec. 3.6", "§3.6", "Chapter 4". Target: the PDF's own table of contents
  entry whose title starts with that number. A book without one, or whose entries have no numbers (Tong's Fluid
  Mechanics, Srednicki, Vanderbilt), gets no section links yet.
- **Citations:** "[12]", each number of "[12, 15]", "[Ein05]". Target: a line starting with "[12]" (the entry after
  the citation, nearest first: bibliographies per chapter). Only if such an entry exists, and not inside an equation,
  so "[0, 1]" or "[x, p]" don't link.
- **Never a target:** a line on a Contents, List of Figures or index page (lines ending in page numbers or dot
  leaders), so "Figure 3.2" goes to the figure, not to the list.

#### Possible bugs (2026-12-09) and where they're handled

First version: brackets in maths (1), values and years (2), the List of Figures (3), the preview and selection on
links (15, 16: Lookup's links are real link annotations, so PDFKit's own link handling and Lookup's link preview, Back
and drag-to-select code apply unchanged), the store following renames and Save a Copy (22), finding the link under the
pointer quickly (28: PDFKit does it). Second step (with replacing the PDF's links): which reference a PDF link belongs
to (11), taking a press from PDFKit's own link (12). Later, since they only leave links out: two-column layouts (5),
references split across lines (7), table of contents entries without numbers (9), redoing section links when Lookup
makes a table of contents (25). Already covered by the design: 4, 6, 8, 10, 13, 14, 17–21, 23, 24, 26, 27, 29.

### Stage 4: asking Claude for the table of contents

- **Settings ▸ Claude** (a new page): paste your Claude API key (from the Claude Console; billed per use, separate
  from a Claude subscription). Lookup keeps it in the macOS Keychain and never shows it again. The page says what is
  sent, when, and roughly what it costs. Without a key, the Claude commands are greyed out and say where to add one.
- **View ▸ Contents and Links ▸ Make Table of Contents with Claude.** When the plain command's result looks poor (no
  Contents page found, or under 90% of entries found on their pages), its message offers **Ask Claude** too *(my
  pick)*.
- **What's sent:** images of the Contents pages (found as in stage 1, or the page in view), with their text when
  they have any. Nothing else. ~10–30 cents per book on Claude Opus 5.5, once.
- **The result** is checked and shown exactly as in stage 1: "Made a table of contents with Claude: 136 entries, 132
  found on their pages."

### Stage 5: equation rules from Claude, for books stage 3 gets wrong

Stage 3's built-in rules found 95% on Sakurai; this stage is for the books where they don't (an unusual numbering
such as "[2.3]" or "(I.2.3)", numbers on the left, OCR'd numbers with spaces, references written "eq. 2.3").

- **View ▸ Contents and Links ▸ Improve Equation Finding with Claude.** Lookup picks ~4 sample pages spread through
  the book (those with the most equation-number-like text near the margins) and sends them, as images and text.
  Claude returns rules (what a number looks like, where it sits, how the text refers to one). Lookup applies them to
  every page itself, then checks them.
- **Checks:** equation numbers in order, how many were found twice, and the share of references that lead to a found
  equation, each compared with the built-in rules on the same book. If Claude's rules aren't better, they aren't used
  and Lookup says so. If they're still poor (under 85% resolved, or many out of order), Lookup sends Claude the
  failures once more (a second request), then keeps whichever rules check best.
- **The result:** "Equations found with Claude's rules: 1,274 of 1,341 references (95%); before: 61%." From then on
  stage 3 uses that book's rules. They're saved (a few hundred bytes per PDF), so this is asked once per book.
  **Use Lookup's Own Equation Rules** goes back (⌘Z brings Claude's back).
- **When it's offered:** the command is always in the menu; Make Links' result adds "Improve with Claude…" when
  its checks are poor (numbers out of order, references that lead nowhere) *(my pick)*.
- ~10 cents per book (two requests at most), once.
- Scanned books: not compatible, as in stage 1.

## How it's built

- **`ContentsBuilder`** (new file ContentsBuilder.swift), in two parts:
  - **Pure** (window-free check):
    - Finding the Contents pages from rows of text: a "Contents" heading plus rows ending in a page number, and the
      pages that follow while they keep doing so. Stop at "List of Figures/Tables", "Preface" or "Foreword".
    - Parsing a row into number, title and printed page. Handles dot leaders, roman numerals, "Chapter 3",
      "Part II", "A.1" and OCR's "4. 1". A row with no page number either joins the next one (a wrapped title) or
      stands alone (a part heading, which goes to the next entry's spot).
    - Levels: from dotted numbers; otherwise the level of the numbered entry nearest in indent.
    - **Printed page to file page:** page labels or a single offset, whichever puts more titles on their pages
      (Arfken's labels misled the prototype). Printed pages only go up through a Contents list. That rule repairs split
      numbers ("4 9" → 49) and drops running heads ("Contents vii") and summary lines.
    - **Finding the heading** (also used for Claude's entries): the title, compared with spaces removed (some PDFs
      have no spaces between words in headings, e.g. Schutz), at the start of a row or right after its number or
      "Chapter N". Take the tallest such row, on the page or a few pages either side.
  - **Compatible or not** (pure, window-free check): the file has text of its own on most pages: at least 80% of ~12
    pages sampled through the book have 20 letters or more (the survey's test; ~0.1 s). It's asked of the file itself
    (the OCR plan's `source`), never of Lookup's OCR copy, so a book Lookup has read stays a scan here. Each command
    checks it first, before anything is read or sent.
  - **Reading** (on a background queue, from a throwaway `PDFDocument` of the file, as ⌘F's `PageText` does,
    reopened every 20 pages to cap memory): rows come from
    `selectionsByLine()`, pieces grouped by height on the page (PDFKit splits OCR'd lines into pieces). **Text comes
    from `page.string` through each line's `range(at:on:)`, never `PDFSelection.string`.** That crashed inside
    CoreGraphics on a Girvin–Yang page even with non-empty bounds (the Schwartz p535 family); with ranges, the same
    book ran clean. Positions come from selection bounds (see What was measured). Title search reads only the
    `page.string`s it needs.
- **`ClaudeClient`** (new file Claude.swift; stage 4):
  - One HTTPS request per question to the Messages API with `URLSession`. Swift has no official SDK, so this is plain
    HTTP: no new dependency. Lookup isn't sandboxed, so no entitlement is needed.
  - Model Claude Opus 5.5 (`claude-opus-5-5`), no model setting *(my pick)*.
  - **Structured outputs** (`output_config.format` with a JSON schema), so the answer is always valid JSON in the
    expected shape.
  - Check `stop_reason` before reading the answer (`max_tokens`, `refusal`). A refused request falls back to another
    model automatically (the API's server-side fallback; on by default, can be dropped).
  - Exact header and API-version values are taken from the current docs when building.
  - Page images: rendered at ~1600 pt on the long side (PNG, ~1,600 tokens each), sent base64 with the page's text.
  - Errors in plain words: no key, key refused, no network, rate limited (try again later), refused. The key is read
    from the Keychain only when a request is made. Test apps use their own Keychain item.
  - **Checks never call the API:** `ClaudeClient` sits behind a protocol, and checks use canned answers.
- **The questions** (in one place, `ClaudeQuestions`, so wording and schemas are easy to tune):
  - Contents: the images (+ text), "transcribe every entry with its own page number; leave out summary lines", schema
    `[{number, title, page (as printed), level, unsure?}]`. The answer goes through the same page mapping and heading
    finding as stage 1.
  - Equation rules: the sample pages (images + text) and how Lookup will apply the rules, schema
    `{label: {regex, minXFraction, maxXFraction?, aloneOnLine}, reference: {regex}, idExample}`. Regexes are ICU
    (`NSRegularExpression`); group 1 is the id. The second request adds the failures (unresolved references, labels
    found twice or out of order) with their page text.
- **`ReferenceFinder`** (new file ReferenceFinder.swift; stage 3), Foundation only, pure (window-free check
  `reference-links`), so it carries over to the Linux app (Plans/linux.md). It works on each page's lines as text
  plus character boxes and gives every link: where it is (page, rect) and where it goes (page, point). The rules
  above, in one place (`ReferenceRules`), so stage 5's rules from Claude can replace the equation ones.
- **`ReferenceLinks`** (new file ReferenceLinks.swift): reading a book on a background queue from a throwaway
  `PDFDocument` of the file (reopened every 20 pages, as ⌘F's `PageText`; text through `page.string`, boxes from
  selection bounds, never `PDFSelection.string`), the store, the commands, and putting the links on the shown
  document's pages as **real link annotations** (`PDFAnnotation` of type link, a `PDFDestination`, no border), kept
  in a list so Remove Links takes away only Lookup's. Both halves of a split share the document, so they share the
  links. A link isn't added where the PDF has its own. Measured: an annotation on a page costs ~12 KB (2,500 links
  +30 MB) and ~75 µs to make, so only the pages in view (±1) carry them, following every move of any view of the
  document.
- **Store:** Application Support/<bundle id>/links.noindex/: `index.json` (an entry per book, found as bookmarks are,
  with the file's size and date and a fingerprint of its pages) and `<id>.json` per book (the links). An unreadable
  index is moved aside and nothing is deleted while it's there. `AppDelegate.fileMoved` moves the entry, as it does
  bookmarks'. Read only once some book has links (the index exists), after the first draw.
- **`EquationLinks`** (stage 5): Claude's rules in the `ReferenceRules` shape, stored per PDF, plus the
  comparison with the built-in rules.
- **Stores** (like `BookmarkStore` / `HighlightStore`: own files under Application Support/<bundle id>; an
  unreadable file is moved aside, never written over; PDFs found through `BookmarkMatching`; changes post
  `didChange`; read on first use, never at launch):
  - contents.json: per PDF, the entries (title, level, page index, heading top in page space, source line on its
    Contents page for stage 2), the Contents pages and how it was made (printed page / Claude).
  - equation-rules.json (stage 5): per PDF, Claude's rules and their check numbers. Stage 3's index itself is never
    saved: rebuilding it takes seconds.
- **`ContentsState`:** its root can be swapped between Lookup's tree and the PDF's own. Lookup's tree is made of
  in-memory `PDFOutline`s built from the store. Checked: a tree not attached to the document works, its objects stay
  identical between calls, and the PDF's own outline is untouched. A swap drops `builtIndex` and `expanded`, and the
  panel reloads if it's showing that state. Every `ContentsState` of that file follows the store's `didChange`.
  - Launch: `panel.show(tab.contents…)` runs as a window opens. A state starts with the PDF's own root, and the store
    is read in the panel's `loadState` (the zero-delay timer after the first draw). ⌘; and bookmark naming read it
    the first time they're used. ms to first window must not change.
- **Clickable Contents lines** (stage 2): `ReaderView` hit-tests the stored rects on the page under the pointer.
  - The press is taken in `mouseDown` before PDFKit's link handling, as note icons are, without PDFKit.
  - The pointer is set in `mouseMoved` / `cursorUpdate`.
  - `linkTarget(at:)` returns `.place`, so the link preview works.
  - The jump goes through `recordingJump`.
- **Commands** (`Commands`, a Contents and Links group; `MainMenu`, View ▸ Contents and Links): `makeContents`,
  `makeContentsWithClaude`, `useOwnContents` (enabled only while Lookup's is showing), `improveEquationsWithClaude`,
  `useOwnEquationRules`, and stage 3's `makeLinks` and `removeLinks`. The
  actions live on `ReaderWindowController` (tab actions, `isKey`) and act on the half
  you're in. One job at a time per PDF: choosing a command again while it runs does nothing, and closing the tab
  cancels it.
- **Settings and Help:**
  - `SettingsPage.claude` with the key field (secure; Keychain, not UserDefaults), what's sent and the cost.
  - A Help topic `{#claude settings=claude}` (help-content requires one per Settings page), and Help.md sentences for
    each command in "Table of contents".
  - A CLAUDE.md section. Claude drafts the text; the owner polishes it.

## Order of work (branch `contents-and-links`; one session per stage, each merged before the next)

1. **Stage 1, pure parts:** a window-free check `contents-builder` with made-up rows (OCR pieces, dot leaders, roman
   pages, wrapped titles, parts, split numbers, running heads, labels against offset) and a test book from
   `Checks/tools` (`make_toc_pdf.py`: front matter with roman labels, a printed Contents page, an offset). It also
   tests compatible-or-not on that book and on an image-only PDF (pages drawn as pictures, no text), whose commands
   must give the message without reading or sending anything.
2. **Stage 1, reading part,** plus a developer tool (not a check: the owner's books aren't in the repo) that runs the
   builder over ~/Drive/Research/02_Literature/Books (where the books are now) and compares it with the books' own tables of contents, as the prototype did. Aim: at
   least 94% on the same page, Weinberg and Arfken better, no crash anywhere.
3. **Stage 1, store, `ContentsState` swapping, commands, panel** (button, right-click items, the line under the list,
   the spinner) and the title banner. Then Help.md, checks (the window-free ones, the `contents` test app extended:
   build on the test book, the panel lists the entries, a jump lands on the heading, using the PDF's own and ⌘Z, two
   tabs of one PDF), rebuild, measure ms to first window and the footprint while building Frankel's 458 entries.
4. **Stage 2, clickable Contents lines,** with the full quiet suite (`ReaderView` mouse handling is shared code).
5. **Stage 3, Lookup's own links — built first (the owner, 2026-12-09):**
   1. `ReferenceFinder` with the window-free check `reference-links`: made-up lines for each rule and each guard
      (Sioyek's gap, alone on the line on the right, "(2.3a)", plain numbers only after "Eq.", captions and word
      matching, the List of Figures skipped, sections through numbered contents entries, citations only with an entry,
      "[0, 1]" in an equation, lists and ranges, the nearest target).
   2. Reading a book, and a developer tool (Checks/tools) over the owner's books, against each PDF's own links where
      it has them. Bar: Sakurai ≥ 95% of its 1,116 equation links, no crash on any book, the time and footprint of a
      pass on Schwartz.
   3. The store, Make Links / Remove Links, the annotations, reopening, renames; a test PDF from `Checks/tools` and a
      quiet test app `links` (make, the links are there and go to the right place, the preview, ⌘[ back, Remove,
      reopening brings them back, a rename keeps them). Help.md and CLAUDE.md, the full quiet suite (`ReaderView`,
      `AppDelegate`), rebuild, ms to first window unchanged.
   Second step: replacing the PDF's wrong links, the setting, guards 11 and 12.
6. **Stage 4, Claude for contents:** `ClaudeClient` and its fake, Settings ▸ Claude with the Keychain, Make Table of
   Contents with Claude, Ask Claude in a poor result's message. Checks with canned answers (Weinberg's 136 entries as
   a fixture). One real request by the owner, with their key, at the end.
7. **Stage 5, Claude's equation rules:** `EquationLinks` with a window-free check (rules applied to made-up pages; the
   comparison with the built-in rules), the second request on failures, equation-rules.json, the not-found banner's
   offer. The developer tool compares Claude's rules with the built-in ones on Sakurai, Weinberg QFT I and
   Nielsen–Chuang.

## Later, or not covered

- **References as plain links** (a plain click and hover preview without ⌘, like the PDF's own links): would need the
  whole book read when it opens, which "only when I ask" rules out unless a command turns it on per book.
- **The index's page numbers** as links, as `linkify_pdf.py` does.
- **From Sioyek, not planned:** author–year citations ("Smith et al. 2010", found by searching the whole text),
  abbreviations (⌘-click "QFT" to go to where "(QFT)" is defined), searching the web for a cited paper's title, and
  Sioyek's table of contents from numbered headings, which measured too much junk (see How Sioyek does it); stage 1
  reads the printed Contents page instead.
- **PDFs with no printed Contents page** (papers, notes, Landau Fluids, Griffiths QM, Le Bellac): headings found by
  their larger or bold type and numbering, or Claude given the first lines of each page.
- **Repairing the PDF's own table of contents in place** (a constant shift, junk titles replaced by the heading at the
  destination). Rebuilding from the printed Contents already covers Griffiths Particle Physics.
- **Editing entries** (rename, delete, point elsewhere). For now, rebuild instead.
- **Other models** than Claude, and showing what the requests have cost so far.

## Decided (2026-12-09)

- Choose once per book (Make Links, with Links / Table of contents in a sheet once stage 1 exists), then the links work
  like the PDF's own: no ⌘ to hold. Stored per book in Lookup's own folder, never in the PDF; what goes into a saved
  copy is for later (the owner wants to think more about saving).
- Lookup's links are built first, with all four kinds (sections through the PDF's own table of contents for now).
- A PDF's own link is kept when it checks out; one that fails is replaced per the setting (default Lookup's). That
  part is the second step; the first version only adds links where the PDF has none.
- Claude for equations: stays in the plan as stage 5, built last, only if Lookup misses on the owner's books.
