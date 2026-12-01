import AppKit
import SwiftMath

// LaTeX math in notes and bookmark names: `$…$` (in a line) and `$$…$$` (on its own), also `\(…\)` and `\[…\]`.
// The text is split into text and math (`MathText.segments`, pure), the owner's shortcuts are expanded
// (`MathShortcuts`, pure), and each formula is typeset by SwiftMath (Sources/SwiftMath, Latin Modern Math) into a
// picture placed on the text's baseline (`MathText.attributed`). A formula SwiftMath can't read goes to an installed
// TeX if there is one (`TeXFallback`), else shows as typed, dimmer. Nothing is loaded until a formula is first shown.

/// A piece of a note: plain text, or math (without its delimiters).
enum MathSegment: Equatable, Sendable {
    case text(String)
    case math(String, display: Bool)
}

enum MathText {
    /// Splits `string` into text and math. `\$` is a dollar sign. `$…$` counts only when the math doesn't start or end
    /// with a space, the closing `$` isn't followed by a digit, and no blank line comes between (pandoc's rule), so
    /// "costs $5 and $10" stays text. An unclosed delimiter is text.
    nonisolated static func segments(of string: String) -> [MathSegment] {
        let chars = Array(string)
        var result: [MathSegment] = []
        var text = ""
        func flush() {
            if !text.isEmpty { result.append(.text(text)); text = "" }
        }
        func emit(_ math: String, display: Bool) {
            flush()
            result.append(.math(math, display: display))
        }
        /// Index of `close` (as characters) at or after `from`, not escaped by a backslash.
        func find(_ close: [Character], from: Int) -> Int? {
            var j = from
            while j + close.count <= chars.count {
                if Array(chars[j..<j + close.count]) == close { return j }   // (`\)` and `\]` start with a backslash)
                if chars[j] == "\\" { j += 2; continue }   // an escaped character (\$, \\) is never a delimiter
                j += 1
            }
            return nil
        }
        var i = 0
        while i < chars.count {
            let c = chars[i], next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if c == "\\", next == "$" { text.append("$"); i += 2; continue }
            if c == "\\", next == "(" || next == "[" {
                let display = next == "["
                if let end = find(display ? ["\\", "]"] : ["\\", ")"], from: i + 2), end > i + 2 {
                    emit(String(chars[(i + 2)..<end]), display: display)
                    i = end + 2
                    continue
                }
            }
            if c == "\\", let next { text.append(c); text.append(next); i += 2; continue }
            if c == "$", next == "$" {
                if let end = find(["$", "$"], from: i + 2),
                   !String(chars[(i + 2)..<end]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emit(String(chars[(i + 2)..<end]), display: true)
                    i = end + 2
                    continue
                }
                text.append("$$")
                i += 2
                continue
            }
            if c == "$", let next, !next.isWhitespace {
                // Only the next $ can close it, as in pandoc: if that one can't (a space before it, a digit after),
                // this $ is just a dollar sign ("costs $5 and $10, and $x$" keeps $x$ as the math).
                var closing: Int?
                if let end = find(["$"], from: i + 1), !String(chars[(i + 1)..<end]).contains("\n\n") {
                    let before = chars[end - 1], after: Character? = end + 1 < chars.count ? chars[end + 1] : nil
                    if end > i + 1, !before.isWhitespace, !(after?.isNumber ?? false), after != "$" { closing = end }
                }
                if let closing {
                    emit(String(chars[(i + 1)..<closing]), display: false)
                    i = closing + 1
                    continue
                }
            }
            text.append(c)
            i += 1
        }
        flush()
        return result
    }

    /// Whether `string` has any math in it.
    nonisolated static func hasMath(_ string: String) -> Bool {
        segments(of: string).contains { if case .math = $0 { true } else { false } }
    }

    /// The text as it would read without typesetting: the math's source, with its delimiters.
    nonisolated static func source(of segments: [MathSegment]) -> String {
        segments.map { segment in
            switch segment {
            case .text(let text): text
            case .math(let math, let display): display ? "$$\(math)$$" : "$\(math)$"
            }
        }.joined()
    }
}

// MARK: - Shortcuts

/// The owner's shortcuts, like \newcommand: `\abs{#1} = \left|#1\right|` or `\oiint = ∯`, one per line.
struct MathShortcuts: Equatable, Sendable {
    struct Definition: Equatable, Sendable {
        var name: String
        var arguments: Int
        var replacement: String
    }

