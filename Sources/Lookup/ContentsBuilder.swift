import Foundation

// A table of contents from a book's printed Contents page (Plans/contents-and-equation-links.md, stage 1): finding
// the Contents pages, reading their rows (number, title, printed page), the levels, the printed page → file page
// mapping, each entry's heading on its page, and the merge with the PDF's own table of contents (keep its correct
// entries, fix the wrong ones, add the missing ones). Pure: rows come in as text + rects, pages' text as strings, so
// the checks need no PDF; Foundation only, for the Linux app. ContentsReading.swift does the reading.

/// A piece of a line as PDFKit gives it (a title and its page number often come as two pieces), page space.
struct ContentsPiece: Sendable {
    var text: String
    var rect: CGRect
}

/// The pieces on one baseline, left to right, joined.
struct ContentsRow: Sendable, Equatable {
    var text: String
    var rect: CGRect
}

/// One row of a printed Contents page, read.
struct PrintedEntry: Sendable, Equatable {
    /// "3.4", "A.1", "II" (a Part), nil for "Preface", "Problems"…
    var number: String?
    var title: String
    /// The printed page, as possible numbers (OCR can split "50" as "5 0": [50, 0]); a roman one separately.
    var pageOptions: [Int]
    var romanPage: String?
    var level: Int
    /// Where the row starts (its indent) and which Contents page it's on.
    var x: CGFloat
    var contentsPage: Int
    /// "Part", "Chapter", "Appendix" when the row says so.
    var word: String?
    /// Where its row is on its Contents page (both lines of a wrapped title), page space: it becomes a link there.
    var rect: CGRect = .zero

    /// The title as the panel shows it: "3.4 Spin" (number first, as printed).
    var label: String {
        let lead = [word, number].compactMap { $0 }.joined(separator: " ")
        return lead.isEmpty ? title : lead + " " + title
    }
}

/// An entry of the table of contents Lookup makes: where it goes (file page, the heading's top-left, page space).
struct MadeEntry: Sendable, Equatable, Codable {
    var title: String
    var level: Int
    var page: Int?
    var point: CGPoint?
    /// Whether its heading was found on the page (else it goes to the page's top).
    var found: Bool
}

/// An entry of the PDF's own table of contents, flattened: its title, depth, page and point.
struct OwnEntry: Sendable, Equatable {
    var title: String
    var depth: Int
    var page: Int?
    var point: CGPoint?
}

/// What the merge made: the entries in order with their depths, and what it did.
struct MergedContents: Sendable, Equatable, Codable {
    struct Entry: Sendable, Equatable, Codable {
        enum Origin: String, Codable, Sendable { case own, fixed, added }
        var title: String
        var depth: Int
        var page: Int?
        var point: CGPoint?
        var origin: Origin
    }
    var entries: [Entry]
    var added: Int
    var fixed: Int
    /// The PDF's own was correct and complete: nothing changed.
    var unchanged: Bool { added == 0 && fixed == 0 }
}

/// A book's words, counted (lowercased, letters only), for splitting the words a Contents row ran together. Most of a
/// book is set in fonts whose spaces PDFKit finds, so its pages spell the words of its titles.
struct BookWords: Sendable {
    private(set) var counts: [String: Int] = [:]
    private var total = 0

    /// A line with this many letters or more, and this many per space, ran together (a running head in the titles'
    /// font): its words aren't counted.
    static let runTogetherLetters = 20
    static let lettersPerSpace = 12
    /// So is a short line (a running head: "5 Prefacetocurvature 135") with a run of this many letters.
    static let headRuns = 4
    static let headRunLetters = 14

    /// The only words of one or two letters a split may use: a piece like "iz" or "cl" is no word of a title.
    static let shortWords: Set<String> = ["a", "an", "as", "at", "be", "by", "do", "if", "in", "is", "it", "no", "of",
                                          "on", "or", "so", "to", "up", "vs", "we"]
    /// Endings and beginnings that make a word of a word ("transformations", "orthogonalization", "antiferromagnet"):
    /// such a run is no two words run together.
    static let suffixes = ["s", "es", "ed", "d", "ing", "ly", "al", "ally", "ation", "ations", "ization", "izations",
                           "isation", "isations", "tion", "tions", "ness", "ity", "ities", "ive", "ic", "ical", "ics",
                           "er", "ers", "ism", "isms", "ist", "ists", "able", "ible", "ment", "ments", "ous", "ian", "ians"]
    static let prefixes = ["un", "non", "anti", "super", "sub", "semi", "pseudo", "quasi", "multi", "inter", "intra",
                           "de", "dis", "re", "pre", "post", "over", "under", "hyper", "ultra", "micro", "macro", "nano",
                           "para", "ferro", "electro", "magneto", "thermo", "hydro", "photo", "auto", "co", "counter",
                           "poly", "mono", "bi", "tri", "holo", "iso", "geo"]

    /// Adds a text (a page's, or a row's), line by line. A word broken at a line's end ("orthogo-" "nalization") is
    /// counted whole, never its pieces ("tion" is no word).
    mutating func add(_ text: String) {
        var carried: String?   // the start of a word broken at the end of the line before
        for line in text.split(whereSeparator: \.isNewline) {
            let plain = ContentsBuilder.plainLetters(String(line))
            let letters = plain.filter(\.isLetter).count
            let spaces = plain.filter { $0 == " " }.count
            var runs = ContentsBuilder.letterRuns(plain).map { $0.lowercased() }
            if (letters >= Self.runTogetherLetters && letters >= Self.lettersPerSpace * (spaces + 1))
                || (runs.count <= Self.headRuns && runs.contains { $0.count >= Self.headRunLetters }) { carried = nil; continue }
            if let start = carried, let first = runs.first, plain.trimmingCharacters(in: .whitespaces).first?.isLowercase == true {
                runs[0] = start + first
            }
            carried = nil
            if let last = plain.trimmingCharacters(in: .whitespaces).last, "-\u{00AD}\u{2010}".contains(last), !runs.isEmpty {
                carried = runs.removeLast()
            }
            for run in runs {
                counts[run, default: 0] += 1
                total += 1
            }
        }
    }

