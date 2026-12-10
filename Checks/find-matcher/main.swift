import AppKit
@testable import Lookup

// Window-free checks for find in the PDF (⌘F): the matcher, the count text, and the bar's layout.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

/// The matched text for `query` in `text`.
func found(_ query: String, in text: String) -> [String] {
    FindMatcher.ranges(of: FindMatcher.words(query), in: text).map { (text as NSString).substring(with: $0) }
}

check("plain word, every occurrence", found("fox", in: "fox. The fox and the FOX") == ["fox", "fox", "FOX"])
check("case ignored", found("FOX", in: "a fox") == ["fox"])
check("accents ignored both ways", found("cafe", in: "un café") == ["café"] && found("café", in: "cafe noir") == ["cafe"])
check("decomposed accents", found("resume", in: "my re\u{301}sume\u{301}") == ["re\u{301}sume\u{301}"],
      found("resume", in: "my re\u{301}sume\u{301}").description)
check("phrase across a line break", found("lazy dog", in: "the lazy\ndog sleeps") == ["lazy\ndog"])
check("phrase across several spaces and a tab", found("lazy dog", in: "lazy  \t dog") == ["lazy  \t dog"])
check("extra spaces in the query don't matter", found("  lazy   dog ", in: "lazy dog") == ["lazy dog"])
check("phrase broken without a space still matches", found("lazy dog", in: "lazydog") == ["lazydog"])
check("phrase needs every word", found("lazy cat", in: "lazy dog, lazy\ncat") == ["lazy\ncat"])
check("no overlapping matches", found("aa", in: "aaaa") == ["aa", "aa"] && found("aa", in: "aaa") == ["aa"])
check("a failed phrase start doesn't hide a later one", found("a b", in: "a a b") == ["a b"])
check("empty query finds nothing", FindMatcher.ranges(of: FindMatcher.words("   "), in: "text").isEmpty)
check("empty text finds nothing", found("x", in: "").isEmpty)
check("match at the very end", found("end", in: "the end") == ["end"])
check("emoji and other wide characters don't break ranges", found("fox", in: "🦊 fox 🦊fox") == ["fox", "fox"])
check("punctuation is literal", found("dog.", in: "dog dog.") == ["dog."])

let matches = [0, 0, 2, 2, 2, 5].map { FindMatch(page: $0, range: NSRange(location: 0, length: 1)) }
check("first match on or after a page", FindMatcher.firstIndex(onOrAfter: 1, in: matches) == 2
      && FindMatcher.firstIndex(onOrAfter: 0, in: matches) == 0 && FindMatcher.firstIndex(onOrAfter: 5, in: matches) == 5
      && FindMatcher.firstIndex(onOrAfter: 6, in: matches) == 6 && FindMatcher.firstIndex(onOrAfter: 3, in: []) == 0)

check("count: empty query shows nothing", FindMatcher.countText(current: nil, total: 0, finished: true, hasQuery: false) == "")
check("count: no matches", FindMatcher.countText(current: nil, total: 0, finished: true, hasQuery: true) == "No matches")
check("count: still reading, none yet", FindMatcher.countText(current: nil, total: 0, finished: false, hasQuery: true) == "Searching…")
check("count: position", FindMatcher.countText(current: 2, total: 27, finished: true, hasQuery: true) == "3 of 27")
check("count: still reading", FindMatcher.countText(current: 0, total: 5, finished: false, hasQuery: true) == "1 of 5…")

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let bar = FindBarView(frame: NSRect(x: 0, y: 0, width: FindLook.width, height: FindLook.height))
    bar.setCount("12 of 345", hasMatches: true)
    let buttons = bar.subviews.compactMap { $0 as? NSButton }.filter { $0 !== bar.offerButton }
    let label = bar.countLabel, field = bar.field
    check("bar has previous, next and close buttons", buttons.count == 3
          && buttons.map { $0.accessibilityLabel() ?? "" } == ["Previous Match", "Next Match", "Close Find Bar"])
    check("buttons inside the bar, in order", buttons.allSatisfy { bar.bounds.contains($0.frame) }
          && zip(buttons, buttons.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX }, buttons.map(\.frame).description)
    check("count fits its text, left of the buttons", label.frame.width >= label.intrinsicContentSize.width
          && label.frame.maxX <= buttons[0].frame.minX, "\(label.frame)")
    check("field fills the rest, left of the count", field.frame.minX > 20 && field.frame.maxX <= label.frame.minX
          && field.frame.width > 150, "\(field.frame)")
    let fieldWidth = field.frame.width
    bar.setCount("", hasMatches: false)
    check("no count: the field grows", field.frame.width > fieldWidth)
    check("no matches: previous / next disabled", !buttons[0].isEnabled && !buttons[1].isEnabled && buttons[2].isEnabled)
    check("Read Text isn't offered unless asked", bar.offerButton.isHidden)
    bar.setCount("No text ·", hasMatches: false, offersReading: true)
    let offer = bar.offerButton.frame
    check("offered: Read Text left of the buttons, the count left of it", !bar.offerButton.isHidden && offer.maxX <= buttons[0].frame.minX
          && label.frame.maxX <= offer.minX && bar.bounds.contains(offer) && field.frame.width > 80, "\(offer), count \(label.frame), field \(field.frame)")
    bar.setCount("3 of 4", hasMatches: true)
    check("and gone again with matches", bar.offerButton.isHidden)
    bar.frame.size.width = 180
    check("narrow bar still fits its parts", buttons.allSatisfy { bar.bounds.contains($0.frame) } && field.frame.width >= 0)
}

print(failures == 0 ? "UNIT all passed" : "UNIT \(failures) failed")
exit(failures == 0 ? 0 : 1)
