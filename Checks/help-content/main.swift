import AppKit
@testable import Lookup

// Window-free checks for Help: Help.md reads into the expected topics, every {command} and link in it is real,
// every command and every Settings page is covered, the markup parses, and the search matches.
launchStart = CFAbsoluteTimeGetCurrent()

nonisolated(unsafe) var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
}

// MARK: The markup

let sample = """
<!-- a note before the first topic -->
Some text that isn't shown.

# First Topic {#first settings=tabs}

A paragraph
over two lines.

## A heading
- a bullet
  that goes on
- {find} and `Esc`, see [Find](help:find) **now**
<!-- a comment
over two lines -->
{{shortcuts}}

# Second topic
Last line.
"""
let parsed = HelpDocument.parse(sample)
check("topics: one per '# '", parsed.map(\.id) == ["first", "second-topic"], "\(parsed.map(\.id))")
check("heading attributes: title, id, settings page", parsed.first?.title == "First Topic" && parsed.first?.settingsPage == "tabs"
      && parsed.last?.settingsPage == nil && parsed.last?.title == "Second topic")
check("blocks: paragraph lines joined, heading, bullets (continued), table; comments skipped",
      parsed.first?.blocks == [.paragraph("A paragraph over two lines."), .heading("A heading"), .bullet("a bullet that goes on"),
                               .bullet("{find} and `Esc`, see [Find](help:find) **now**"), .shortcutTable],
      "\(parsed.first?.blocks ?? [])")
check("text before the first topic isn't shown", !HelpDocument.plainText(parsed[0]).contains("isn't shown"))
let spans = HelpDocument.spans("{find} and `Esc`, see [Find](help:find) **now**")
check("spans: command, key, link, bold", spans == [.command("find"), .text(" and "), .key("Esc"), .text(", see "),
                                                  .link("Find", to: "help:find"), .text(" "), .bold("now")], "\(spans)")
check("unclosed markup stays as text", HelpDocument.spans("a ` b ** c [d e { f") == [.text("a ` b ** c [d e { f")])
check("braces around other things stay as text", HelpDocument.spans("{not a command}") == [.text("{not a command}")])

// MARK: Search

check("search: capitals and accents ignored", HelpSearch.matches("ECRAN", in: "un écran") && HelpSearch.matches("écran", in: "ECRAN"))
check("search: every word must match, any order", HelpSearch.matches("tap quick", in: "a quick tap")
      && !HelpSearch.matches("quick zebra", in: "a quick tap"))
check("search: an empty query matches nothing", !HelpSearch.matches("   ", in: "anything"))
check("search: ranges of every word, in order",
      HelpSearch.ranges(of: "tab quick", in: "quick tab, quick") == [NSRange(location: 0, length: 5), NSRange(location: 6, length: 3),
                                                                      NSRange(location: 11, length: 5)])
let ranked = HelpSearch.topics(parsed, matching: "topic", text: HelpDocument.plainText)
check("search: title matches first", ranked.map(\.id) == ["first", "second-topic"])
let byText = HelpSearch.topics(parsed, matching: "bullet", text: HelpDocument.plainText)
check("search: finds words in the text", byText.map(\.id) == ["first"])

// MARK: Help.md itself

let topics = HelpDocument.bundled
let expected = ["opening", "tabs", "search", "find", "contents", "highlights", "math", "pages", "split", "reopening", "look", "updates", "shortcuts"]
check("Help.md has the 13 topics, in order", topics.map(\.id) == expected, "\(topics.map(\.id))")
check("every topic has a title and text", topics.allSatisfy { !$0.title.isEmpty && !$0.blocks.isEmpty })
check("topic ids are unique", Set(topics.map(\.id)).count == topics.count)

func allSpans(_ topic: HelpTopic) -> [HelpSpan] {
    topic.blocks.flatMap { block -> [HelpSpan] in
        switch block {
        case .heading(let text), .paragraph(let text), .bullet(let text): HelpDocument.spans(text)
        case .shortcutTable: []
        }
    }
}
let spansByTopic = Dictionary(uniqueKeysWithValues: topics.map { ($0.id, allSpans($0)) })
let mentioned = Set(spansByTopic.values.joined().compactMap { span -> String? in
    if case .command(let id) = span { id } else { nil }
})
let links = spansByTopic.values.joined().compactMap { span -> String? in
    if case .link(_, let target) = span { target } else { nil }
}
let badLinks = links.filter { link in
    let parts = link.split(separator: ":", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return true }
    switch parts[0] {
    case "help": return HelpDocument.topic(parts[1]) == nil
    case "settings": return SettingsPage(rawValue: parts[1]) == nil
    default: return true
    }
}
check("every link goes to a real topic or Settings page", !links.isEmpty && badLinks.isEmpty, "\(badLinks)")
check("every settings= names a real Settings page", topics.compactMap(\.settingsPage).allSatisfy { SettingsPage(rawValue: $0) != nil })
check("every Settings page has a Help topic", SettingsPage.allCases.allSatisfy { HelpDocument.topicID(for: $0) != nil },
      "\(SettingsPage.allCases.filter { HelpDocument.topicID(for: $0) == nil })")
