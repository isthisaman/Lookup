# Plan: LaTeX math in notes and bookmark names

Planned 2026-11-29, not built. Written with open-sourcing Lookup in mind: everyone should get typeset math without
installing anything. Choices marked (confirmed) are Claude's, and the owner may change them.

## The owner's choices

- **SwiftMath inside Lookup**, a copy in the repo (MIT; no dependencies; macOS 12+), pinned to a recent commit,
  with **only the Latin Modern Math font** (the classic LaTeX look).
- **A shortcuts setting**, like `\newcommand`, for missing commands and package commands (`\abs`, `\pdv`, …).
- **Fall back to an installed TeX** (TinyTeX, MacTeX, BasicTeX) for a formula SwiftMath can't read.
- **No downloading code** from inside the app (fonts could be an optional download later).
- **A Settings switch** to turn it all off.

## What you'll see

**Writing math.** In a note (a highlight's or a free note) or a bookmark's name, math goes between `$…$`
(in a line) or `$$…$$` (on its own, bigger); `\(…\)` and `\[…\]` work too. Everything else is ordinary text.
- `\$` is a dollar sign. A `$` counts only when it closes on the same note and the math doesn't start or end with a
  space (pandoc's rule), so "costs $5 and $10" stays text.
- While you type, the note box shows the source; a strip under it shows the note typeset, updating as you type
  (confirmed).

**Where it shows typeset.**
- The note shown when resting on a pencil or a note icon.
- The panel's Highlights rows (notes) and Bookmarks rows (names).
- Go ▸ Bookmarks: each name's math as a small picture in the menu item (confirmed).
- **As source** (plain text can't hold pictures, or the text is for other apps): ⌘; (confirmed; typeset results
  could come later), the title banner ("Bookmarked: …"), renaming a bookmark, Copy Highlights and Notes, and the
  saved files.

**When a formula can't be typeset** (an unsupported command, a typo): if a TeX is installed, that one formula is
typeset with it instead (a moment later the first time, then saved); otherwise its source shows as typed, in a
slightly dimmer colour, with the error as a tooltip. Nothing disappears.

**What works** (SwiftMath's own tables, checked 2026-11-29): fractions (`\frac`, `\dfrac`, `\cfrac`), roots,
sub/superscripts, Greek, `\nabla`, `\partial`, `\hbar`, `\infty`, operators with limits (`\sum`, `\int`, `\iint`,
`\oint`, `\lim`), `\left…\right` and `\big…`, matrices (`pmatrix`, `bmatrix`, `vmatrix`, `smallmatrix`, starred
ones), `cases`, `aligned`, `gather`, `split`, accents (`\hat`, `\vec`, `\dot`, `\ddot`, `\widehat`, `\widetilde`),
`\mathbf`, `\mathrm`, `\mathcal`, `\mathbb`, `\mathfrak`, `\mathscr`, `\boldsymbol`, `\operatorname`, `\overset`,
`\underset`, `\stackrel`, `\not`, `\bra`, `\ket`, `\braket`, `\underbrace`, `\overbrace`, `\boxed`, `\color`, `\binom`,
spacing (`\,` `\;` `\quad`), `\text{…}`.

**What doesn't** (and the way around it): `\middle` (`\mid`, `\big|`), `array` (a matrix), `\xrightarrow{a}`
(`\overset{a}{\rightarrow}`), `\cancel`, `\phantom`, `\tag` / `\label` / `\ref`, `\newcommand` / `\def` (the
shortcuts setting), `\mbox` / `\hbox` (`\text`), `\pmb` (`\boldsymbol`), `\oiint` (type `∯`), `\dddot`, `\mathop`,
`\genfrac`, `\sideset`, `\prescript`, `\slashed`, package commands (`\dv`, `\pdv`, `\abs`, `\norm`, `\expval`,
`\comm`: shortcuts). Anything not math (TikZ, tables). `\text{…}` covers Western European languages and some
Cyrillic. With a TeX installed, the fallback covers all of these except what that TeX lacks.

**Symbols SwiftMath has no command for:** type the character (Character Viewer, ⌃⌘Space): Latin Modern Math has
thousands of symbols, and SwiftMath draws any it has.

## Settings ▸ Math (a new page with its own Help topic (confirmed))

- **"Typeset LaTeX math ($…$) in notes and bookmark names"** (on by default). Off: source everywhere, and nothing
  of SwiftMath is ever loaded.
- **Shortcuts**: one per line, `\name{#1}{#2} = replacement` or `\name = replacement`:
  ```
  \abs{#1} = \left|#1\right|
  \norm{#1} = \left\|#1\right\|
  \pdv{#1}{#2} = \frac{\partial #1}{\partial #2}
  \dv{#1}{#2} = \frac{d #1}{d #2}
  \expval{#1} = \langle #1 \rangle
  \comm{#1}{#2} = [#1, #2]
  \oiint = ∯
  ```
  Pre-filled with these (confirmed); edit or clear them. A line that can't be read is marked and ignored. Shortcuts
  apply before SwiftMath and before the TeX fallback (so the fallback needn't have the `physics` package).
- **"Use an installed TeX for formulas Lookup can't typeset"** (on by default), with what was found ("TinyTeX in
  ~/Library/TinyTeX" / "None found: install BasicTeX, MacTeX or TinyTeX to use this"), a Choose… button for another
  `pdflatex`, and **extra packages** for it (e.g. `cancel, slashed`).

## How it's built

- **The copy of SwiftMath:** `Sources/SwiftMath/` as its own target in Package.swift, in Swift 5 language mode (its
  code isn't written for Swift 6's checks; Lookup stays in Swift 6), with its `LICENSE`, the commit it came from, and
  a short list of our changes (`Sources/SwiftMath/LOOKUP.md`). Our changes, kept small so updates are easy:
  - fonts load from Lookup's own Resources (`MTFont.fontBundle` and `BundleManager` use `Bundle.module` today:
    SwiftPM would put that bundle at the top of Lookup.app, which breaks signing);
  - whatever Lookup needs made public (e.g. a display's text colour).
- **Fonts:** `Resources/MathFonts/latinmodern-math.otf` + `.plist` (0.8 MB) and the GUST font licence; `build.sh` and
  `checks.sh` copy them into the app / test apps.
- **`MathText` (new, Lookup's side):**
  - `segments(of:)`: text and math pieces (`$…$` rules above), pure and window-free;
  - `Shortcuts`: parsing the setting and expanding commands with their `{…}` arguments (brace matching, at most 10
    rounds so a shortcut that uses itself can't loop forever), pure;
  - `image(of:size:color:style:)`: SwiftMath parses (`MTMathListBuilder`), typesets (`MTTypesetter`) and draws
    (`MTMathListDisplay.draw`) into a bitmap at the screen's scale, with width / ascent / descent for the baseline;
  - `attributed(_:font:color:)`: the whole string as an `NSAttributedString` with each formula as an
    `NSTextAttachment` (sized to its ascent and descent, so it sits on the text's baseline). Labels, the note shown
    on hover and the panel rows just take this string, so their layout code barely changes; row heights measure it.
  - A memory cache of drawn formulas (`NSCache`, keyed by formula, size, colour and style; limited in count and
    bytes).
- **The TeX fallback (`TeXRenderer`):** finds `pdflatex` (/Library/TeX/texbin, ~/Library/TinyTeX/bin/…, Homebrew,
  or the chosen one; apps don't see the shell's PATH), and for a formula runs it on a background queue in a temporary
  folder with `-no-shell-escape -interaction=nonstopmode -halt-on-error` and a 10 s limit: `standalone` class if
  installed, else `article` with the page trimmed to the ink. The one-formula PDF is cached on disk
  (Caches/<bundle id>/latex/<hash>.pdf) and drawn in the text colour (as a mask). When it's ready, whatever shows
  that formula updates.
- **Nothing at launch:** no SwiftMath, font or TeX lookup until a formula is first shown, and only when the setting
  is on. Measure: the app's size, the first formula's time (font loading), memory after drawing ~100 formulas.

## Order of work (branch `latex-math`)

1. **SwiftMath in the repo** as its own target (Swift 5 mode), Latin Modern only, the font-loading change;
   `build.sh` / `checks.sh` updated (checks compile it once per run and link every check with it). Measure the size.
2. **`MathText`:** segments, shortcuts, drawing, attributed strings, the cache; window-free check `math-text`
   (segment rules and escapes, shortcut parsing and expansion, the recursion limit, a formula drawing to a
   non-empty image, an unsupported command reporting an error).
3. **Where it shows:** the note on hover, the panel's Highlights and Bookmarks rows, Go ▸ Bookmarks; the note box's
   preview strip.
4. **The TeX fallback**, with its settings; checked only when a TeX is found (else SKIP), quietly.
5. **Settings ▸ Math, Help topic** (placeholder wording for the owner), **CLAUDE.md**.
6. **Checks:** a quiet test app `math` (attachments in the rows and the shown note, row heights, source while
   editing, the switch off, the fallback when available); the full quiet suite (shared code: `ReaderView`,
   Preferences, the panel); measure size, launch and memory; rebuild; offer to relaunch. Report the size before
   committing.

## Later

- Typeset math in ⌘; results.
- Optional download of SwiftMath's other math fonts (7 MB; fonts are data, so safe to download).
- Math in highlighted text itself is out of scope: it's the PDF's own text.