    /// Drops words that are themselves run together: 10+ letters that split into words each at least as common
    /// ("differentialgeometry" in a running head; not "supergravity", nor a word with an ending or a beginning).
    mutating func prune() {
        let runTogether = counts.filter { word, count in
            guard word.count >= 10, !hasWordInside(word), let parts = split(word, whole: false), parts.count >= 2 else { return false }
            return parts.allSatisfy { (counts[$0] ?? 0) >= count }
        }.keys
        for word in runTogether { counts[word] = nil }
    }

    /// Whether a (lowercased) word is one of the book's: seen twice or more (once may be a running head's or a typo).
    func isWord(_ word: String) -> Bool { (counts[word] ?? 0) >= 2 }

    /// Whether a run is a word of the book, or one with an ending or a beginning added ("transformations").
    func isWordLike(_ run: String) -> Bool { isWord(run) || hasWordInside(run) }

    private func hasWordInside(_ run: String) -> Bool {
        Self.suffixes.contains { run.count - $0.count >= 4 && run.hasSuffix($0) && isWord(String(run.dropLast($0.count))) }
            || Self.prefixes.contains { run.count - $0.count >= 4 && run.hasPrefix($0) && isWord(String(run.dropFirst($0.count))) }
    }

    /// What a word costs in a split: rarer words cost more, and each word a little, so a split takes few, common words.
    private func cost(_ word: String) -> Double? {
        guard let count = counts[word], count >= 2, word.count >= 3 || Self.shortWords.contains(word) else { return nil }
        return log(Double(max(total, 1)) / Double(count)) + 4
    }

    /// The likeliest split of a lowercased run into the book's words (each seen twice or more; 3+ letters, or a short
    /// word such as "of"), nil if there's none. `whole: false` leaves the run itself out (to test whether a word is run
    /// together).
    func split(_ run: String, whole: Bool = true) -> [String]? {
        let letters = Array(run)
        guard !letters.isEmpty else { return nil }
        var best: [(cost: Double, from: Int)?] = Array(repeating: nil, count: letters.count + 1)
        best[0] = (0, 0)
        for end in 1...letters.count {
            for start in max(0, end - 30)..<end where whole || end - start < letters.count {
                guard let before = best[start], let cost = cost(String(letters[start..<end])) else { continue }
                if best[end] == nil || before.cost + cost < best[end]!.cost { best[end] = (before.cost + cost, start) }
            }
        }
        guard best[letters.count] != nil else { return nil }
        var parts: [String] = []
        var end = letters.count
        while end > 0 {
            let start = best[end]!.from
            parts.insert(String(letters[start..<end]), at: 0)
            end = start
        }
        return parts
    }
}

enum ContentsBuilder {
    // MARK: Rows

