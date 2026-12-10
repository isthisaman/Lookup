import AppKit
import PDFKit
@testable import Lookup

// Window-free checks for clean copying: lines (text + where they are) joined into paragraphs, hyphens at line ends,
// ligatures, spaces; double spacing, hanging lines of lists and references, closing quotes and footnote marks, Chinese /
// Japanese / Thai, right-to-left text, a turned page (through PDFKit), and a whole book's worth of lines; and the prose
// those fixes must leave alone (dialogue, block quotes, numbered headings, title pages, a paragraph's last line before an
// indented block, spaced lists); and a line with no size on its page.
launchStart = CFAbsoluteTimeGetCurrent()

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
let words: Set<String> = ["system", "hydrodynamic", "fireball", "velocity", "physical", "electrodynamics"]   // a small dictionary, for checks that mustn't depend on macOS's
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

// Fixes from the review.
// A whole book (Select All): tens of thousands of lines in well under a second, not seconds.
let book: [Line] = (0..<20_000).map { i in
    let text = i % 9 == 4 ? "the quick brown fox jumps over the hy-" : (i % 12 == 11 ? "end of a paragraph." : "phen lazy dog runs on")
    let x: CGFloat = i % 12 == 0 ? 87 : 72
    return Line(text: text, frame: CGRect(x: x, y: 740 - CGFloat(i % 45) * 14, width: 520 - x, height: 11), page: i / 45)
}
let bookStart = CFAbsoluteTimeGetCurrent()
let bookText = CleanText.paragraphs(book, isWord: { _ in true })
let bookTime = CFAbsoluteTimeGetCurrent() - bookStart
check("a whole book (20,000 lines) copies in under a second", bookTime < 1 && bookText.hasPrefix("phen lazy dog runs on"),
      String(format: "%.2f s", bookTime))

/// A line of 12pt Times-like text (13.28 tall) at `pitch` points between baselines.
func spaced(_ text: String, row: CGFloat, pitch: CGFloat, x: CGFloat = 72, right: CGFloat = 520) -> Line {
    Line(text: text, frame: CGRect(x: x, y: 700 - row * pitch, width: right - x, height: 13.28), page: 0)
}
for (name, pitch) in [("Word's double spacing", 27.6), ("24pt between lines", 24.0)] as [(String, CGFloat)] {
    check("double-spaced text (\(name)): lines run on, the indent still starts a paragraph",
          clean([spaced("In this thesis we study the sys-", row: 0, pitch: pitch), spaced("tem of strongly coupled", row: 1, pitch: pitch),
                 spaced("plasmas at large distance.", row: 2, pitch: pitch, right: 300),
                 spaced("The theory fails when", row: 3, pitch: pitch, x: 90), spaced("the flow is fast.", row: 4, pitch: pitch)])
          == "In this thesis we study the system of strongly coupled plasmas at large distance.\n\nThe theory fails when the flow is fast.")
}

check("a bibliography's hanging lines stay with their reference",
      clean([line("[1] A. Einstein, On the electrodynamics of moving bodies,", row: 0), line("Annalen der Physik 17, 891 (1905).", row: 1, x: 87, right: 300),
             line("[2] P. A. M. Dirac, The quantum theory of the electron, Proc.", row: 2), line("R. Soc. A 117, 610 (1928).", row: 3, x: 87, right: 260)])
      == "[1] A. Einstein, On the electrodynamics of moving bodies, Annalen der Physik 17, 891 (1905).\n\n"
       + "[2] P. A. M. Dirac, The quantum theory of the electron, Proc. R. Soc. A 117, 610 (1928).")
check("…also without numbers, once a reference has two hanging lines",
      clean([line("Einstein, A. (1905). On the electro-", row: 0), line("dynamics of moving bodies, which goes", row: 1, x: 87),
             line("on. Annalen der Physik 17.", row: 2, x: 87, right: 300), line("Dirac, P. (1928). The quantum theory", row: 3),
             line("of the electron. Proc. R. Soc. A.", row: 4, x: 87, right: 320)])
      == "Einstein, A. (1905). On the electrodynamics of moving bodies, which goes on. Annalen der Physik 17.\n\n"
       + "Dirac, P. (1928). The quantum theory of the electron. Proc. R. Soc. A.")
