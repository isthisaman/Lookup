# Plan: tables of contents and equation links

Planned 2026-11-29, not built. The owner asked for this because many books have no table of contents, and in some
the entries or links go to the wrong place. Their `linkify_pdf.py` (repo root) does it for Sakurai with settings typed
in by hand (an 18-page offset, page ranges, the equation format) and writes a new PDF. This plan does it inside
Lookup for any book: by Lookup alone where that's reliable, and with Claude's help where it isn't. Choices marked
*(my pick)* are Claude's, and the owner may change them.

## The owner's choices

- **Only when I ask.** Lookup never builds, checks or sends anything on its own. A command does it.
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

### Stage 3: asking Claude for the table of contents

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

### Stage 4: equation links (with Claude)

- **View ▸ Contents and Links ▸ Link Equations with Claude.** Lookup picks ~4 sample pages spread through the book
  (those with the most equation-number-like text near the margins) and sends them, as images and text. Claude returns
  rules. Lookup applies them to every page itself, then checks them.
- **Checks:** equation numbers in order, how many were found twice, and the share of references that lead to a found
  equation. If the check is poor (under 85% resolved, or many out of order), Lookup sends Claude the failures once more
  for better rules (a second request). If it's still poor, it keeps what checks out and says so.
- **The result:** "Linked 1,274 equation references (95%) to 2,446 equations." References in the text then work as
  links: the pointing hand, the link preview (which shows the equation), a click goes there, ⌘[ comes back. Nothing
  is drawn on the page *(my pick)*. **Remove Equation Links** takes them away (⌘Z brings them back).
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
- **`ClaudeClient`** (new file Claude.swift; stage 3):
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
- **`EquationLinks`** (new file EquationLinks.swift; stage 4), pure apart from reading pages:
  - Tokens of each page's `page.string`. A label is a whole token matching the label regex, at the given position
    (selection bounds; `aloneOnLine`: no other token on its line), first occurrence wins. A reference is a regex match
    in the text that isn't a label. It resolves to the label with its id (or id + "a").
  - The checks above, as numbers shown in the result.
  - Read through a throwaway copy as `ContentsBuilder` does: ~600 pages in a few seconds, in the background.
- **Stores** (like `BookmarkStore` / `HighlightStore`: own files under Application Support/<bundle id>; an
  unreadable file is moved aside, never written over; PDFs found through `BookmarkMatching`; changes post
  `didChange`; read on first use, never at launch):
  - contents.json: per PDF, the entries (title, level, page index, heading top in page space, source line on its
    Contents page for stage 2), the Contents pages and how it was made (printed page / Claude).
  - links.json: per PDF, the rules, and the labels (id, page, rect) and references (page, rect, id) found. ~200 KB for
    Sakurai. Kept so links show at once when the PDF opens again.
- **`ContentsState`:** its root can be swapped between Lookup's tree and the PDF's own. Lookup's tree is made of
  in-memory `PDFOutline`s built from the store. Checked: a tree not attached to the document works, its objects stay
  identical between calls, and the PDF's own outline is untouched. A swap drops `builtIndex` and `expanded`, and the
  panel reloads if it's showing that state. Every `ContentsState` of that file follows the store's `didChange`.
  - Launch: `panel.show(tab.contents…)` runs as a window opens. A state starts with the PDF's own root, and the store
    is read in the panel's `loadState` (the zero-delay timer after the first draw). ⌘; and bookmark naming read it
    the first time they're used. ms to first window must not change.
- **Clickable lines and references** (stages 2 and 4): `ReaderView` hit-tests the stored rects on the page under the
  pointer (Contents lines, equation references).
  - The press is taken in `mouseDown` before PDFKit's link handling, as note icons are, without PDFKit.
  - The pointer is set in `mouseMoved` / `cursorUpdate`.
  - `linkTarget(at:)` returns `.place`, so the link preview works.
  - The jump goes through `recordingJump`.
- **Commands** (`Commands`, a Contents and Links group; `MainMenu`, View ▸ Contents and Links): `makeContents`,
  `makeContentsWithClaude`, `useOwnContents` (enabled only while Lookup's is showing), `linkEquationsWithClaude`,
  `removeEquationLinks`. The actions live on `ReaderWindowController` (tab actions, `isKey`) and act on the half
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
   builder over ~/Drive/Books and compares it with the books' own tables of contents, as the prototype did. Aim: at
   least 94% on the same page, Weinberg and Arfken better, no crash anywhere.
3. **Stage 1, store, `ContentsState` swapping, commands, panel** (button, right-click items, the line under the list,
   the spinner) and the title banner. Then Help.md, checks (the window-free ones, the `contents` test app extended:
   build on the test book, the panel lists the entries, a jump lands on the heading, using the PDF's own and ⌘Z, two
   tabs of one PDF), rebuild, measure ms to first window and the footprint while building Frankel's 458 entries.
4. **Stage 2, clickable Contents lines,** with the full quiet suite (`ReaderView` mouse handling is shared code).
5. **Stage 3, Claude:** `ClaudeClient` and its fake, Settings ▸ Claude with the Keychain, Make Table of Contents with
   Claude, Ask Claude in a poor result's message. Checks with canned answers (Weinberg's 136 entries as a fixture). One
   real request by the owner, with their key, at the end.
6. **Stage 4, equation links:** `EquationLinks` with a window-free check (rules applied to made-up pages; the checks'
   numbers), the second request on failures, links.json, clickable references, Remove Equation Links. The developer
   tool compares against `linkify_pdf.py`'s rules on Sakurai (2,458 numbers, 95% resolved) as the bar.

## Later, or not covered

- **More kinds of references** in the same rule format: "Sec. 2.1" / "Chapter 3" (to Lookup's contents entries),
  "Fig. 3.2" / "Table 1" (to their captions), "Exercise 4.5", and the index's page numbers, as `linkify_pdf.py` does.
- **Equations numbered per chapter** ("(12)" meaning equation 12 of this chapter): the rule format needs an id scope.
- **PDFs with no printed Contents page** (papers, notes, Landau Fluids, Griffiths QM, Le Bellac): headings found by
  their larger or bold type and numbering, or Claude given the first lines of each page.
- **Repairing the PDF's own table of contents in place** (a constant shift, junk titles replaced by the heading at the
  destination). Rebuilding from the printed Contents already covers Griffiths Particle Physics.
- **Editing entries** (rename, delete, point elsewhere). For now, rebuild instead.
- **Other models** than Claude, and showing what the requests have cost so far.