    /// Pieces on one baseline (their middles closer than half the smaller height) joined left to right.
    static func rows(from pieces: [ContentsPiece]) -> [ContentsRow] {
        let sorted = pieces.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.rect.isEmpty }
            .sorted { $0.rect.midY > $1.rect.midY }
        var groups: [[ContentsPiece]] = []
        for piece in sorted {
            if let index = groups.firstIndex(where: { group in group.contains { abs($0.rect.midY - piece.rect.midY) < min($0.rect.height, piece.rect.height) / 2 } }) {
                groups[index].append(piece)
            } else {
                groups.append([piece])
            }
        }
        return groups.map { group in
            let ordered = group.sorted { $0.rect.minX < $1.rect.minX }
            let text = ordered.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " ")
            let rect = ordered.dropFirst().reduce(ordered[0].rect) { $0.union($1.rect) }
            return ContentsRow(text: text, rect: rect)
        }.sorted { $0.rect.midY > $1.rect.midY }
    }

    // MARK: Words run together

    /// Ligatures as plain letters (ﬁ → fi, ﬀ → ff): titles read and compare better.
    static func plainLetters(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0xFB00...0xFB06).contains($0.value) }) else { return text }
        var plain = ""
        for character in text {
            if let scalar = character.unicodeScalars.first, (0xFB00...0xFB06).contains(scalar.value) {
                plain += String(character).precomposedStringWithCompatibilityMapping
            } else {
                plain.append(character)
            }
        }
        return plain
    }

    /// The runs of letters in a text, in order ("Yang–Mills gauge" → Yang, Mills, gauge).
    static func letterRuns(_ text: String) -> [Substring] {
        text.split { !$0.isLetter }
    }

    /// How many small letters (at least) must come before a capital inside a run for it to start a new word there
    /// ("theAdS" → "the AdS", "PartI" → "Part I"; not "AdS", "McDonald").
    static let smallBeforeCapital = 2

    /// Whether a Contents row's words look run together. A PDF holds no spaces between words, only gaps, and each
    /// reader guesses the spaces from them: PDFKit misses the narrow ones of a condensed font (Freedman–Van Proeyen's
    /// chapter titles in Myriad Pro Bold Condensed: 1.7pt, where Times gets 2.5pt), giving
    /// "Scalarfieldtheoryanditssymmetries". A run of 15+ letters, or one with a capital after small letters inside
    /// ("TheDiracfield", "PartI"; not "AdS", "McDonald", "NaCl").
    static func looksRunTogether(_ text: String) -> Bool {
        letterRuns(plainLetters(text)).contains { run in run.count >= 15 || capitalStarts(run).count > 1 }
    }

    /// A run cut where a capital follows small letters ("TheDiracfield" → The, Diracfield).
    static func capitalStarts(_ run: Substring) -> [Substring] {
        var pieces: [Substring] = []
        var start = run.startIndex, small = 0
        for index in run.indices {
            let character = run[index]
            if character.isUppercase, small >= smallBeforeCapital, index > start {
                pieces.append(run[start..<index])
                start = index
            }
            small = character.isLowercase ? small + 1 : 0
        }
        pieces.append(run[start...])
        return pieces
    }

    /// The row with its run-together words split by the book's own words (`BookWords`): a run that is a word of the
    /// book (or one with an ending or a beginning added) stays; else it's cut where a capital follows small letters,
    /// and each piece of 7+ letters that isn't a word is split into the likeliest words ("Wick’stheorem": after the
    /// apostrophe's "s"). A space also goes after a colon or a bracket closing before a letter, before a bracket opening
    /// after a word (not "so(N)"), and after a number before a word ("2Lorentz", "N=2Unitary", "8O(N)"). Other
    /// characters stay as they are.
    static func spaced(_ text: String, words: BookWords) -> String {
        var marked = plainLetters(text)
        for (expression, template) in gluedPunctuation {
            marked = expression.stringByReplacingMatches(in: marked, range: NSRange(location: 0, length: (marked as NSString).length),
                                                         withTemplate: template)
        }
        func split(_ piece: Substring) -> String? {
            let lower = piece.lowercased()
            guard piece.count >= 7, lower.count == piece.count, !words.isWordLike(lower),
                  let parts = words.split(lower), parts.count >= 2 else { return nil }
            var cut: [String] = []
            var start = piece.startIndex
            for part in parts {
                let end = piece.index(start, offsetBy: part.count)
                cut.append(String(piece[start..<end]))
                start = end
            }
            return cut.joined(separator: " ")
        }
        var result = ""
        var run = ""
        func flush() {
            defer { run = "" }
            guard !run.isEmpty else { return }
            if words.isWordLike(run.lowercased()) { result += run; return }
            if let last = result.last, "’'".contains(last), run.first == "s", run.count > 4 {
                let rest = Substring(run).dropFirst()
                if words.isWordLike(rest.lowercased()) { result += "s " + rest; return }
                if let split = split(rest) { result += "s " + split; return }
            }
            result += capitalStarts(Substring(run)).map { split($0) ?? String($0) }.joined(separator: " ")
        }
        for character in marked {
            if character.isLetter { run.append(character) } else { flush(); result.append(character) }
        }
        flush()
        return result
    }

    private static let gluedPunctuation: [(NSRegularExpression, String)] = [
        (regex(#"^([0-9]{1,3}(?:\.[0-9]{1,3})*)(?=\p{Lu}\()"#), "$1 "),
        (regex(#"(?<=[0-9])(?=\p{Lu}\p{Ll})"#), " "),
        (regex(#":(?=\p{L})"#), ": "),
        (regex(#"\)(?=\p{L})"#), ") "),
        (regex(#"(?<=\p{Ll}{5})\("#), " ("),
        (regex(#"(?<=\b(?:[Tt]he|and|of|in|for|with|on|to))\("#), " ("),
    ]

    // MARK: Finding the Contents pages

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)   // fixed patterns: a mistake shows in the checks at once
    }

    private static let heading = regex(#"^(?:table\s*of\s*)?c\s?o\s?n\s?t\s?e\s?n\s?t\s?s(?:\s*in\s*brief)?$|^(?:brief|detailed|short)\s*contents$"#)
    private static let runningHead = regex(#"^(?:[0-9ivxlc]{1,6}\s+)?contents(?:\s*\(continued\))?(?:\s+[0-9ivxlc]{1,6})?$"#)
    /// A page that starts with one of these headings (the whole row) is past the Contents ("Preface xx" is a row of it).
    private static let stopHeading = regex(#"^(?:list\s*of\s*(?:figures|tables|illustrations|symbols)|preface|foreword|acknowledge?ments?|about\s*the\s*authors?)$"#)

    /// Whether a row is a Contents page's heading ("Contents", "C O N T E N T S", "Table of Contents").
    static func isContentsHeading(_ text: String) -> Bool {
        matches(heading, text.lowercased().trimmingCharacters(in: .whitespaces))
    }

    /// Whether a row is a Contents running head ("x Contents", "Contents xi", "Contents (continued)").
    static func isRunningHead(_ text: String) -> Bool {
        matches(runningHead, text.lowercased().trimmingCharacters(in: .whitespaces))
    }

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// How many of a page's rows look like Contents rows (a number first, or a page number last).
    static func entryLikeRows(_ rows: [ContentsRow]) -> Int {
        rows.filter { row in
            let entry = parse(row.text, x: row.rect.minX, contentsPage: 0)
            return entry != nil && (entry!.number != nil || !entry!.pageOptions.isEmpty || entry!.romanPage != nil)
        }.count
    }

    /// The Contents pages among the first pages' rows: each run starts at a page with a Contents heading near its top
    /// and goes on while pages still look like Contents (a running head, or a fifth of their rows entry-like, at
    /// least 3) and don't start with a stop heading ("List of Figures", "Preface"…). Of several runs (a brief and a
    /// detailed Contents), the one with more entry-like rows. `first`: the page in view, tried first.
    static func contentsPages(_ pages: [(index: Int, rows: [ContentsRow])], first: Int? = nil) -> [Int] {
        var runs: [[Int]] = []
        var current: [Int] = []
        var counts: [Int: Int] = [:]
        for (index, rows) in pages {
            let top = rows.prefix(6).map(\.text)
            let likeRows = entryLikeRows(rows)
            counts[index] = likeRows
            let starts = top.contains(where: isContentsHeading) && likeRows >= 3
            let stops = top.prefix(3).contains { matches(stopHeading, $0.lowercased().trimmingCharacters(in: .whitespaces)) } && !starts
            if starts {
                if !current.isEmpty { runs.append(current) }
                current = [index]
            } else if !current.isEmpty, !stops,
                      top.contains(where: isRunningHead) || (likeRows >= 3 && likeRows * 5 >= rows.count) {
                current.append(index)
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
        }
        if !current.isEmpty { runs.append(current) }
        if let first, let run = runs.first(where: { $0.contains(first) }) { return run }
        if let first, let rows = pages.first(where: { $0.index == first })?.rows, entryLikeRows(rows) >= 5 { return [first] }
        return runs.max { a, b in a.reduce(0) { $0 + (counts[$1] ?? 0) } < b.reduce(0) { $0 + (counts[$1] ?? 0) } } ?? []
    }

    // MARK: Reading the rows

    private static let bareRoman = regex(#"^[ivxlc]{1,7}$"#)
    private static let leaders = regex(#"(?:\s*[.·…]){2,}\s*"#)
    private static let pageWord = regex(#"(?i)\s+(?:page|pages|p\.|pp\.)$"#)
    private static let trailingPage = regex(#"\s((?:[0-9]{1,4})(?:\s[0-9]{1,2})?|[ivxlc]{1,7})\s*$"#)
    private static let lead = regex(#"^(?:(Part|PART|Chapter|CHAPTER|Appendix|APPENDIX|Lecture|LECTURE)\s+)?((?:[0-9LlI]{1,3}(?:\s?\.\s?[0-9]{1,3})+|[0-9]{1,3}|[A-Z](?:\.[0-9]{1,3})*|[IVXL]{1,5})(?:\s?[.:)])?)\s+(.*)$"#)

    /// One Contents row read: its number, title and printed page. Nil for a row that is no entry at all (the heading,
    /// a running head, a bare page number).
    static func parse(_ raw: String, x: CGFloat, contentsPage: Int) -> PrintedEntry? {
        let plain = plainLetters(raw)
        var text = leaders.stringByReplacingMatches(in: plain, range: NSRange(location: 0, length: (plain as NSString).length),
                                                    withTemplate: " ")
        text = text.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespaces)
        // A maths mark drawn after the page number ("Drift 179 ⃗": the arrow over the E) hides it.
        while let last = text.unicodeScalars.last, !last.properties.isAlphabetic, !CharacterSet.decimalDigits.contains(last),
              last.properties.generalCategory != .closePunctuation, last != "." {
            text = String(text.unicodeScalars.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        guard !text.isEmpty, !isContentsHeading(text), !isRunningHead(text) else { return nil }
        // A bare page number (its title came as another piece, on another baseline): no entry.
        guard !text.allSatisfy({ $0.isNumber || $0 == " " }), !matches(bareRoman, text.lowercased()) else { return nil }
        var pageOptions: [Int] = [], roman: String?
        let ns = text as NSString
        if let match = trailingPage.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            let page = ns.substring(with: match.range(at: 1))
            if page.first?.isNumber == true {
                let parts = page.split(separator: " ").map(String.init)
                if parts.count == 2, let joined = Int(parts.joined()), let last = Int(parts[1]) {
                    pageOptions = [joined, last]   // "5 0": 50, or a title ending in "5" on page 0
                } else if let single = Int(page) {
                    pageOptions = [single]
                }
            } else {
                roman = page
            }
            text = ns.substring(to: match.range.location).trimmingCharacters(in: .whitespaces)
            // "Preface page xv": the word belongs to the page number, not the title.
            let word = pageWord.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            if let word, word.range.location > 0 { text = (text as NSString).substring(to: word.range.location) }
        }
        guard !text.isEmpty else { return nil }   // a bare page number (its title is on another piece)
        // Nothing but marks left ("– i –", Tong's page footer on his Contents pages, read as "–" on page i): no entry.
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        var number: String?, word: String?, title = text
        let tns = text as NSString
        if let match = lead.firstMatch(in: text, range: NSRange(location: 0, length: tns.length)) {
            let rest = tns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespaces)
            var found = tns.substring(with: match.range(at: 2))
            let roman = found.allSatisfy { "IVXL".contains($0) }
            if match.range(at: 1).location != NSNotFound { word = tns.substring(with: match.range(at: 1)) }
            // A lone capital or roman numeral starts a title too ("A Short History", "I Introduction"…): only with a
            // word before it ("Part II", "Appendix A") or a dot after it ("A.1").
            let plainLetter = found.count == 1 && found.first!.isLetter && word == nil
            if !rest.isEmpty, !(plainLetter && !found.contains(".")), !(roman && word == nil && found.count > 1 && !found.contains(".")) {
                found = found.replacingOccurrences(of: " ", with: "")
                while found.last.map({ ".:)".contains($0) }) == true { found.removeLast() }
                // OCR reads "1.2" as "L.2" or "l.2" or "I.2".
                if found.contains("."), let first = found.first, "LlI".contains(first) { found = "1" + found.dropFirst() }
                number = found
                title = rest
            }
        }
        return PrintedEntry(number: number, title: title, pageOptions: pageOptions, romanPage: roman, level: 0,
                            x: x, contentsPage: contentsPage, word: word)
    }

    /// The entries of the Contents rows (in reading order, pages in order): a row without a page number continues the
    /// title before it while that one has no page yet (a wrapped title; not past `maxTitle` characters), else it's a
    /// summary line and dropped; a numbered row always starts an entry. Levels follow.
    static let maxTitle = 110

    /// A Contents without page numbers (an e-book's, whose rows were links): under this share of its entries have one.
    /// Then a number read as a page ("1 Kinematics, Part 1") goes back into its title, and the headings are found in
    /// order through the book (`ContentsReading`).
    static let pagedShare = 0.3

    static func hasPageNumbers(_ entries: [PrintedEntry]) -> Bool {
        Double(entries.filter { !$0.pageOptions.isEmpty || $0.romanPage != nil }.count) >= Double(entries.count) * pagedShare
    }

    static func entries(from pages: [(index: Int, rows: [ContentsRow])]) -> [PrintedEntry] {
        var found: [PrintedEntry] = []
        for (index, rows) in pages {
            for row in rows {
                guard var entry = parse(row.text, x: row.rect.minX, contentsPage: index) else { continue }
                entry.rect = row.rect
                let hasPage = !entry.pageOptions.isEmpty || entry.romanPage != nil
                if entry.number == nil, entry.word == nil, var last = found.last,
                   last.pageOptions.isEmpty, last.romanPage == nil, last.contentsPage == index {
                    // Continues the title before it (a wrapped title), if that stays a title's length.
                    if last.title.count + entry.title.count + 1 <= maxTitle {
                        last.title += " " + entry.title
                        last.pageOptions = entry.pageOptions
                        last.romanPage = entry.romanPage
                        last.rect = last.rect.union(row.rect)
                        found[found.count - 1] = last
                    }
                    continue
                }
                if entry.number == nil, entry.word == nil, !hasPage { continue }   // a summary line
                found.append(entry)
            }
        }
        if !hasPageNumbers(found) {
            for index in found.indices {
                if let page = found[index].pageOptions.first { found[index].title += " \(page)" }
                if let roman = found[index].romanPage { found[index].title += " " + roman }
                found[index].pageOptions = []
                found[index].romanPage = nil
            }
        } else {
            choosePages(&found)
        }
        assignLevels(&found)
        return found
    }

    /// Printed pages only go up through a Contents list: the longest sequence of pages that never goes down is kept
    /// (a misread number can't cut off everything after it); an entry out of it takes its other reading ("5 0": 50 or
    /// 0) if that fits between its neighbours, else loses its page (a running head's or a summary line's number).
    static func choosePages(_ entries: inout [PrintedEntry]) {
        let withPage = entries.indices.filter { !entries[$0].pageOptions.isEmpty }
        let kept = Set(ReferenceFinder.longestRising(withPage.map { [Double(entries[$0].pageOptions[0])] }).map { withPage[$0] })
        for (position, index) in withPage.enumerated() {
            let options = entries[index].pageOptions
            if kept.contains(index) { entries[index].pageOptions = [options[0]]; continue }
            let before = withPage[..<position].last { kept.contains($0) }.map { entries[$0].pageOptions[0] } ?? 0
            let after = withPage[(position + 1)...].first { kept.contains($0) }.map { entries[$0].pageOptions[0] } ?? Int.max
            entries[index].pageOptions = options.dropFirst().first { $0 >= before && $0 <= after }.map { [$0] } ?? []
        }
    }

    /// Levels: dotted numbers give them (3 → 1, 3.4 → 2, 3.4.1 → 3; "Part" rows 0); a row without a number takes the
    /// level of the numbered row nearest in indent (Preface, Problems, Bibliography), top level if none.
    static func assignLevels(_ entries: inout [PrintedEntry]) {
        var byIndent: [(x: CGFloat, level: Int)] = []
        let hasParts = entries.contains { ($0.word ?? "").lowercased() == "part" }
        for index in entries.indices {
            let entry = entries[index]
            if (entry.word ?? "").lowercased() == "part" {
                entries[index].level = 0
            } else if let number = entry.number {
                entries[index].level = number.split(separator: ".").count - (hasParts ? 0 : 1)
                byIndent.append((entry.x, entries[index].level))
            }
        }
        for index in entries.indices where entries[index].number == nil && (entries[index].word ?? "").lowercased() != "part" {
            let x = entries[index].x
            entries[index].level = byIndent.min { abs($0.x - x) < abs($1.x - x) }.flatMap { abs($0.x - x) < 8 ? $0.level : nil }
                ?? (hasParts ? 1 : 0)
        }
    }

    // MARK: Printed pages → file pages

    /// A roman page number's value ("xvii" → 17), nil if it isn't one.
    static func romanValue(_ text: String) -> Int? {
        let values: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        let digits = text.lowercased().compactMap { values[$0] }
        guard !digits.isEmpty, digits.count == text.count else { return nil }
        var total = 0
        for (index, digit) in digits.enumerated() {
            total += index + 1 < digits.count && digit < digits[index + 1] ? -digit : digit
        }
        return total
    }

    /// Text folded for comparing titles: letters and digits only, lowercased, accents and ligatures undone.
    static func fold(_ text: String) -> String {
        // Compatibility forms first: ligatures (ﬁ → fi), subscripts and superscripts (Z₂ → Z2), full-width letters.
        let plain = text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var kept = String.UnicodeScalarView()
        for scalar in plain.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .lowercaseLetter, .uppercaseLetter, .titlecaseLetter, .otherLetter, .decimalNumber: kept.append(scalar)
            default: break   // spaces, punctuation, symbols, combining marks (a vector's arrow)
            }
        }
        return String(kept)
    }

    /// How many characters of a title are compared (a long title is often cut or wrapped in one place or the other).
    static let titleKey = 24

    static func key(_ title: String) -> String { String(fold(title).prefix(titleKey)) }

    /// The file page of each entry: by the PDF's page labels or by one offset, whichever finds more titles in their
    /// pages' text (`pageText(index)`, folded). Roman pages go through the labels only. Nil where neither gives one.
    static func filePages(_ entries: [PrintedEntry], labels: [String?], pageCount: Int,
                          foldedText: (Int) -> String) -> [Int?] {
        func hits(_ pages: [Int?]) -> Int {
            zip(entries, pages).filter { entry, page in
                guard let page, page >= 0, page < pageCount else { return false }
                let title = key(entry.title)
                return title.count >= 4 && foldedText(page).contains(title)
            }.count
        }
        var byLabel: [String: Int] = [:]
        for (index, label) in labels.enumerated() { if let label, byLabel[label.lowercased()] == nil { byLabel[label.lowercased()] = index } }
        let hasLabels = labels.enumerated().contains { index, label in label != nil && label != "\(index + 1)" }
        let viaLabels: [Int?] = entries.map { entry in
            if let page = entry.pageOptions.first { return byLabel["\(page)"] }
            if let roman = entry.romanPage { return byLabel[roman.lowercased()] }
            return nil
        }
        // Offsets from 0 to 80 pages of front matter, tried on a sample of entries first (quick), then all.
        let sample = Array(entries.indices).filter { !entries[$0].pageOptions.isEmpty }
        func offsetPages(_ offset: Int) -> [Int?] {
            entries.map { entry in entry.pageOptions.first.map { $0 - 1 + offset } }
        }
        var best = 0, bestHits = -1
        for offset in -5...80 {
            let pages = offsetPages(offset)
            let found = sample.filter { index in
                guard let page = pages[index], page >= 0, page < pageCount else { return false }
                let title = key(entries[index].title)
                return title.count >= 4 && foldedText(page).contains(title)
            }.count
            if found > bestHits { (best, bestHits) = (offset, found) }
        }
        var byOffset = offsetPages(best)
        // Roman pages: the labels if any.
        for index in entries.indices where entries[index].romanPage != nil { byOffset[index] = viaLabels[index] }
        guard hasLabels else { return byOffset }
        return hits(viaLabels) >= hits(byOffset) ? viaLabels : byOffset
    }

    // MARK: Finding each heading

    /// Whether a row of a page is `entry`'s heading: its folded text (without a leading number) starts with the
    /// title's, or (a wrapped heading) the title's starts with the row's, at least 10 characters; OCR, or a typo in
    /// the Contents ("TENSOR AND" for "TENSORS AND"), may differ by a few letters (`similar`, a letter more or less).
    /// Never a row whose number goes on past the entry's ("14.1 Bessel…" isn't chapter 14's heading).
    static func isHeading(_ row: String, of entry: PrintedEntry) -> Bool {
        let title = key(entry.title)
        guard title.count >= 3 else { return false }
        var text = fold(row)
        let number = entry.number.map(fold) ?? ""
        let word = entry.word.map(fold) ?? ""
        var longerNumber = false
        for prefix in [word + number, "chapter" + number, "section" + number, number, word] where !prefix.isEmpty && text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            longerNumber = !number.isEmpty && prefix.hasSuffix(number) && text.first?.isNumber == true
            break
        }
        if text.hasPrefix(title) { return true }   // "2.3.1 3D electron gases": the title itself starts with a digit
        if text.count >= 10, title.hasPrefix(text) { return true }
        if longerNumber { return false }
        return [title.count - 1, title.count, title.count + 1].contains { similar(String(text.prefix($0)), title) }
    }

    /// A page's own heading at its top, with its page number ("1130 Chapter 23 Probability and Statistics",
    /// "23.1 Probability: Definitions 1129"): a row in the top `pageHeadShare` that starts or ends with a number
    /// within `pageHeadReach` of the entry's printed page (not the entry's own number: "CHAPTER 23"). Some books'
    /// reach below the band no heading is taken from (Arfken's, to 6.7% of the page).
    static let pageHeadShare: CGFloat = 0.15
    static let pageHeadReach = 40

    static func isPageHead(_ row: ContentsRow, of entry: PrintedEntry, box: CGRect) -> Bool {
        guard let printed = entry.pageOptions.first, row.rect.maxY > box.maxY - pageHeadShare * box.height else { return false }
        let words = row.text.split(separator: " ")
        return [words.first, words.last].compactMap { $0 }.contains { word in
            guard let value = Int(word.filter { $0 != "," }) else { return false }
            return "\(value)" != entry.number && abs(value - printed) <= pageHeadReach
        }
    }

    /// Two folded strings of 10+ characters differing in at most a tenth of their letters (OCR's slips).
    static func similar(_ a: String, _ b: String) -> Bool {
        guard a.count >= 10, b.count >= 10 else { return false }
        let x = Array(a), y = Array(b)
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[y.count] * 10 <= max(x.count, y.count)
    }

    /// The share of a page's height at its top that holds running heads: a heading isn't taken from there.
    static let runningHeadShare: CGFloat = 0.06

    /// `entry`'s heading among a page's rows: a row matching its title that starts with its number ("1.3 Probability"),
    /// or is in type taller than the page's usual, or is short (the title alone, maybe with its number on another
    /// line; not a sentence that starts with its words: "Probability of getting…"). Of those, the tallest type,
    /// then the nearest the top; never a row wholly in the top band (a running head; a big heading reaches below it)
    /// nor a page's own heading with its page number (`isPageHead`).
    static func heading(of entry: PrintedEntry, in rows: [ContentsRow], box: CGRect) -> ContentsRow? {
        let usual = medianHeight(rows)
        let titleLength = fold(entry.label).count
        let number = entry.number.map(fold) ?? ""
        // A big heading set on two lines ("TENSORS AND" / "DIFFERENTIAL FORMS") is also tried as one row.
        var tried = rows
        for (upper, lower) in zip(rows, rows.dropFirst())
        where upper.rect.height > usual * 1.15 && lower.rect.height > usual * 1.15 && upper.rect.minY - lower.rect.maxY < upper.rect.height {
            tried.append(ContentsRow(text: upper.text + " " + lower.text, rect: upper.rect.union(lower.rect)))
        }
        let candidates = tried.filter { row in
            guard row.rect.minY < box.maxY - runningHeadShare * box.height, !isPageHead(row, of: entry, box: box),
                  isHeading(row.text, of: entry) else { return false }
            let folded = fold(row.text)
            let numbered = !number.isEmpty && (folded.hasPrefix(number) || folded.hasPrefix(fold(entry.word ?? "") + number))
            let taller = row.rect.height > usual * 1.15
            let short = folded.count <= titleLength + 8
            return numbered || taller || short
        }
        return candidates.max { a, b in
            let strongA = isStrong(a, of: entry, box: box), strongB = isStrong(b, of: entry, box: box)
            if strongA != strongB { return strongB }
            return abs(a.rect.height - b.rect.height) > 0.5 ? a.rect.height < b.rect.height : a.rect.maxY < b.rect.maxY
        }
    }

    /// A heading row that can only be the entry's: a numbered entry's, short and starting with its number ("4.6 The
    /// Parafermions"; not "• The parafermions feature…", tall only from the formulas on its line).
    /// The search takes one of these from any page near the entry's before a weaker match; never from a page's top.
    static func isStrong(_ row: ContentsRow, of entry: PrintedEntry, box: CGRect) -> Bool {
        // The top of a page holds its own heading as often as not, its page number misread by OCR ("5.2 Hydrogen 1 167",
        // a speck above it).
        row.rect.maxY < box.maxY - pageHeadShare * box.height && isStrong(row, of: entry)
    }

    static func isStrong(_ row: ContentsRow, of entry: PrintedEntry) -> Bool {
        // An entry without a number ("References", "Problems") has no strong heading: its title alone is too common.
        guard let number = entry.number.map(fold), !number.isEmpty else { return false }
        let folded = fold(row.text)
        guard folded.count <= fold(entry.label).count + 8 else { return false }
        return folded.hasPrefix(number) || folded.hasPrefix(fold(entry.word ?? "") + number) || folded.hasPrefix("chapter" + number)
    }

    /// The usual height of a page's rows (its body text).
    static func medianHeight(_ rows: [ContentsRow]) -> CGFloat {
        let heights = rows.map(\.rect.height).sorted()
        return heights.isEmpty ? 0 : heights[heights.count / 2]
    }

    // MARK: Merging with the PDF's own

    /// A title that can't be right: no letters, no spaces in a long run of letters and digits ("CBO9780511721700.003"),
    /// or a file's name ("chapter3.tex", "lec_04").
    static func isJunkTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.contains(where: \.isLetter) else { return true }
        let lower = trimmed.lowercased()
        if [".pdf", ".tex", ".dvi", ".ps", ".doc"].contains(where: lower.hasSuffix) || lower.contains("_") { return true }
        let digits = trimmed.filter(\.isNumber).count
        return !trimmed.contains(" ") && trimmed.count >= 10 && digits * 3 >= trimmed.count
    }

    /// Whether a PDF's own table of contents is worth keeping: it has entries, most of them with real titles (Le Bellac's
    /// 16 entries are 14 named "CBO9780511721700.003"…, then Lookup's from the headings takes its place).
    static func isUsableOwn(_ own: [OwnEntry]) -> Bool {
        !own.isEmpty && own.filter { isJunkTitle($0.title) }.count * 2 < own.count
    }

    /// How far (page points) an entry may go from its heading and still be right.
    static let rightDistance: CGFloat = 60

    /// The PDF's own table of contents merged with the one made from the printed Contents: each made entry is matched
    /// to an own entry by title (folded, numbers aside) near its page, or by place when the own title is junk. A match
    /// going to the same page and near the heading stays as it is; one going elsewhere, or with a junk title, is fixed
    /// (Lookup's place, and title if junk), unless its page holds its title (`onItsPage`: then it's right); a made
    /// entry without a match (and with a page) is added under its parent (the match of its
    /// made parent), after the entries before it; own entries without a match stay where they are.
    static func merge(made: [MadeEntry], own: [OwnEntry], onItsPage: (OwnEntry) -> Bool = { _ in false }) -> MergedContents {
        final class Node {
            var title: String
            var page: Int?
            var point: CGPoint?
            var origin: MergedContents.Entry.Origin
            var children: [Node] = []
            weak var parent: Node?
            init(_ title: String, _ page: Int?, _ point: CGPoint?, _ origin: MergedContents.Entry.Origin) {
                self.title = title; self.page = page; self.point = point; self.origin = origin
            }
        }
        // The own tree.
        let root = Node("", nil, nil, .own)
        var ownNodes: [Node] = []
        var stack: [(depth: Int, node: Node)] = [(-1, root)]
        for entry in own {
            let node = Node(entry.title, entry.page, entry.point, .own)
            while let last = stack.last, last.depth >= entry.depth { stack.removeLast() }
            let parent = stack.last?.node ?? root
            parent.children.append(node)
            node.parent = parent
            stack.append((entry.depth, node))
            ownNodes.append(node)
        }
        func bareKey(_ title: String) -> String {
            var folded = fold(title)
            while let first = folded.first, first.isNumber { folded.removeFirst() }   // "11nonrelativistic" → "nonrel…"
            for word in ["chapter", "section", "part", "appendix", "lecture"] where folded.hasPrefix(word) {
                folded = String(folded.dropFirst(word.count))
                while let first = folded.first, first.isNumber { folded.removeFirst() }
            }
            return String(folded.prefix(titleKey))
        }
        var matchOf: [Int: Node] = [:]   // made index → own node
        var used = Set<ObjectIdentifier>()
        var added = 0, fixed = 0
        for (index, entry) in made.enumerated() {
            let key = bareKey(entry.title)
            guard key.count >= 3 else { continue }
            let candidates = ownNodes.filter { node in
                guard !used.contains(ObjectIdentifier(node)) else { return false }
                let own = bareKey(node.title)
                return own.count >= 3 && (own.hasPrefix(key) || key.hasPrefix(own) || similar(own, key))
            }
            let near = candidates.min { a, b in abs((a.page ?? -999) - (entry.page ?? 0)) < abs((b.page ?? -999) - (entry.page ?? 0)) }
            if let node = near {
                matchOf[index] = node
                used.insert(ObjectIdentifier(node))
            } else if let page = entry.page, let junk = ownNodes.first(where: { node in
                !used.contains(ObjectIdentifier(node)) && isJunkTitle(node.title) && node.page == page }) {
                matchOf[index] = junk
                used.insert(ObjectIdentifier(junk))
            }
        }
        // Fix what's wrong: a junk title; a place whose page doesn't hold the title (an entry whose page does is right,
        // whatever Lookup found).
        var ownByNode: [ObjectIdentifier: OwnEntry] = [:]
        for (node, entry) in zip(ownNodes, own) { ownByNode[ObjectIdentifier(node)] = entry }
        for (index, node) in matchOf {
            let entry = made[index]
            var changed = false
            let junk = isJunkTitle(node.title)
            if junk { node.title = entry.title; changed = true }
            let right = !junk && ownByNode[ObjectIdentifier(node)].map(onItsPage) == true
            if !right, entry.found, let page = entry.page {
                let samePage = node.page == page
                let close = node.point.map { point in entry.point.map { abs($0.y - point.y) <= rightDistance } ?? true } ?? true
                if !samePage || !close {
                    node.page = page
                    node.point = entry.point
                    changed = true
                }
            }
            if changed { node.origin = .fixed; fixed += 1 }
        }
        // Add what's missing, under its parent.
        var madeNodes: [Int: Node] = [:]
        for (index, node) in matchOf { madeNodes[index] = node }
        func order(_ a: Node, before b: Node) -> Bool {
            let pa = a.page ?? Int.max, pb = b.page ?? Int.max
            if pa != pb { return pa < pb }
            return (a.point?.y ?? .infinity) > (b.point?.y ?? .infinity)
        }
        // Right after the entry before it at its level (its previous sibling in the printed Contents), wherever that
        // ended up; with none, under its parent (by page); with neither, at the top (by page).
        for (index, entry) in made.enumerated() where matchOf[index] == nil && entry.page != nil {
            let node = Node(entry.title, entry.page, entry.found ? entry.point : nil, .added)
            var sibling: Int?, parentIndex: Int?
            var look = index - 1
            while look >= 0 {
                if made[look].level < entry.level { parentIndex = look; break }
                if made[look].level == entry.level, sibling == nil, madeNodes[look] != nil { sibling = look }
                look -= 1
            }
            if let sibling, let before = madeNodes[sibling], let parent = before.parent,
               let at = parent.children.firstIndex(where: { $0 === before }) {
                parent.children.insert(node, at: at + 1)
                node.parent = parent
            } else {
                let parent = parentIndex.flatMap { madeNodes[$0] } ?? root
                let at = parent.children.firstIndex { order(node, before: $0) } ?? parent.children.count
                parent.children.insert(node, at: at)
                node.parent = parent
            }
            madeNodes[index] = node
            added += 1
        }
        var entries: [MergedContents.Entry] = []
        func flatten(_ node: Node, _ depth: Int) {
            for child in node.children {
                entries.append(.init(title: child.title, depth: depth, page: child.page, point: child.point, origin: child.origin))
                flatten(child, depth + 1)
            }
        }
        flatten(root, 0)
        return MergedContents(entries: entries, added: added, fixed: fixed)
    }
}