    var definitions: [String: Definition] = [:]
    /// Lines that couldn't be read (1-based), to point out in Settings.
    var badLines: [Int] = []

    /// Pre-filled the first time: common `physics`-package commands, and a symbol SwiftMath has no command for.
    nonisolated static let defaultText = """
    \\abs{#1} = \\left|#1\\right|
    \\norm{#1} = \\left\\|#1\\right\\|
    \\dv{#1}{#2} = \\frac{d #1}{d #2}
    \\pdv{#1}{#2} = \\frac{\\partial #1}{\\partial #2}
    \\expval{#1} = \\langle #1 \\rangle
    \\comm{#1}{#2} = [#1, #2]
    \\oiint = ∯
    """

    /// Reads the setting: `\name{#1}…{#n} = replacement` or `\name = replacement`; blank lines and lines starting with
    /// `%` are skipped.
    nonisolated init(text: String) {
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("%") { continue }
            guard let definition = Self.parse(line) else { badLines.append(index + 1); continue }
            definitions[definition.name] = definition
        }
    }

    private nonisolated static func parse(_ line: String) -> Definition? {
        let chars = Array(line)
        guard chars.first == "\\" else { return nil }
        var i = 1
        var name = ""
        while i < chars.count, chars[i].isLetter { name.append(chars[i]); i += 1 }
        guard !name.isEmpty else { return nil }
        var arguments = 0
        while i < chars.count {
            if chars[i] == " " { i += 1; continue }
            guard chars[i] == "{", i + 3 < chars.count, chars[i + 1] == "#",
                  let number = chars[i + 2].wholeNumberValue, chars[i + 3] == "}", number == arguments + 1 else { break }
            arguments = number
            i += 4
        }
        while i < chars.count, chars[i] == " " { i += 1 }
        guard i < chars.count, chars[i] == "=" else { return nil }
        let replacement = String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces)
        return Definition(name: name, arguments: arguments, replacement: replacement)
    }

    /// `latex` with every shortcut replaced, its `{…}` arguments put in for `#1`…; a shortcut whose arguments aren't
    /// all there is left alone. At most `rounds` passes, so one that uses itself can't go on forever.
    nonisolated func expand(_ latex: String, rounds: Int = 10) -> String {
        guard !definitions.isEmpty else { return latex }
        var current = latex
        for _ in 0..<rounds {
            let next = expandOnce(current)
            if next == current { break }
            current = next
        }
        return current
    }

    private nonisolated func expandOnce(_ latex: String) -> String {
        let chars = Array(latex)
        var out = ""
        var i = 0
        while i < chars.count {
            guard chars[i] == "\\", i + 1 < chars.count else { out.append(chars[i]); i += 1; continue }
            var j = i + 1
            var name = ""
            while j < chars.count, chars[j].isLetter { name.append(chars[j]); j += 1 }
            guard !name.isEmpty, let definition = definitions[name] else {
                // Not a shortcut: copy the backslash and what follows it (a command, or one escaped character).
                let end = name.isEmpty ? min(i + 2, chars.count) : j
                out.append(contentsOf: chars[i..<end])
                i = end
                continue
            }
            var arguments: [String] = []
            var k = j
            while arguments.count < definition.arguments {
                while k < chars.count, chars[k] == " " { k += 1 }
                guard k < chars.count, chars[k] == "{", let close = Self.matchingBrace(chars, from: k) else { break }
                arguments.append(String(chars[(k + 1)..<close]))
                k = close + 1
            }
            guard arguments.count == definition.arguments else {
                out.append(contentsOf: chars[i..<j])
                i = j
                continue
            }
            var replacement = definition.replacement
            for (index, argument) in arguments.enumerated().reversed() {   // #10 before #1
                replacement = replacement.replacingOccurrences(of: "#\(index + 1)", with: argument)
            }
            // A command name right after a replacement ending in letters would run into it: keep them apart.
            if definition.arguments == 0, k < chars.count, chars[k].isLetter, replacement.last?.isLetter == true,
               replacement.hasPrefix("\\") {
                replacement += " "
            }
            out += replacement
            i = k
        }
        return out
    }

    /// The `}` that closes the `{` at `from`, skipping escaped braces.
    private nonisolated static func matchingBrace(_ chars: [Character], from: Int) -> Int? {
        var depth = 0
        var i = from
        while i < chars.count {
            switch chars[i] {
            case "\\": i += 1
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return i }
            default: break
            }
            i += 1
        }
        return nil
    }
}

