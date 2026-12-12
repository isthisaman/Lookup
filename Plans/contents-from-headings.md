# Plan: a table of contents from the headings (PDFs without a printed Contents page)

Written 2026-12-11, after a prototype measured on the owner's library. Follows stage 1 of
Plans/contents-and-equation-links.md (a table of contents read from the printed Contents page), which this extends:
when a PDF has no printed Contents page, Lookup finds its headings on the pages themselves.

**Built 2026-12-11** (branch `contents-from-headings`): HeadingFinder.swift, the fallback in ContentsReading, the
messages, checks and Help; the rules as built and the measurements are in CLAUDE.md ("From the headings"). Against the
prototype's table below: Bruus 211/230, Zwiebach 221/232, Tong Fluid 103/105, Willsher 64/66, Gromov's thesis ~137/147,
PRX Quantum 21/23, Bauman 55/68, Peskin 136/277; Landau §1–§141 but one, all chapters, no title-page junk.

## Who it's for (survey of the owner's 112 PDFs, 2026-12-11)

- **Books:** only Landau–Lifshitz Fluid Mechanics (OCR'd, no table at all) has neither a usable table of contents of
  its own nor a printed Contents page. Le Bellac (16 entries named "CBO9780511721700.003"…) has a printed Contents,
  but as pictures (file pages 7–10 have no text): its code-named table counts as none (question 2), so it gets the
  headings (the prototype: 89, on their pages; chapters 1 and 4's titles missed). Reading the picture with Vision was
  planned and dropped (the owner, 2026-12-11: one book, and this feature doesn't do OCR); stage 4 (Claude) reads it as
  an image, from the page in view. Coleman, Pathria and Kleppner's solutions have their own tables
  (386, 236, 265 entries).
- **Papers, notes and theses:** the main audience. In Books/00_Misc/Research Papers and Masters thesis (42 PDFs), about
  20 text PDFs have no table of contents (Abanov–Gromov, Deser–Jackiw, Nguyen–Gromov, Euler current limit, the de Sitter
  papers, PhysRevD 106 065004, Falkowski, Catterall, Ojima…), and about 15 have one Lookup can be measured against.
- **Nothing to find:** letters without sections (Wen–Zee, Hoyos–Son, Rao: PRL / Physics Letters) and PDFs that are
  pictures (BD, UdW, contour, pion decay, the handwritten notes). Scans stay "not compatible", as in stage 1.

## What the owner will see

- The same commands as stage 1: View ▸ Contents and Links ▸ Make Table of Contents, the sheet's "Table of contents"
  checkbox, the panel's button. When no printed Contents page is found, Lookup looks for the headings instead (my
  pick; see question 1). The banner says which: "Made a table of contents from the headings of “…” (no Contents page
  found)"; the note under the list says "Lookup made this from the headings". A PDF with no headings: "Found no headings
  in “…”".
- The entries behave like stage 1's: in the panel, ⌘;, bookmark names, Copy Highlights and Notes; "Section 3.2"
  references become links once numbered headings exist (papers without a table of contents get section links for the
  first time). Use the PDF's Own / Remove Table of Contents work the same.
- Only on request, never on opening a PDF.

## How headings are found (the prototype's rules, to be refined while building)

Every page is read (a helper process, a throwaway document reopened every 20 pages, as stage 1 does). Each line comes
with its text, its place, its main type size and whether it's bold (`PDFSelection.attributedString`; PDFKit names many
papers' fonts "Helvetica", so bold is often unknown and size, numbering and spacing carry the weight). Pieces on one
baseline are joined only when close (two columns stay apart).

1. **Numbered headings:** a line starting with a heading number — "3", "3.2", "3.2.1", "§3", "Chapter 3", "Part II",
   "Appendix A", "I." / "IV." (papers' sections), "A." (their subsections) — followed by a title starting with a
   capital, and set apart from the text: larger than the page's usual size, or bold when the page's text isn't, or a
   short line with space above it (measured within its column), or a word such as "Chapter".
2. **The numbers must follow each other:** the longest chain where each heading can come after the one before ("2.3" →
   "2.4", "2.3.1", "3" or "3.1"; a letter subsection belongs to the roman section before it; one number may be skipped).
   Numbered lines outside the chain (problem numbers, list items, numbers inside the text) are dropped.
3. **Unnumbered headings:** a line of words, not a formula (mostly letters, a word of 3+ letters), that is much larger
   than the text (×1.35: chapter titles such as Landau's "IDEAL FLUIDS") or in capitals with space above ("DEFINING AN
   S-MATRIX", "ACKNOWLEDGMENTS", "REFERENCES"). A title's second line joins it.
4. **Never:** the top 7% of a page (running heads), a page's first or last line when it ends or starts with the page's
   own number, a Contents or index page (half its lines end in page numbers), a number seen before (only its first
   heading counts: running heads repeat it), long lines ending like sentences.
5. **Levels** from the numbers ("3" > "3.2" > "3.2.1"; roman > letter); unnumbered large titles above the numbered
   ones they precede; unnumbered capitals at the level of the sections around them.
6. **Where it goes:** the heading line's top, as stage 1 places entries.

## Measured (prototype, 2026-12-11)

Against PDFs whose own table of contents is good (an entry counts when a heading with its title is found on its page;
the misses are mostly unnumbered entries such as "Cover", "Problems", "Preface"):

| PDF | Own entries | Found on their page | Found, not in the own table |
|---|---|---|---|
| Bruus–Flensberg | 230 | 166 | 5 |
| Zwiebach | 232 | 166 | 7 |
| Schwartz | 269 | 202 | 260 (its subsections "2.1.1 Rotations"…, which the own table leaves out) |
| Peskin | 277 | 111 | 14 |
| Tong, Fluid Mechanics | 105 | 73 | 1 |
| Gromov's thesis | 147 | 102 | 9 |
| Willsher | 66 | 46 | 6 |
| Thesis.pdf | 28 | 24 | 1 |
| Bauman, cosmological correlators | 68 | 37 | 0 |
| in-out formalism | 20 | 13 | 3 |
| PRX Quantum 6, 010344 (two columns, "I." / "A.") | 23 | 7 | 5 |
| de Sitter S-matrix (unnumbered capitals) | 11 | 6 | 0 |

- Landau Fluid Mechanics (OCR'd, no table): §1–§35 found in order with their titles, and the chapter titles ("IDEAL
  FLUIDS", "VISCOUS FLUIDS", "TURBULENCE"); still to clean up: the title page's capitals ("PERGAMON PRESS"), §2 missed
  (OCR read "Euler" as "£uler").
- Time: 7–8 s for Landau's 547 pages and Schwartz's 863; peak 140 MB in the reading process (outside Lookup).
- Weak so far: two-column papers' subsections (PRX Quantum missed "III. EXAMPLES" and its subsections) and Peskin's
  sections; both get looked at while building.

## How it's built

- **`HeadingFinder`** (pure, Foundation only, like `ReferenceFinder`): takes each page's lines (text, rect, size, bold,
  page box, label) and gives the headings with levels; every number in one `HeadingRules` enum.
- **`ContentsReading.read`**: when no Contents page is found, reads the headings instead (`HeadingReading`, the lines
  with their type from the attributed string, every page), giving a `MadeEntry` list like the printed Contents' — so
  merging with the PDF's own table (question 2), saving (`SavedContents`, marked as made from headings), the panel and
  section links need no new code.
- **In the helper** (`ContentsHelper`), already restarted without a page PDFKit stops on.
- **Checks:** `contents-builder` (window-free) grows heading cases from made-up lines (sizes, bold, two columns,
  running heads, sequences, formulas, capitals); a test PDF `contents-headings.pdf` from `tools/make_contents_pdf.py`
  (a one-column part with numbered sections, running heads and a Contents-less start; a two-column part with "I." /
  "A." sections and unnumbered capitals) for the `madecontents` test app. A developer tool, `contents-report`, gets a
  `--headings` mode that prints the table above for any PDFs.

## Possible bugs and where they're handled

1. Running heads repeating section titles → top 7%, first appearance only (Zwiebach went 74 → 166 with it).
2. Two columns glued into one line → pieces joined only when close; spacing measured within the column.
3. Problem numbers, list items, theorem numbers as headings → the chain of numbers; a title must start with a capital.
4. Formulas in large type (OCR'd books) → unnumbered headings must be mostly letters and words.
5. Title pages and publishers' lines in capitals → nothing before the first heading of the body unless it's large
   (to measure); see question 3.
6. A paper's title → not an entry (question 4).
7. Fonts PDFKit can't name (bold unknown) → size, numbering and space carry it.
8. PDFKit crashing on a page's selections (Shankar QFT p310) → the helper skips the page.
9. A book with a printed Contents page Lookup can't read → falls through to headings; may differ from the printed one.

## Order of work (one branch)

1. `HeadingFinder` + its window-free checks, tuned on the owner's PDFs with the report tool until the table above is
   at least as good and Landau's front matter is gone.
2. Reading the lines with their type in `ContentsReading`, the fallback, the messages.
3. The test PDF and the `madecontents` checks; Help (a line under "A table of contents from the printed Contents").
4. Measure time and memory on the owner's books; run the targeted checks.

## Questions for the owner (answered 2026-12-11: "Yes, my picks" — all four as marked)

1. When there's no printed Contents page, should **Make Table of Contents** fall back to the headings by itself
   *(my pick)*, or should it be a separate command ("Make Table of Contents from Headings")?
2. A PDF with its own table of contents but no printed Contents page (Coleman, Pathria, Kleppner's solutions, papers
   with bookmarks): **leave it alone** *(my pick, changed 2026-12-11)*, or merge the headings into its own as stage 1
   does (keep its right entries, move the ones whose page doesn't show their title, add missing headings)? Measured
   with the prototype, merging would add: Coleman 45 entries, all junk (its Contents pages read as headings); Pathria
   15, all junk (title page, problem text, "ALGORITHM"); Kleppner's solutions 48, mostly problem titles its table
   leaves out on purpose; Gromov's thesis 9, about 1 real; Willsher 6, maybe 2 real. Cleaning up title and Contents
   pages would remove some of that junk, but the gain stays one to three entries, and moving entries of a good table on
   the strength of headings found ~70% of the time could make right entries wrong. A table whose titles are all junk
   (`isJunkTitle`) counts as none. (Schwartz, given before as an example, has a printed Contents page, so its
   headings are never read.)
3. Unnumbered minor headings ("Problems", "References", "Acknowledgements", Landau's "PROBLEMS" after each section):
   include them *(my pick: yes, under their section)*, or numbered headings and big titles only?
4. A paper's title as the first entry: *(my pick: no)* — the entries start at its first section.
