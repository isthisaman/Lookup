import AppKit
import SwiftMath
@testable import Lookup

// Window-free checks for LaTeX math in notes: where math starts and ends ($…$ rules, escapes), shortcuts (reading,
// expanding, arguments, a shortcut that uses itself), SwiftMath typesetting a formula (and refusing one it can't
// read), and the TeX fallback's pieces (finding pdflatex, the file it typesets, reading its measurements). With a TeX
// installed, it also typesets a formula SwiftMath can't (\cancel) through it.
launchStart = CFAbsoluteTimeGetCurrent()

var failures = 0, passes = 0
@MainActor func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok { passes += 1 } else { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

// MARK: Where math is

let s = MathText.segments(of:)
check("inline math between text", s("Check $\\nabla\\cdot u=0$ now") == [.text("Check "), .math("\\nabla\\cdot u=0", display: false), .text(" now")])
check("prices stay text", s("costs $5 and $10") == [.text("costs $5 and $10")], "\(s("costs $5 and $10"))")
check("\\$ is a dollar sign", s("pay \\$5 now") == [.text("pay $5 now")])
check("$$…$$ is display math", s("so $$\\sum_i x_i$$ then") == [.text("so "), .math("\\sum_i x_i", display: true), .text(" then")])
check("\\(…\\) and \\[…\\]", s("\\(a^2\\) and \\[b\\]") == [.math("a^2", display: false), .text(" and "), .math("b", display: true)])
check("an unclosed $ is text", s("only $x here") == [.text("only $x here")])
check("a space after the opening $ isn't math", s("a $ x$ b") == [.text("a $ x$ b")])
check("nor before the closing one", s("a $x $ b") == [.text("a $x $ b")])
check("a closing $ before a digit isn't one", s("$x$5") == [.text("$x$5")])
check("prices before real math stay text, and the math is still found (pandoc: only the next $ can close)",
      s("costs $5 and $10, and $x^2$") == [.text("costs $5 and $10, and "), .math("x^2", display: false)],
      "\(s("costs $5 and $10, and $x^2$"))")
check("no blank line inside", s("$a\n\nb$") == [.text("$a\n\nb$")])
check("an escaped $ inside math stays in it", s("$a\\$b$") == [.math("a\\$b", display: false)])
check("two formulas", s("$a$ and $b$") == [.math("a", display: false), .text(" and "), .math("b", display: false)])
check("source puts the delimiters back", MathText.source(of: s("x $a$ y $$b$$")) == "x $a$ y $$b$$")
check("no math: hasMath false", !MathText.hasMath("just text, $5") && MathText.hasMath("see $x$"))

// MARK: Shortcuts

let defaults = MathShortcuts(text: MathShortcuts.defaultText)
check("the pre-filled shortcuts read cleanly", defaults.definitions.count == 7 && defaults.badLines.isEmpty,
      "\(defaults.definitions.keys.sorted()) bad \(defaults.badLines)")
check("\\abs{x}", defaults.expand("\\abs{x}") == "\\left|x\\right|", defaults.expand("\\abs{x}"))
check("two arguments", defaults.expand("\\pdv{f}{x}") == "\\frac{\\partial f}{\\partial x}")
check("nested, and arguments with braces", defaults.expand("\\abs{\\pdv{\\frac{a}{b}}{t}}")
      == "\\left|\\frac{\\partial \\frac{a}{b}}{\\partial t}\\right|", defaults.expand("\\abs{\\pdv{\\frac{a}{b}}{t}}"))
check("a symbol shortcut", defaults.expand("\\oiint_S") == "∯_S")
check("missing arguments: left alone", defaults.expand("\\pdv{f}") == "\\pdv{f}")
check("a longer command isn't a shortcut", defaults.expand("\\absolute") == "\\absolute")
check("ordinary commands untouched", defaults.expand("\\frac{a}{b}+\\alpha") == "\\frac{a}{b}+\\alpha")
let odd = MathShortcuts(text: "% my shortcuts\n\n\\R = \\mathbb{R}\nabs = |x|\n\\bad{#2} = x\n\\loop = \\loop x")
check("comments and blank lines skipped, bad lines found", odd.definitions.count == 2 && odd.badLines == [4, 5], "\(odd.badLines)")
check("a shortcut that uses itself stops", odd.expand("\\loop").count < 100)
check("a symbol shortcut before letters keeps them apart", odd.expand("\\R x") == "\\mathbb{R} x")

// MARK: SwiftMath

LookupMath.fontsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../Resources/MathFonts").standardized
check("the math font is found", LookupMath.fontsAvailable, LookupMath.fontsDirectory?.path ?? "")
let start = CFAbsoluteTimeGetCurrent()
switch LookupMath.render("\\frac{\\partial \\rho}{\\partial t} + \\nabla\\cdot(\\rho\\mathbf{u}) = 0", fontSize: 14,
                         color: CGColor(gray: 1, alpha: 1), display: false, scale: 2) {
case .success(let typeset):
    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
    check("SwiftMath typesets a formula", typeset.width > 50 && typeset.ascent > 5 && typeset.descent > 1
          && typeset.image.width == Int(ceil(typeset.width * 2)), "\(typeset.width)×\(typeset.ascent)+\(typeset.descent) in \(Int(ms)) ms")
    print("INFO  first formula (font loading included): \(Int(ms)) ms")
case .failure(let failure):
    check("SwiftMath typesets a formula", false, "\(failure)")
}
let endsInDisplay = MathText.attributed("see $$x^2 + y^2$$\n", font: .systemFont(ofSize: 13), color: .white).string
check("a note ending in display math and a line break: no blank line after it", !endsInDisplay.hasSuffix("\n"),
      endsInDisplay.debugDescription)
let again = CFAbsoluteTimeGetCurrent()
_ = LookupMath.render("\\sum_{n=1}^{\\infty} \\frac{1}{n^2} = \\frac{\\pi^2}{6}", fontSize: 14, color: CGColor(gray: 1, alpha: 1), display: true, scale: 2)
print("INFO  a second formula: \(Int((CFAbsoluteTimeGetCurrent() - again) * 1000)) ms")
if case .success(let text) = LookupMath.render("\\sum_{i=1}^n", fontSize: 14, color: CGColor(gray: 1, alpha: 1), display: false, scale: 2),
   case .success(let shown) = LookupMath.render("\\sum_{i=1}^n", fontSize: 14, color: CGColor(gray: 1, alpha: 1), display: true, scale: 2) {
    check("display math is taller (limits above and below)", shown.ascent + shown.descent > text.ascent + text.descent,
          "display \(shown.width)×\(shown.ascent + shown.descent), text \(text.width)×\(text.ascent + text.descent)")
}
if case .failure(.unreadable(let why)) = LookupMath.render("\\left( a \\middle| b \\right)", fontSize: 14,
                                                           color: CGColor(gray: 1, alpha: 1), display: false, scale: 2) {
    check("a command SwiftMath lacks is refused, with why", !why.isEmpty, why)
} else {
    check("a command SwiftMath lacks is refused, with why", false)
}

// MARK: The TeX fallback

check("pdflatex: the chosen one first", TeXFallback.find(chosen: "/x/pdflatex", home: "/h", exists: { $0 == "/x/pdflatex" }) == "/x/pdflatex")
check("…a chosen one that's gone finds none", TeXFallback.find(chosen: "/x/pdflatex", home: "/h", exists: { _ in true }) == "/x/pdflatex"
      && TeXFallback.find(chosen: "/gone", home: "/h", exists: { $0 != "/gone" }) == nil)
check("…else the first usual place that has one", TeXFallback.find(chosen: nil, home: "/h",
      exists: { $0 == "/h/Library/TinyTeX/bin/universal-darwin/pdflatex" }) == "/h/Library/TinyTeX/bin/universal-darwin/pdflatex")
check("extra packages: names only", TeXFallback.packages("cancel, slashed physics;\\input{x}") == ["cancel", "slashed", "physics"],
      "\(TeXFallback.packages("cancel, slashed physics;\\input{x}"))")
let tex = TeXFallback.document("\\cancel{x}", display: true, packages: ["cancel"])
check("the TeX file: amsmath, the packages, display style, the box measured", tex.contains("\\usepackage{amsmath,amssymb}")
      && tex.contains("\\usepackage{cancel}") && tex.contains("\\displaystyle \\cancel{x}") && tex.contains("LOOKUPBOX"))
check("measurements read from the log", TeXFallback.measured(fromLog: "This is pdfTeX\nLOOKUPBOX:12.5pt:7.0pt:2.25pt\n)")
      .map { $0.width == 12.5 && $0.height == 7 && $0.depth == 2.25 } == true)
check("keys differ by formula, style and packages", TeXFallback.key("x", display: false, packages: [])
      != TeXFallback.key("x", display: true, packages: []) && TeXFallback.key("x", display: false, packages: ["a"])
      != TeXFallback.key("x", display: false, packages: []))

if let found = TeXFallback.find(chosen: nil, home: NSHomeDirectory(), exists: { FileManager.default.isExecutableFile(atPath: $0) }) {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("lookup-math-check-\(UUID().uuidString)")
    let began = CFAbsoluteTimeGetCurrent()
    let ok = TeXFallback.typeset("\\left( \\frac{a}{b} \\middle| c \\right)", display: false, packages: [],
                                 with: URL(fileURLWithPath: found), into: out, key: "test")
    let ms = Int((CFAbsoluteTimeGetCurrent() - began) * 1000)
    let measured = (try? Data(contentsOf: out.appendingPathComponent("test.json"))).flatMap { try? JSONDecoder().decode(TeXFallback.Measured.self, from: $0) }
    check("TeX typesets what SwiftMath can't (\\middle)", ok && measured.map { $0.width > 10 && $0.depth > 0 } == true,
          "\(found) in \(ms) ms")
    if let measured {
        let picture = TeXFallback.draw(pdf: out.appendingPathComponent("test.pdf"), measured: measured, size: 14,
                                       color: .white, scale: 2)
        check("…drawn in the text's colour, on its baseline", picture.map { $0.image.size.width > 10 && $0.descent > 0 && $0.ascent > $0.descent } == true)
    }
    let missing = TeXFallback.typeset("x", display: false, packages: ["no-such-package-here"], with: URL(fileURLWithPath: found),
                                      into: out, key: "missing")
    check("a package TeX doesn't have fails cleanly (the formula shows as typed)", !missing
          && !FileManager.default.fileExists(atPath: out.appendingPathComponent("missing.pdf").path))
    let loopStart = CFAbsoluteTimeGetCurrent()
    let looping = TeXFallback.typeset("\\def\\x{\\x}\\x", display: false, packages: [], with: URL(fileURLWithPath: found),
                                      into: out, key: "loop")
    let loopSeconds = CFAbsoluteTimeGetCurrent() - loopStart
    check("a formula that never ends is stopped after 10 s", !looping && loopSeconds < 14, String(format: "%.1f s", loopSeconds))
    try? FileManager.default.removeItem(at: out)
    print("INFO  pdflatex for one formula: \(ms) ms")
} else {
    print("INFO  no TeX installed: the fallback's real run is skipped")
}

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