check("a bulleted list: each item one paragraph, its hyphenated word mended",
      clean([line("• The first item is long enough to wrap and is phys-", row: 0), line("ical in a second line under the text", row: 1, x: 82),
             line("of the item, full width here", row: 2, x: 82), line("• The second item.", row: 3, right: 200)])
      == "• The first item is long enough to wrap and is physical in a second line under the text of the item, full width here\n\n"
       + "• The second item.")
check("…a numbered one too", clean([line("1. The first step goes over two", row: 0), line("lines of text.", row: 1, x: 87, right: 200),
                                    line("2. The second step.", row: 2, right: 200)])
      == "1. The first step goes over two lines of text.\n\n2. The second step.")
check("…but an ordinary indented paragraph still starts a paragraph",
      clean([line("a full line of the paragraph before", row: 0), line("Indented first line of the next", row: 1, x: 87),
             line("paragraph goes back out.", row: 2)]) == "a full line of the paragraph before\n\nIndented first line of the next paragraph goes back out.")
check("list marks", CleanText.startsWithListMark("[12] Text") && CleanText.startsWithListMark("(b) text") && CleanText.startsWithListMark("iv) x")
      && CleanText.startsWithListMark("3. Step") && CleanText.startsWithListMark("• item") && !CleanText.startsWithListMark("A. Einstein")
      && !CleanText.startsWithListMark("1905. Phys") && !CleanText.startsWithListMark("The end.") && !CleanText.startsWithListMark("(1905)"))

check("a paragraph ending in a closing quote, bracket or footnote mark ends there",
      ["not complete in any sense.”", "shown below (see Fig. 2.)", "first seen in 1905.¹", "and so on…"].allSatisfy { end in
          clean([line("a full line of text here", row: 0), line(end, row: 1, right: 250), line("The next one begins", row: 2)])
              == "a full line of text here \(end)\n\nThe next one begins" })
check("…but not one ending in a bracket without a full stop", clean([line("a full line of text here", row: 0),
      line("as shown (Fig. 2)", row: 1, right: 250), line("goes on", row: 2)]) == "a full line of text here as shown (Fig. 2) goes on")

check("Chinese and Japanese lines are joined without a space",
      clean([line("これは日本語の文章で、行の途中で折り返されて", row: 0), line("います。次の行に続きます。", row: 1)])
      == "これは日本語の文章で、行の途中で折り返されていますね。次の行に続きます。".replacingOccurrences(of: "ますね", with: "ます")
      && clean([line("我们研究强耦合", row: 0), line("等离子体。", row: 1)]) == "我们研究强耦合等离子体。")
check("…also next to a Latin word, and Thai; Korean keeps its space",
      clean([line("これは", row: 0), line("PDFです。", row: 1)]) == "これはPDFです。"
      && clean([line("ภาษาไทยไม่มี", row: 0), line("ช่องว่าง", row: 1)]) == "ภาษาไทยไม่มีช่องว่าง"
      && clean([line("한국어는 띄어쓰기를", row: 0), line("합니다.", row: 1)]) == "한국어는 띄어쓰기를 합니다.")

/// A right-to-left line: it ends at the right margin (540) and starts at `x`.
func rtl(_ text: String, row: CGFloat, x: CGFloat = 72, right: CGFloat = 540) -> Line {
    Line(text: text, frame: CGRect(x: x, y: 700 - row * 12, width: right - x, height: 10), page: 0)
}
check("Hebrew: a paragraph's short last line ends it (it starts further in from the left, not indented)",
      clean([rtl("שורה ראשונה של הפסקה", row: 0), rtl("שורה שנייה של הפסקה", row: 1), rtl("שורה אחרונה.", row: 2, x: 300),
             rtl("פסקה חדשה מתחילה כאן", row: 3), rtl("וממשיכה.", row: 4, x: 400)])
      == "שורה ראשונה של הפסקה שורה שנייה של הפסקה שורה אחרונה.\n\nפסקה חדשה מתחילה כאן וממשיכה.")
