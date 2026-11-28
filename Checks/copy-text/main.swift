import AppKit
import PDFKit

// Window-free checks for clean copying: lines (text + where they are) joined into paragraphs, hyphens at line ends,
// ligatures, spaces.
let launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

typealias Line = CleanText.Line
/// A line of 10pt text at the left margin (x 72) and `row` lines down from y 700, ending at `right`.
func line(_ text: String, row: CGFloat, x: CGFloat = 72, right: CGFloat = 520, page: Int = 0, extra: CGFloat = 0) -> Line {
    Line(text: text, frame: CGRect(x: x, y: 700 - row * 12 - extra, width: right - x, height: 10), page: page)
}
let words: Set<String> = ["system", "hydrodynamic", "fireball", "velocity"]   // a small dictionary, for checks that mustn't depend on macOS's
func dictionary(_ word: String) -> Bool { words.contains(word.lowercased()) }
func clean(_ lines: [Line]) -> String { CleanText.paragraphs(lines, isWord: dictionary) }

check("lines of a paragraph are joined with spaces",
      clean([line("The relativistic", row: 0), line("theory at large", row: 1), line("distance.", row: 2)])
      == "The relativistic theory at large distance.")
check("a word split at a line's end is mended", clean([line("the sys-", row: 0), line("tem works", row: 1)]) == "the system works")
check("…but a real hyphen stays (no such word without it)",
      clean([line("is well-", row: 0), line("known here", row: 1)]) == "is well-known here")
check("…and before a capital, it stays", clean([line("the Navier-", row: 0), line("Stokes flow", row: 1)]) == "the Navier-Stokes flow")
check("a soft hyphen at a line's end goes", clean([line("hydro\u{00AD}", row: 0), line("dynamic", row: 1)]) == "hydrodynamic")
check("a dash on its own keeps its spaces", clean([line("this -", row: 0), line("that", row: 1)]) == "this - that")
check("a number range split at the end: joined as is", clean([line("pages 10-", row: 0), line("12 show", row: 1)]) == "pages 10-12 show")

check("a new paragraph where the next line is indented",
      clean([line("ends here.", row: 0), line("A new one", row: 1, x: 87), line("goes on.", row: 2)]) == "ends here.\n\nA new one goes on.")
check("…and where a short line ends a sentence",
      clean([line("a full line of text here", row: 0), line("short end.", row: 1, right: 200), line("Next paragraph", row: 2)])
      == "a full line of text here short end.\n\nNext paragraph")
check("…but a short line without a full stop runs on",
      clean([line("a full line of text here", row: 0), line("The relativistic hy-", row: 1, right: 200), line("drodynamic", row: 2)])
      == "a full line of text here The relativistic hydrodynamic")
check("…and where there's extra space (after a heading)",
      clean([line("3.1 Transport", row: 0), line("One look at", row: 1, extra: 14), line("the equations", row: 2, extra: 14)])
      == "3.1 Transport\n\nOne look at the equations")
check("a centred equation isn't an indent", clean([line("as follows", row: 0), line("x = y", row: 1, x: 250, right: 330), line("where", row: 2)])
      == "as follows x = y where")
check("the next column (back up the page) runs on",
      clean([line("end of the left", row: 0), Line(text: "column goes on", frame: CGRect(x: 320, y: 700, width: 200, height: 10), page: 0)])
      == "end of the left column goes on")
check("a paragraph runs on over a page break", clean([line("the fire-", row: 40), line("ball created", row: 0, page: 1)]) == "the fireball created")

check("ligatures become letters", CleanText.tidy("\u{FB01}nite \u{FB02}ow e\u{FB03}cient") == "finite flow efficient")
check("spaces: none at the ends, one between words", CleanText.tidy("  two   words \t here  \n") == "two words here")
check("nothing selected: nothing", clean([]) == "" && clean([line("   ", row: 0)]) == "")

// With macOS's spelling dictionary, as Copy uses it.
MainActor.assumeIsolated {
    check("the dictionary knows “system” and “hydrodynamic”", CleanText.isWord("system") && CleanText.isWord("hydrodynamic"))
    check("…but not “wellknown” (so “well-known” keeps its hyphen)", !CleanText.isWord("wellknown"))
    check("with it: velocity mended, well-known kept",
          CleanText.paragraphs([line("the local veloc-", row: 0), line("ity is well-", row: 1), line("known.", row: 2)],
                               isWord: CleanText.isWord) == "the local velocity is well-known.")
}

exit(failures == 0 ? 0 : 1)