// MARK: - Typesetting

@MainActor
enum MathRenderer {
    /// A typeset formula, ready to place on a baseline: its picture and size in points.
    final class Picture: NSObject {
        let image: NSImage
        let ascent: CGFloat
        let descent: CGFloat
        init(image: NSImage, ascent: CGFloat, descent: CGFloat) {
            self.image = image
            self.ascent = ascent
            self.descent = descent
        }
    }

    /// What couldn't be typeset by SwiftMath, with why (for a tooltip).
    struct Failure: Error {
        let message: String
    }

    private final class FailureBox: NSObject {
        let failure: Failure
        init(_ failure: Failure) { self.failure = failure }
    }

    private static let pictures: NSCache<NSString, Picture> = {
        let cache = NSCache<NSString, Picture>()
        cache.countLimit = 500
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    private static let failures = NSCache<NSString, FailureBox>()

    /// How many formulas SwiftMath has typeset (checks).
    private(set) static var typesetCount = 0

    /// Pixels per point for the pictures: the sharpest screen's.
    static var scale: CGFloat { NSScreen.screens.map(\.backingScaleFactor).max() ?? 2 }

    /// `latex` (shortcuts already expanded) typeset by SwiftMath at `size` points in `color`; a failure says why.
    static func picture(_ latex: String, size: CGFloat, color: NSColor, display: Bool) -> Result<Picture, Failure> {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let key = "\(display ? "D" : "T")|\(size)|\(srgb.redComponent),\(srgb.greenComponent),\(srgb.blueComponent),\(srgb.alphaComponent)|\(scale)|\(latex)" as NSString
        if let known = pictures.object(forKey: key) { return .success(known) }
        if let failed = failures.object(forKey: key) { return .failure(failed.failure) }
        typesetCount += 1
        switch LookupMath.render(latex, fontSize: size, color: srgb.cgColor, display: display, scale: scale) {
        case .success(let rendered):
            let image = NSImage(cgImage: rendered.image, size: NSSize(width: rendered.width, height: rendered.ascent + rendered.descent))
            let picture = Picture(image: image, ascent: rendered.ascent, descent: rendered.descent)
            pictures.setObject(picture, forKey: key, cost: rendered.image.bytesPerRow * rendered.image.height)
            return .success(picture)
        case .failure(let failure):
            let message = switch failure {
            case .unreadable(let why): why
            case .noFont: "The math font is missing."
            case .cantDraw: "This formula couldn't be drawn."
            }
            let failed = Failure(message: message)
            failures.setObject(FailureBox(failed), forKey: key)
            return .failure(failed)
        }
    }

    /// Forgets what was drawn (the colours or settings changed; checks).
    static func forget() {
        pictures.removeAllObjects()
        failures.removeAllObjects()
    }
}

extension MathText {
    /// Posted when something that changes how math shows changed: a TeX fallback picture arrived, or the math
    /// settings changed. Views showing math draw it again.
    static let didChange = Notification.Name("LookupMathDidChange")

    /// The math settings when math was last drawn (nil: none drawn yet, so nothing needs drawing again).
    @MainActor private static var drawnSettings: String?
    @MainActor private static var drawnTeXPath: String?
    @MainActor private static var currentSettings: String {
        [Preferences.typesetsMath ? "on" : "off", Preferences.mathUsesTeX ? "tex" : "-", Preferences.texPath ?? "",
         Preferences.texPackages, Preferences.mathShortcuts].joined(separator: "\u{1}")
    }