check("…and a line indented from the right starts one",
      clean([rtl("סוף הפסקה הקודמת", row: 0), rtl("פסקה חדשה מוזחת", row: 1, right: 525), rtl("ממשיכה כאן", row: 2)])
      == "סוף הפסקה הקודמת\n\nפסקה חדשה מוזחת ממשיכה כאן")
check("which way a line reads", CleanText.readsRightToLeft("שלום עולם") && CleanText.readsRightToLeft("PDF הוא קובץ נפוץ")
      && CleanText.readsRightToLeft("مرحبا بالعالم") && !CleanText.readsRightToLeft("Hello world") && !CleanText.readsRightToLeft("12 345"))

// Round two: what the first fixes must not break.
check("dialogue: an indented paragraph after a two-line one still starts a paragraph",
      clean([line("“I have been sitting here,” she said, “looking out at the rain", row: 0, x: 84),
             line("that had not stopped for the whole morning.”", row: 1, right: 505),
             line("“Then let me explain it to you,” he replied, and he sat down", row: 2, x: 84), line("beside her at the window.", row: 3, right: 250)])
      == "“I have been sitting here,” she said, “looking out at the rain that had not stopped for the whole morning.”\n\n"
       + "“Then let me explain it to you,” he replied, and he sat down beside her at the window.")
check("a block quote (indented on both sides) is its own paragraph",
      clean([line("as he wrote in his famous essay on the subject:", row: 0),
             line("The quoted passage begins here and it goes", row: 1, x: 102, right: 490, extra: 4),
             line("on for a while in the same narrow measure", row: 2, x: 102, right: 490, extra: 4),
             line("until it ends.", row: 3, x: 102, right: 250, extra: 4), line("After the quote the text goes on.", row: 4, extra: 8)])
      == "as he wrote in his famous essay on the subject:\n\nThe quoted passage begins here and it goes on for a while in the same narrow measure until it ends."
       + "\n\nAfter the quote the text goes on.")
check("a numbered heading (“1. Introduction”) isn't a list item",
      clean([line("1. Introduction", row: 0, right: 160), line("The study of plasmas has a long history and", row: 1, x: 87),
             line("goes back a long way.", row: 2, right: 250)])
      == "1. Introduction\n\nThe study of plasmas has a long history and goes back a long way.")
for (name, second) in [("(a)", "(a) laminar, (b) transitional and (c) turbulent flow, each with"), ("v.", "v. Jones (1990), which the court followed, each with"),
                       ("a spaced dash", "– which was surprising – and turbulent flow, each with"), ("3.", "3. The second one of them, which is turbulent flow, each with")] {
    check("a paragraph's second line beginning with \(name) runs on",
          clean([line("and so the regimes are as follows.", row: 0, right: 300), line("We distinguish between three regimes of the flow, namely", row: 1, x: 90),
                 line(second, row: 2), line("its own laws.", row: 3, right: 200)])
          == "and so the regimes are as follows.\n\nWe distinguish between three regimes of the flow, namely \(second) its own laws.")
}
/// A centred line of `size`pt text, `down` points below y 700.
func centred(_ text: String, down: CGFloat, size: CGFloat = 12) -> Line {
    let width = CGFloat(text.count) * size * 0.5
    return Line(text: text, frame: CGRect(x: 306 - width / 2, y: 700 - down, width: width, height: size * 1.107), page: 0)
}
check("a title page's lines stay apart",
      clean([centred("A Study of Strongly Coupled Plasmas", down: 0, size: 16), centred("A thesis submitted for the degree of", down: 60),
             centred("Doctor of Philosophy", down: 92), centred("by Jane Doe", down: 140), centred("University of Somewhere", down: 172),
             centred("2026", down: 204)])
      == "A Study of Strongly Coupled Plasmas\n\nA thesis submitted for the degree of\n\nDoctor of Philosophy\n\nby Jane Doe\n\n"
       + "University of Somewhere\n\n2026")