check("Keyboard shortcuts topic has the shortcut list", HelpDocument.topic("shortcuts")?.blocks.contains(.shortcutTable) == true)
/// What `keys` spans hold: LaTeX examples there may have braces (Math in notes).
let keyTexts: [String] = topics.flatMap { topic in
    topic.blocks.flatMap { block -> [String] in
        switch block {
        case .heading(let text), .paragraph(let text), .bullet(let text):
            HelpDocument.spans(text).compactMap { if case .key(let key) = $0 { key } else { nil } }
        case .shortcutTable: []
        }
    }
}.filter { $0.contains("{") || $0.contains("}") }.sorted { $0.count > $1.count }
func withoutBracedKeys(_ text: String) -> String {
    keyTexts.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
}
check("Help text never shows markup", topics.allSatisfy { topic in
    let plain = withoutBracedKeys(HelpDocument.plainText(topic))
    return !plain.contains("**") && !plain.contains("`") && !plain.contains("](") && !plain.contains("{") && !plain.contains("}")
})

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let ids = Set(Commands.all.map(\.id))
    let unknown = mentioned.subtracting(ids)
    check("every {command} in Help.md is a real command", unknown.isEmpty, "\(unknown.sorted())")
    // Go to Tab 2…8 are covered by "the numbers in between"; every other command must be explained somewhere.
    let skipped = Set((2...8).map { "tab\($0)" })
    let missing = ids.subtracting(mentioned).subtracting(skipped)
    check("every command is explained somewhere in Help", missing.isEmpty, "not mentioned: \(missing.sorted())")

    // Drawing: shortcuts as they're set now; a command without one shows where it is (its title without menus).
    let find = HelpRenderer.text(for: HelpDocument.topic("find")!).string
    check("drawn: {find} becomes ⌘F", find.contains("\u{2009}⌘F\u{2009}") && !find.contains("{find}"))
    check("a command without a shortcut shows its name", HelpRenderer.command("swapSplitHalves")?.text == "Swap Halves"
          && HelpRenderer.command("swapSplitHalves")?.isShortcut == false)
    check("unknown commands aren't drawn as shortcuts", HelpRenderer.command("nope") == nil)
    let drawnTopics = topics.map { HelpRenderer.text(for: $0).string }
    check("no topic draws a leftover {…} (outside `keys`)", drawnTopics.map(withoutBracedKeys).allSatisfy { !$0.contains("{") && !$0.contains("}") })
    let table = HelpRenderer.text(for: HelpDocument.topic("shortcuts")!).string
    check("the shortcut list names every command", Commands.all.allSatisfy { table.contains($0.settingsTitle) })
    let highlighted = HelpRenderer.text(for: HelpDocument.topic("tabs")!, highlighting: "quick tap")
    var marks = 0
    highlighted.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: highlighted.length)) { value, _, _ in
        if (value as? NSColor) == NSColor.findHighlightColor { marks += 1 }
    }
    check("search words are highlighted in the text", marks >= 2, "\(marks)")

    // The settings list.
    let settings = SettingsList.all
    check("setting ids are unique", Set(settings.map(\.id)).count == settings.count)
    check("every Settings page has settings", SettingsPage.allCases.allSatisfy { !SettingsList.on($0).isEmpty })
    check("every setting can be put back (keys or its own restore)", settings.allSatisfy { !$0.keys.isEmpty || $0.restore != nil })
    check("a page's first setting has a label", SettingsPage.allCases.allSatisfy { page in
        guard let first = SettingsList.on(page).first else { return false }
        if case .custom(fullWidth: true, _) = first.control { return true }
        return !first.label.isEmpty
    })
    check("⌘? opens Help", Commands.showHelp.defaultShortcut == Shortcut("?", [.command, .shift])
          && Commands.all.contains { $0.id == "showHelp" } && Commands.all.contains { $0.id == "showShortcutsHelp" })

    // Launch cost: the menu bar (now with Help) and registering Help ▸ Search are all Help adds at launch.
    let start = CFAbsoluteTimeGetCurrent()
    NSApp.mainMenu = MainMenu.build()
    NSApp.registerUserInterfaceItemSearchHandler(HelpMenuSearch.shared)
    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
    print(String(format: "INFO  menu bar + Help search handler: %.2f ms", ms))
    check("the menu bar and Help ▸ Search cost under 20 ms at launch", ms < 20, String(format: "%.2f ms", ms))
}

print("RESULT \(failures == 0 ? "PASS" : "FAIL")")
exit(failures == 0 ? 0 : 1)