    /// Any setting changed (`Preferences.changed`): if a math one did since math was last drawn, whatever shows math
    /// draws it again (`didChange`). Another TeX chosen: it's looked for again and what the old one made is dropped.
    @MainActor static func settingsChanged() {
        guard let drawn = drawnSettings else { return }
        let now = currentSettings
        guard now != drawn else { return }
        drawnSettings = now
        if Preferences.texPath != drawnTeXPath {
            drawnTeXPath = Preferences.texPath
            TeXFallback.shared.lookAgain()
            TeXFallback.shared.forget()
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// The math picture's size relative to the text around it (Latin Modern looks smaller than the system font).
    static let sizeFactor: CGFloat = 1.12

    /// `string` as an attributed string in `font` and `color`, each formula a picture on the text's baseline (display
    /// math on a line of its own). With math typesetting off, or no math, just the text. A formula that can't be
    /// typeset (by SwiftMath, nor an installed TeX) shows as typed, in `failedColor`; `failures` collects why.
    /// `oneLine`: display math is set like inline math (a list row, a menu item). `maxHeight`: a taller formula is
    /// shown smaller, to fit (a row of fixed height).
    @MainActor
    static func attributed(_ string: String, font: NSFont, color: NSColor, failedColor: NSColor? = nil, oneLine: Bool = false,
                           maxHeight: CGFloat? = nil, failures: inout [String]) -> NSAttributedString {
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if drawnSettings == nil {
            drawnSettings = currentSettings
            drawnTeXPath = Preferences.texPath
        }
        guard Preferences.typesetsMath else { return NSAttributedString(string: string, attributes: plain) }
        let segments = segments(of: string)
        guard segments.contains(where: { if case .math = $0 { true } else { false } }) else {
            return NSAttributedString(string: string, attributes: plain)
        }
        let shortcuts = MathShortcuts(text: Preferences.mathShortcuts)
        let result = NSMutableAttributedString()
        var afterDisplay = false   // a display formula just ended its line
        for segment in segments {
            switch segment {
            case .text(var text):
                if afterDisplay, text.hasPrefix("\n") { text.removeFirst() }   // its own line break already ends it
                if !text.isEmpty { afterDisplay = false }   // (nothing left: the display's line break may end the note)
                result.append(NSAttributedString(string: text, attributes: plain))
            case .math(let latex, let shownAsDisplay):
                let display = shownAsDisplay && !oneLine
                let expanded = shortcuts.expand(latex)
                let size = font.pointSize * sizeFactor
                var picture: MathRenderer.Picture?
                switch MathRenderer.picture(expanded, size: size, color: color, display: display) {
                case .success(let typeset):
                    picture = typeset
                case .failure(let why):
                    if Preferences.mathUsesTeX, let fallback = TeXFallback.shared.picture(expanded, size: size, color: color,
                                                                                          display: display, font: font) {
                        picture = fallback
                    } else {
                        failures.append(why.message)
                    }
                }
                if display, result.length > 0, !result.string.hasSuffix("\n") {
                    result.append(NSAttributedString(string: "\n", attributes: plain))
                }
                if let picture {
                    let attachment = NSTextAttachment()
                    attachment.image = picture.image
                    let size = picture.image.size
                    let shrink = maxHeight.map { min(1, $0 / max(1, size.height)) } ?? 1
                    attachment.bounds = NSRect(x: 0, y: -picture.descent * shrink, width: size.width * shrink, height: size.height * shrink)
                    let piece = NSMutableAttributedString(attachment: attachment)
                    piece.addAttributes(plain, range: NSRange(location: 0, length: piece.length))
                    result.append(piece)
                } else {
                    let source = shownAsDisplay ? "$$\(latex)$$" : "$\(latex)$"
                    result.append(NSAttributedString(string: source, attributes: [.font: font, .foregroundColor: failedColor ?? color]))
                }
                if display {
                    result.append(NSAttributedString(string: "\n", attributes: plain))
                }
                afterDisplay = display
            }
        }
        if afterDisplay, result.length > 0 { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
        return result
    }

    /// The same, without collecting failures.
    @MainActor
    static func attributed(_ string: String, font: NSFont, color: NSColor, failedColor: NSColor? = nil,
                           oneLine: Bool = false, maxHeight: CGFloat? = nil) -> NSAttributedString {
        var failures: [String] = []
        return attributed(string, font: font, color: color, failedColor: failedColor, oneLine: oneLine, maxHeight: maxHeight,
                          failures: &failures)
    }

    /// The height of `string` in a wrapping label `width` wide showing at most `maxLines` lines (0: all), formulas
    /// included. (A label's own `cellSize` ignores its line limit once pictures are in the text.)
    @MainActor
    static func labelHeight(_ string: NSAttributedString, width: CGFloat, maxLines: Int = 0) -> CGFloat {
        guard string.length > 0 else { return 0 }
        let storage = NSTextStorage(attributedString: string)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 2   // as a label's
        container.maximumNumberOfLines = maxLines
        container.lineBreakMode = .byTruncatingTail
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }
}