let acrossHeading = [line("and that ends the section with its last", row: 0),
                     Line(text: "3.1 Transport coefficients", frame: CGRect(x: 72, y: 671, width: 160, height: 12), page: 0),
                     Line(text: "One look at the equations shows that they", frame: CGRect(x: 72, y: 649, width: 448, height: 10), page: 0)]
let singleSpacedPage = (0..<40).map { line("an ordinary line of the page", row: CGFloat($0)) }
check("three lines across a heading: three paragraphs (with or without the rest of the page)",
      [clean(acrossHeading), CleanText.paragraphs(acrossHeading, isWord: dictionary, spacingFrom: [0: singleSpacedPage])].allSatisfy {
          $0 == "and that ends the section with its last\n\n3.1 Transport coefficients\n\nOne look at the equations shows that they" })
check("an alphabetic reference label ([Ein05]) hangs its lines too",
      clean([line("[Ein05] A. Einstein, Zur Elektrodynamik bewegter Körper, Ann.", row: 0), line("Phys. 17 (1905), 891–921.", row: 1, x: 109, right: 300)])
      == "[Ein05] A. Einstein, Zur Elektrodynamik bewegter Körper, Ann. Phys. 17 (1905), 891–921."
      && CleanText.startsWithListMark("[DKR+18] D. Doe") && !CleanText.startsWithListMark("[a very long bracket] x"))
let quoteInDoubleSpacing: [Line] = [
    spaced("The body of the thesis is double spaced, as", row: 0, pitch: 27.6), spaced("universities ask, and it goes on for a few", row: 1, pitch: 27.6),
    spaced("lines before it quotes a source at length,", row: 2, pitch: 27.6), spaced("which the author introduces like this:", row: 3, pitch: 27.6),
    Line(text: "The quotation is set single spaced and", frame: CGRect(x: 108, y: 700 - 4 * 27.6, width: 372, height: 13.28), page: 0),
    Line(text: "indented, as quotations usually are, and", frame: CGRect(x: 108, y: 700 - 4 * 27.6 - 14, width: 372, height: 13.28), page: 0),
    Line(text: "it runs over four lines of the page before", frame: CGRect(x: 108, y: 700 - 4 * 27.6 - 28, width: 372, height: 13.28), page: 0),
    Line(text: "it ends here.", frame: CGRect(x: 108, y: 700 - 4 * 27.6 - 42, width: 90, height: 13.28), page: 0),
    Line(text: "Then the body goes on, double spaced", frame: CGRect(x: 72, y: 700 - 5 * 27.6 - 42, width: 448, height: 13.28), page: 0),
    Line(text: "again, to the end of its paragraph and", frame: CGRect(x: 72, y: 700 - 6 * 27.6 - 42, width: 448, height: 13.28), page: 0),
    Line(text: "beyond.", frame: CGRect(x: 72, y: 700 - 7 * 27.6 - 42, width: 60, height: 13.28), page: 0)]
check("double spacing with a single-spaced block quote: the body runs on, the quote is apart",
      clean(quoteInDoubleSpacing) == "The body of the thesis is double spaced, as universities ask, and it goes on for a few lines before it quotes a source at length, "
        + "which the author introduces like this:\n\nThe quotation is set single spaced and indented, as quotations usually are, and it runs over four "
        + "lines of the page before it ends here.\n\nThen the body goes on, double spaced again, to the end of its paragraph and beyond.", clean(quoteInDoubleSpacing))
let doubleSpacedPage = (0..<20).map { spaced("a line of the double-spaced page", row: CGFloat($0), pitch: 27.6) }
let twoLines = [spaced("In this thesis we study the sys-", row: 3, pitch: 27.6), spaced("tem of strongly coupled plasmas", row: 4, pitch: 27.6)]
check("two lines of a double-spaced page run on (the page shows its spacing)",
      CleanText.paragraphs(twoLines, isWord: dictionary, spacingFrom: [0: doubleSpacedPage]) == "In this thesis we study the system of strongly coupled plasmas")
