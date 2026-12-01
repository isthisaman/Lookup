import AppKit
import PDFKit

// The page box: "10 / 120" at the bottom right of a page view. It shows while the page scrolls (and fades a
// moment after), and while the pointer rests where it sits. Clicking the number, or ⌥⌘G, lets you type a page
// to go to; that jump can be undone with ⌘[. Each page view (each half of a split) has its own box.
//
// Books often print page numbers that differ from the file's (front matter i, ii, iii…; page "1" may be the
// file's 30th page). The box shows the printed number, with the file's own page beside it when they differ,
// and a typed number means a printed one first.

// MARK: - Page numbers

enum PageNumbers {
    /// What the box says for page `index` (0-based) of `count` whose printed number is `label`: the printed
    /// number, then the total (and the file's own page, when it's different): ("10", "· 30 / 842") or ("30", "/ 842").
    static func text(label: String?, index: Int, count: Int) -> (number: String, detail: String) {
        let own = "\(index + 1)"
        guard let label, !label.isEmpty, label != own else { return (own, "/ \(count)") }
        return (label, "· \(own) / \(count)")
    }

    /// The page (0-based) that `input` names: a printed page number (case ignored; if several pages share it,
    /// the one nearest `current`), else a plain number counted as the file's own page. Nil if neither.
    /// Digits of any script as 0–9 ("１２" typed in full-width, "१२", "١٢"), so they match a page number.
    static func asciiDigits(_ text: String) -> String {
        String(text.map { character in
            if character.isNumber, let value = character.wholeNumberValue, (0...9).contains(value) { Character("\(value)") } else { character }
        })
    }

    static func page(for input: String, labels: [String], current: Int) -> Int? {
        let wanted = asciiDigits(input.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !wanted.isEmpty else { return nil }
        let matches = labels.indices.filter { asciiDigits(labels[$0]).caseInsensitiveCompare(wanted) == .orderedSame }
        if let nearest = matches.min(by: { abs($0 - current) < abs($1 - current) }) { return nearest }
        if let number = Int(wanted), number >= 1, number <= labels.count { return number - 1 }
        return nil
    }
}

// MARK: - The box

/// The box itself: the page number (editable when clicked), then "/ 120" dimmed. Looks like the find bar.
@MainActor
final class PageBoxView: NSView, NSTextFieldDelegate {
    let field = PageNumberField()
    let detail = NSTextField(labelWithString: "")
    /// Return in the field, with what was typed.
    var onCommit: ((String) -> Void)?
    /// Esc, or Tab / ⇧Tab out of the field: nothing typed counts, and the page takes the keys back.
    var onCancel: (() -> Void)?
    /// Typing ended because something else took the keys (a click elsewhere, a search or find bar opening).
    var onLeft: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    /// Typing started by a click into the number (the box then gets wider).
    var onBeginEditing: (() -> Void)?
    /// Whether the number is being typed over.
    private(set) var isEditing = false
    /// Whether the box is up (it fades; while it's down, clicks and scrolls go through to the page).
    var isShown = false
    private var number = ""
    private static let padding: CGFloat = 12
    private static let gap: CGFloat = 5

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.searchPanel.cgColor
        layer?.cornerRadius = FindLook.cornerRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.panelBorder.cgColor
        shadow = {
            let shadow = NSShadow()   // the find bar's
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            return shadow
        }()
        alphaValue = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Page")

        field.font = .monospacedDigitSystemFont(ofSize: FindLook.fontSize, weight: .medium)
        field.textColor = Theme.selectedText
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .right
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.isAutomaticTextCompletionEnabled = false
        field.toolTip = "Type a page to go to (⌥⌘G)"
        field.setAccessibilityLabel("Page number")
        field.delegate = self
        field.onFocus = { [weak self] in self?.typingBegan() }
        addSubview(field)

        detail.font = .monospacedDigitSystemFont(ofSize: FindLook.countFontSize, weight: .regular)
        detail.textColor = Theme.dimText
        detail.lineBreakMode = .byClipping
        addSubview(detail)

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Shows page `number` and its `detail` ("/ 120"). Ignored while the number is being typed over.
    func show(number: String, detail text: String) {
        guard !isEditing else { return }
        self.number = number
        if field.stringValue != number { field.stringValue = number }
        if detail.stringValue != text { detail.stringValue = text }
        layoutParts()
    }

    /// How wide the box wants to be for what it shows.
    var fittingWidth: CGFloat {
        let digits = (isEditing ? max(number.count, 4) : number.count)
        let numberWidth = width(of: String(repeating: "8", count: max(digits, 1)), font: field.font)
        return ceil(Self.padding + max(numberWidth, width(of: number, font: field.font)) + 4 + Self.gap
                    + width(of: detail.stringValue, font: detail.font) + Self.padding)
    }

    private func width(of text: String, font: NSFont?) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 13)]).width
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutParts() }

    private func layoutParts() {
        let height = bounds.height
        let detailWidth = ceil(width(of: detail.stringValue, font: detail.font)) + 2
        let detailHeight = detail.intrinsicContentSize.height
        detail.frame = NSRect(x: bounds.width - Self.padding - detailWidth, y: ((height - detailHeight) / 2).rounded(),
                              width: detailWidth, height: detailHeight)
        let fieldHeight = field.intrinsicContentSize.height
        field.frame = NSRect(x: Self.padding, y: ((height - fieldHeight) / 2).rounded(),
                             width: max(0, detail.frame.minX - Self.gap - Self.padding), height: fieldHeight)
    }

    // MARK: Typing a page

    /// Puts the cursor in the field with the number selected, ready to type over.
    func beginEditing() {
        isEditing = true
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.inlinePredictionType = .no
        field.currentEditor()?.selectAll(nil)
    }

    /// Stops typing and shows the page number again.
    func endEditing() {
        guard isEditing else { return }
        isEditing = false
        field.stringValue = number
        field.abortEditing()
        layoutParts()
    }

    /// A click into the field: typing starts there and then, not with the first key (Esc and Return work at once).
    private func typingBegan() {
        guard !isEditing else { return }
        isEditing = true
        onBeginEditing?()
    }

    func controlTextDidBeginEditing(_ notification: Notification) { typingBegan() }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard isEditing else { return }
        // Nothing typed counts. Tab / ⇧Tab ended it from the keyboard, so the page takes the keys back (as Esc);
        // otherwise something else took them, and they stay there.
        let movement = (notification.userInfo?["NSTextMovement"] as? Int).flatMap(NSTextMovement.init(rawValue:))
        if movement == .tab || movement == .backtab { onCancel?() } else { onLeft?() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            onCommit?(field.stringValue)
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
        default:
            return false
        }
        return true
    }

    // MARK: Mouse

    /// Out of the way while it's faded out: clicks reach the page.
    override func hitTest(_ point: NSPoint) -> NSView? { isShown ? super.hitTest(point) : nil }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseDown(with event: NSEvent) {}   // a click beside the number doesn't reach the page
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Scrolling over the box scrolls the page under it (the page's own scroll view, which a PDFView keeps inside).
    override func scrollWheel(with event: NSEvent) {
        if let scroller = (superview as? PDFView)?.documentView?.enclosingScrollView {
            scroller.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// The page box's number: says when it takes the keys (a click), which the field's delegate hears only once a key
/// is typed.
final class PageNumberField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
}
