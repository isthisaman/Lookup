# SwiftMath in Lookup

A copy of [SwiftMath](https://github.com/mgriebling/SwiftMath) (MIT licence: `LICENSE` here), used to typeset LaTeX
math in notes and bookmark names. Its own target (Package.swift), in Swift 5 language mode: its code predates Swift
6's checks; Lookup itself stays in Swift 6.

- **Taken from:** commit `dc079d84dfdc2f782a124c1506d025ed15967f4e` (2026-11-25), `Sources/SwiftMath/`.
- **Fonts:** only Latin Modern Math, in `Resources/MathFonts/` (with its GUST font licence), copied into the app by
  `build.sh` and into test apps by `checks.sh`. The other 11 fonts of `mathFonts.bundle` aren't included.

## Lookup's changes (search for `LOOKUP:`)

- `MathRender/MTFont.swift` (`fontBundle`) and `MathBundle/MathFont.swift` (`registerCGFont`, `registerMathTable`):
  the fonts come from `LookupMath.fontsBundle` instead of SwiftPM's `Bundle.module` (that bundle would sit at the top
  of Lookup.app, which breaks signing).
- `MathRender/MTTypesetter.swift` (`makeLargeOp`): with TeX's layout conventions (which Lookup uses, so inline math
  stays near the text's height), an operator such as `\sum` or `\oint` keeps its text-size glyph in inline math, as
  in TeX; SwiftMath's own code took the display-size variant there too.
- `LookupMath.swift` (new): where the fonts are, and `render(_:fontSize:color:display:scale:)`, a formula typeset into
  a `CGImage` with its width, ascent and descent (SwiftMath's typesetter is internal to its module).

## Updating

Copy a newer `Sources/SwiftMath/` over this folder (without `mathFonts.bundle`), redo the font-loading and large-operator changes,
keep `LookupMath.swift`, `LICENSE` and this file, update the commit above, and run the math checks.