var footnoted = line("first seen in 1905.1", row: 1, right: 250)
footnoted.markAtEnd = 1
check("a footnote mark in plain digits after a sentence's end still ends it",
      clean([line("a full line of text here", row: 0), footnoted, line("The next one begins", row: 2)]) == "a full line of text here first seen in 1905.1\n\nThe next one begins"
      && clean([line("a full line of text here", row: 0), line("as given in equation 1.1", row: 1, right: 250), line("goes on", row: 2)])
        == "a full line of text here as given in equation 1.1 goes on")

// Round three.
check("a • that isn't a bullet (“•†” in a formula) doesn't start a paragraph",
      clean([line("the reality structure encoded by the operation", row: 0), line("•† to make sense of it. S and S are still related", row: 1),
             line("by the same map.", row: 2, right: 200)])
      == "the reality structure encoded by the operation •† to make sense of it. S and S are still related by the same map."
      && CleanText.startsWithBullet("•Poles: where") && CleanText.startsWithBullet("• item") && !CleanText.startsWithBullet("•† x"))
check("a paragraph's nearly full last line, then a block indented on the left only: two paragraphs",
      clean([line("This shows once again that the vacuum chosen at one time", row: 0), line("is normally an excited state at another time η= η2.", row: 1, right: 517),
             line("Remark: minimized fluctuations. One might try to define", row: 2, x: 91), line("the vacuum state by minimizing the amplitude of the", row: 3, x: 91),
             line("fluctuations of the field.", row: 4, x: 91, right: 300)])
      == "This shows once again that the vacuum chosen at one time is normally an excited state at another time η= η2.\n\n"
       + "Remark: minimized fluctuations. One might try to define the vacuum state by minimizing the amplitude of the fluctuations of the field.")
// (Between that speech and the next, both indented the same and the first filling its line, nothing on the page marks
// the break; HEAD joined them too.)
check("…and narration, then a one-line speech that fills its line: the speech starts a paragraph",
      clean([line("He said nothing for a long time, and then he went over", row: 0), line("to the window and looked out at the street and the rain.", row: 1, right: 518),
             line("“I don’t understand what you want from me,” she said quietly.", row: 2, x: 84),
             line("“Nothing,” he said, and he did not turn round to look at", row: 3, x: 84), line("her.", row: 4, right: 100)])
      == "He said nothing for a long time, and then he went over to the window and looked out at the street and the rain.\n\n"
       + "“I don’t understand what you want from me,” she said quietly. “Nothing,” he said, and he did not turn round to look at her.")
for start in ["p. 45), and we shall come back to it in the next section here.", "– least of all the authors, who said so in their last paper.",
              "(a) and so we shall come back to it in the next section here.", "3. And so we shall come back to it in the next section, here."] {
    check("a nearly full last line beginning “\(start.prefix(5))” doesn't hide the next indent",
          clean([line("Smith makes the same point in his study of the period (2001,", row: 0, x: 87), line(start, row: 1, right: 512),
                 line("The second paragraph begins with an indent, as usual, and", row: 2, x: 87), line("goes on.", row: 3, right: 150)])
          == "Smith makes the same point in his study of the period (2001, \(start)\n\nThe second paragraph begins with an indent, as usual, and goes on.")
}
check("a numbered item after a full line ending in a colon keeps its hanging lines",
      clean([line("There are two possible ways of assigning the probabilities:", row: 0),
             line("1. Objective probabilities are obtained experimentally from the", row: 1, extra: 8),
             line("occurrence of an outcome in many tests.", row: 2, x: 87, right: 330, extra: 8),
             line("2. Subjective ones are a theoretical estimate.", row: 3, right: 330, extra: 8)])
      == "There are two possible ways of assigning the probabilities:\n\n1. Objective probabilities are obtained experimentally from the occurrence "
       + "of an outcome in many tests.\n\n2. Subjective ones are a theoretical estimate.")
check("labelled references still hang after one that ends in a full line",
      clean([line("[1] A. Einstein, On the electrodynamics of moving bodies, and", row: 0), line("of the others in the same volume, Annalen der Physik 17,", row: 1, x: 87),
             line("[2] P. A. M. Dirac, The quantum theory of the electron, which", row: 2), line("appeared in Proc. R. Soc. A 117, 610 (1928).", row: 3, x: 87, right: 360)])
      == "[1] A. Einstein, On the electrodynamics of moving bodies, and of the others in the same volume, Annalen der Physik 17,\n\n"
       + "[2] P. A. M. Dirac, The quantum theory of the electron, which appeared in Proc. R. Soc. A 117, 610 (1928).")
/// A line of ~9.6pt text, `y` its bottom.
func small(_ text: String, y: CGFloat, right: CGFloat = 520) -> Line {
    Line(text: text, frame: CGRect(x: 72, y: y, width: right - 72, height: 9.63), page: 0)
}
var stepsPage: [Line] = [small("The derivation is long, so here is the plan of it, which the", y: 700), small("sections below follow one step at a time, in this order:", y: 686.5),
                         small("and each step depends only on the ones before it, as the", y: 673), small("reader will see as the sections go on, one by one, here.", y: 659.5)]
for step in 1...10 {
    stepsPage.append(small("Step \(step). Do the \(step)th thing of the derivation, carefully (Section \(step + 2)).", y: 641 - CGFloat(step - 1) * 18.5, right: 500))
}
let stepsCopied = clean(stepsPage)
check("a spaced list of one-line items isn't the page's usual spacing: each step stays apart",
      (1...10).allSatisfy { stepsCopied.contains("\n\nStep \($0). Do") } && !stepsCopied.contains(")). Step"), stepsCopied)

// A page stored sideways and turned upright (/Rotate 90), as scanned books and landscape exports often are: copied
// through PDFKit's own selection, its heading and paragraphs come out as they read.
MainActor.assumeIsolated {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 792, height: 612)   // landscape as stored
    guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
    context.beginPDFPage(nil)
    // Shown turned 90° clockwise, so draw everything turned 90° the other way: the page as shown is 612 wide, 792 tall.
    context.translateBy(x: 792, y: 0)
    context.rotate(by: .pi / 2)
    let lines: [(String, CGFloat, CGFloat)] = [   // text, x, y on the page as shown
        ("Results", 72, 700),
        ("The first paragraph runs over a full line of text", 72, 660), ("here and ends with a short one.", 72, 646),
        ("The second paragraph is indented and goes", 90, 632), ("on to its own end here, which is the last.", 72, 618)]
    for (text, x, y) in lines {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Times New Roman", size: 12)!]))
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, context)
    }
    context.endPDFPage()
    context.closePDF()
    guard let document = PDFDocument(data: data as Data), let page = document.page(at: 0) else { check("a turned page", false); return }
    page.rotation = 90
    let shown = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox))
    let copied = page.selection(for: page.bounds(for: .cropBox)).flatMap { CleanText.text(of: $0) } ?? "nothing"
    check("a turned page copies as it reads", shown.width < shown.height
          && copied == "Results\n\nThe first paragraph runs over a full line of text here and ends with a short one.\n\n"
                     + "The second paragraph is indented and goes on to its own end here, which is the last.", copied)

    // Footnote marks printed as small plain digits, through PDFKit: block paragraphs (no indent, little space).
    let notes = NSMutableData()
    var page2 = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let notesConsumer = CGDataConsumer(data: notes), let pdf = CGContext(consumer: notesConsumer, mediaBox: &page2, nil) else { return }
    pdf.beginPDFPage(nil)
    func draw(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat = 12) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Times New Roman", size: size)!]))
        pdf.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, pdf)
        return x + CTLineGetTypographicBounds(line, nil, nil, nil)
    }
    _ = draw("The first paragraph runs over a full line of text and on", x: 72, y: 700)
    let markX = draw("to a short last line first seen in 1905.", x: 72, y: 686)
    _ = draw("1", x: markX, y: 690.5, size: 8)
    _ = draw("The second paragraph starts at the margin and runs", x: 72, y: 672)
    _ = draw("on as given in equation 1.1", x: 72, y: 658)
    _ = draw("and goes on to its end here.", x: 72, y: 644)
    pdf.endPDFPage()
    pdf.closePDF()
    guard let notesDocument = PDFDocument(data: notes as Data), let notesPage = notesDocument.page(at: 0) else { check("a footnote page", false); return }
    let notesText = notesPage.selection(for: notesPage.bounds(for: .cropBox)).flatMap { CleanText.text(of: $0) } ?? "nothing"
    check("a raised footnote digit (PDFKit) ends the paragraph; “equation 1.1” doesn't",
          notesText == "The first paragraph runs over a full line of text and on to a short last line first seen in 1905.1\n\n"
                     + "The second paragraph starts at the margin and runs on as given in equation 1.1 and goes on to its end here.", notesText)

    // A line with no size (text squashed flat) is left out, and asking PDFKit for it is never needed. (Pages of some
    // books have a line with no place at all, whose text crashes PDFKit; that couldn't be drawn here: squashing text
    // to nothing makes PDFKit merge lines instead. The same guard skips both.)
    let flatData = NSMutableData()
    var page3 = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let flatConsumer = CGDataConsumer(data: flatData), let flat = CGContext(consumer: flatConsumer, mediaBox: &page3, nil) else { return }
    flat.beginPDFPage(nil)
    for (text, y, squashed) in [("An ordinary first line of text,", 700.0, false), ("squashed flat", 686, true), ("and an ordinary last line.", 672, false)] {
        let drawn = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Times New Roman", size: 12)!]))
        flat.textMatrix = squashed ? CGAffineTransform(scaleX: 1, y: 0) : .identity
        flat.textPosition = CGPoint(x: 72, y: y)
        CTLineDraw(drawn, flat)
    }
    flat.endPDFPage()
    flat.closePDF()
    guard let flatDocument = PDFDocument(data: flatData as Data), let flatPage = flatDocument.page(at: 0) else { check("a page with a flat line", false); return }
    let flatLines = flatPage.selection(for: flatPage.bounds(for: .cropBox))?.selectionsByLine() ?? []
    let flatCopied = flatPage.selection(for: flatPage.bounds(for: .cropBox)).flatMap { CleanText.text(of: $0) } ?? "nothing"
    check("a line with no size on its page is left out", flatLines.contains { $0.bounds(for: flatPage).isEmpty }
          && !flatCopied.contains("squashed") && flatCopied.hasPrefix("An ordinary first line of text,")
          && flatCopied.hasSuffix("and an ordinary last line."), flatCopied)
}

// With macOS's spelling dictionary, as Copy uses it.
MainActor.assumeIsolated {
    check("the dictionary knows “system” and “hydrodynamic”", CleanText.isWord("system") && CleanText.isWord("hydrodynamic"))
    check("…but not “wellknown” (so “well-known” keeps its hyphen)", !CleanText.isWord("wellknown"))
    check("with it: velocity mended, well-known kept",
          CleanText.paragraphs([line("the local veloc-", row: 0), line("ity is well-", row: 1), line("known.", row: 2)],
                               isWord: CleanText.isWord) == "the local velocity is well-known.")
    // American spelling counts with any English as the main language (the owner's is en_IN, which lacks it).
    check("an English other than US also asks US English", CleanText.spellingLanguages(main: "en_IN") == ["en_IN", "en_US"]
          && CleanText.spellingLanguages(main: "en_GB") == ["en_GB", "en_US"] && CleanText.spellingLanguages(main: "en") == ["en", "en_US"])
    check("US English alone, and other languages alone", CleanText.spellingLanguages(main: "en_US") == ["en_US"]
          && CleanText.spellingLanguages(main: "de") == ["de"] && CleanText.spellingLanguages(main: "fr_CA") == ["fr_CA"])
    check("American -ization words are words", CleanText.isWord("magnetization") && CleanText.isWord("polarization")
          && CleanText.isWord("renormalization"))
    check("Toshi's paragraph: “orbital mag-” “netization” mended",
          CleanText.paragraphs([line("the current is known to be described with orbital mag-", row: 0),
                                line("netization M as follows [5, 6]:", row: 1, right: 300)], isWord: CleanText.isWord)
          == "the current is known to be described with orbital magnetization M as follows [5, 6]:")
}

exit(failures == 0 ? 0 : 1)
