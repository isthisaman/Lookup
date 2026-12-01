import AppKit

// The small views of highlights and notes: the note box (typing a note), the note shown while the pointer rests on a
// pencil or a note icon, the marker palette (marker mode's colours, note mode and ×), and the colour swatches the
// palette and right-click menus use. All in the find bar's look.

enum NoteLook {
    static let editorWidth: CGFloat = 280
    static let editorMinHeight: CGFloat = 64
    static let editorMaxHeight: CGFloat = 200
    static let bubbleMaxWidth: CGFloat = 320
    static let padding: CGFloat = 8
    /// Gap between a note box (or a shown note) and what it belongs to.
    static let gap: CGFloat = 6
    static var font: NSFont { .systemFont(ofSize: 13) }

    @MainActor static func style(_ view: NSView) {
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.searchPanel.cgColor
        view.layer?.cornerRadius = FindLook.cornerRadius
        view.layer?.borderWidth = 1
        view.layer?.borderColor = Theme.panelBorder.cgColor
        view.shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            return shadow
        }()
    }
}

/// What a note box or a shown note belongs to.
enum NoteTarget: Equatable {
    case highlight(String)
    case note(String)

    var id: String {
        switch self {
        case .highlight(let id), .note(let id): id
        }
    }
}

// MARK: - The note box

/// Typing a note: several lines (Return makes a new one). What's typed is passed on as it changes; Esc or a click
/// elsewhere closes it.
@MainActor
final class NoteEditorView: NSView, NSTextViewDelegate {
    let target: NoteTarget
    /// TextKit 1, as Help's text view: a TextKit 2 view, freed after the box, asked the box for its layout as it went
    /// and crashed.
    let textView = NSTextView(usingTextLayoutManager: false)
    private let scroll = NSScrollView()
    /// Where it belongs on the page (page index, page-space rect): it's placed beside that.
    var anchor: (page: Int, rect: CGRect)
    var onChange: ((String) -> Void)?
    /// Closed, with what's typed; `refocus` when it was Esc (the keys go back to the page).
    var onClose: ((String, Bool) -> Void)?
    private(set) var isClosed = false
    /// Typing's undo steps stay in the box: on the window's list they'd outlive it and do nothing.
    private let typingUndo = UndoManager()
    /// Under the text, when it has math: the note typeset, as it will show, following the typing. Hidden otherwise.
    let preview = NSTextField(wrappingLabelWithString: "")
    private let rule = NSView()
    private var previewHeight: CGFloat = 0
    /// The box's height changed without typing (a formula arrived from TeX, the math settings changed).
    var onResize: (() -> Void)?
    static let previewMaxHeight: CGFloat = 160

    init(target: NoteTarget, text: String, anchor: (page: Int, rect: CGRect)) {
        self.target = target
        self.anchor = anchor
        super.init(frame: NSRect(x: 0, y: 0, width: NoteLook.editorWidth, height: NoteLook.editorMinHeight))
        NoteLook.style(self)
        textView.string = text
        textView.font = NoteLook.font
        textView.textColor = Theme.selectedText
        textView.insertionPointColor = Theme.selectedText
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
        textView.setAccessibilityLabel("Note")
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        // Sized now and with the box from then on (it's often made at the size it keeps, so it never gets a resize).
        scroll.frame = bounds.insetBy(dx: NoteLook.padding, dy: NoteLook.padding)
        scroll.autoresizingMask = [.width, .height]
        addSubview(scroll)
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.panelBorder.cgColor
        preview.setAccessibilityLabel("Typeset note")
        preview.isSelectable = false   // a click on it goes to the box (into the text), not to the label
        addSubview(rule)
        addSubview(preview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Note")
        updatePreview()
        NotificationCenter.default.addObserver(self, selector: #selector(mathChanged), name: MathText.didChange, object: nil)
    }

    /// The preview strip's text and height for what's typed now.
    func updatePreview() {
        let text = textView.string
        let inner = NoteLook.editorWidth - 2 * NoteLook.padding
        if Preferences.typesetsMath, MathText.hasMath(text) {
            var failures: [String] = []
            preview.attributedStringValue = MathText.attributed(text, font: NoteLook.font, color: Theme.selectedText,
                                                                failedColor: Theme.dimText, failures: &failures)
            preview.toolTip = failures.isEmpty ? nil : failures.joined(separator: "\n")
            previewHeight = min(Self.previewMaxHeight, MathText.labelHeight(preview.attributedStringValue, width: inner))
        } else {
            preview.stringValue = ""
            preview.toolTip = nil
            previewHeight = 0
        }
        preview.isHidden = previewHeight == 0
        rule.isHidden = previewHeight == 0
        layoutParts()
    }

    @objc private func mathChanged() {
        updatePreview()
        onResize?()
    }

    /// The strip's share of the box: a line, then the typeset note with a margin round it.
    private var previewBlock: CGFloat { previewHeight > 0 ? 1 + 2 * NoteLook.padding + previewHeight : 0 }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    nonisolated override var isFlipped: Bool { true }

    /// As tall as the text needs, between the smallest and largest heights.
    var fittingHeight: CGFloat {
        let inner = NoteLook.editorWidth - 2 * NoteLook.padding
        textView.frame.size.width = inner
        if let container = textView.textContainer, let layout = textView.layoutManager {
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container).height + 2 * textView.textContainerInset.height
            return min(NoteLook.editorMaxHeight, max(NoteLook.editorMinHeight, ceil(used) + 2 * NoteLook.padding)) + previewBlock
        }
        return NoteLook.editorMinHeight + previewBlock
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutParts() }

    private func layoutParts() {
        let pad = NoteLook.padding
        let textPart = max(2 * pad, bounds.height - previewBlock)
        scroll.frame = NSRect(x: pad, y: pad, width: max(0, bounds.width - 2 * pad), height: textPart - 2 * pad)
        rule.frame = NSRect(x: pad, y: textPart, width: max(0, bounds.width - 2 * pad), height: 1)
        preview.frame = NSRect(x: pad, y: textPart + 1 + pad, width: max(0, bounds.width - 2 * pad), height: previewHeight)
    }

    func focus() {
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
    }

    /// A click in the box's margin: into the text, never through to the page under it.
    override func mouseDown(with event: NSEvent) { focus() }

    func undoManager(for view: NSTextView) -> UndoManager? { typingUndo }

    func textDidChange(_ notification: Notification) {
        updatePreview()
        onChange?(textView.string)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { close(refocus: true); return true }   // Esc
        return false
    }

    /// The keys went elsewhere (a click outside, another window): done.
    func textDidEndEditing(_ notification: Notification) { close() }

    func close(refocus: Bool = false) {
        guard !isClosed else { return }
        isClosed = true
        onClose?(textView.string, refocus)
    }

    override func scrollWheel(with event: NSEvent) { scroll.scrollWheel(with: event) }
}

// MARK: - A note, shown while the pointer rests on its pencil or icon

@MainActor
final class NoteBubbleView: NSView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private(set) var target: NoteTarget?

    override init(frame: NSRect) {
        super.init(frame: frame)
        NoteLook.style(self)
        label.font = NoteLook.font
        label.textColor = Theme.selectedText
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    nonisolated override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // never in the way of the page

    /// The note as written (its math as typed).
    private(set) var text = ""
    /// The note as shown, formulas as pictures (checks).
    var shown: NSAttributedString { label.attributedStringValue }
    /// Why formulas couldn't be typeset, if any did (its tooltip; checks).
    private(set) var mathFailures: [String] = []

    /// Shows `text` for `target`, its math typeset; returns the size it needs, at most `maxWidth` wide.
    func show(_ text: String, for target: NoteTarget, maxWidth: CGFloat) -> NSSize {
        self.target = target
        self.text = text
        var failures: [String] = []
        label.attributedStringValue = MathText.attributed(text, font: NoteLook.font, color: Theme.selectedText,
                                                          failedColor: Theme.dimText, failures: &failures)
        mathFailures = failures
        setAccessibilityLabel("Note: \(text)")
        let inner = max(40, min(NoteLook.bubbleMaxWidth, maxWidth) - 2 * NoteLook.padding)
        label.preferredMaxLayoutWidth = inner
        let width = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: 600)).width ?? inner
        let height = MathText.labelHeight(label.attributedStringValue, width: ceil(min(width, inner)))
        label.frame = NSRect(x: NoteLook.padding, y: NoteLook.padding, width: ceil(min(width, inner)), height: ceil(min(height, 400)))
        return NSSize(width: label.frame.width + 2 * NoteLook.padding, height: label.frame.height + 2 * NoteLook.padding)
    }

    func clear() { target = nil }
}

// MARK: - Swatches

/// A round colour swatch; the chosen one has a ring.
@MainActor
final class SwatchButton: NSButton {
    var swatch = ThemeColor.white { didSet { needsDisplay = true } }
    var isChosen = false { didSet { needsDisplay = true; setAccessibilityValue(isChosen ? "chosen" : nil) } }
    var onClick: (() -> Void)?
    /// Its right-click menu, if it has one (the marker palette's: change, name, add, remove).
    var menuProvider: (() -> NSMenu?)?
    static let size: CGFloat = 20

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    init(color: ThemeColor, label: String) {
        swatch = color
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size + 6, height: Self.size + 6))
        isBordered = false
        title = ""
        target = self
        action = #selector(clicked)
        toolTip = label
        setAccessibilityLabel(label)
        setButtonType(.momentaryChange)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.size + 6, height: Self.size + 6) }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSRect(x: bounds.midX - Self.size / 2, y: bounds.midY - Self.size / 2, width: Self.size, height: Self.size)
        if isChosen {
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -2.5, dy: -2.5))
            ring.lineWidth = 2
            ring.stroke()
        }
        swatch.nsColor.setFill()
        NSBezierPath(ovalIn: circle).fill()
    }

    @objc private func clicked() { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A round swatch as a menu item's image (VoiceOver reads `label`).
@MainActor
func swatchImage(_ color: ThemeColor, label: String, size: CGFloat = 14) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        color.nsColor.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
        NSColor.black.withAlphaComponent(0.25).setStroke()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke()
        return true
    }
    image.accessibilityDescription = label
    return image
}

/// A row of swatches inside a menu (a highlight's right-click menu): choosing one closes the menu.
@MainActor
final class SwatchRowView: NSView {
    private var buttons: [SwatchButton] = []

    init(colors: [HighlightColor], chosen: String?, choose: @escaping (String) -> Void) {
        super.init(frame: .zero)
        var x: CGFloat = 18
        for (index, color) in colors.enumerated() {
            let button = SwatchButton(color: color.color, label: color.spokenName(at: index))
            button.isChosen = color.id == chosen
            button.frame.origin = NSPoint(x: x, y: 3)
            button.onClick = { [weak self] in
                self?.enclosingMenuItem?.menu?.cancelTracking()
                choose(color.id)
            }
            addSubview(button)
            buttons.append(button)
            x += button.frame.width + 2
        }
        frame = NSRect(x: 0, y: 0, width: x + 12, height: SwatchButton.size + 12)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Highlight colour")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: - The marker palette

/// Marker mode's box at the page's right edge: the colours (the one in use ringed), the pencil (note mode) and ×.
@MainActor
final class MarkerPaletteView: NSView {
    private var swatches: [SwatchButton] = []
    let noteButton = NSButton()
    let closeButton = NSButton()
    private let line = NSView()
    var onChoose: ((String) -> Void)?
    /// A swatch's right-click menu (by colour id).
    var onMenu: ((String) -> NSMenu?)?
    var onToggleNotes: (() -> Void)?
    var onClose: (() -> Void)?
    private var shownColors: [HighlightColor] = []

    static let width: CGFloat = 36
    private static let spacing: CGFloat = 3
    private static let buttonSize: CGFloat = 26

    override init(frame: NSRect) {
        super.init(frame: frame)
        NoteLook.style(self)
        layer?.cornerRadius = 12
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.panelBorder.cgColor
        addSubview(line)
        for (button, symbol, label, action) in [
            (noteButton, "pencil", "Note mode", #selector(toggleNotes)),
            (closeButton, "xmark", "Stop marker mode", #selector(close)),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.contentTintColor = Theme.text
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            addSubview(button)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Marker")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    nonisolated override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Shows `colors` (`chosen` ringed) and whether note mode is on.
    func update(colors: [HighlightColor], chosen: String, notesOn: Bool) {
        if colors != shownColors {
            shownColors = colors
            swatches.forEach { $0.removeFromSuperview() }
            swatches = colors.enumerated().map { index, color in
                let button = SwatchButton(color: color.color, label: "\(color.spokenName(at: index)) (\(index + 1))")
                button.onClick = { [weak self] in self?.onChoose?(color.id) }
                button.menuProvider = { [weak self] in self?.onMenu?(color.id) }
                addSubview(button)
                return button
            }
            layoutParts()
        }
        for (button, color) in zip(swatches, colors) { button.isChosen = color.id == chosen }
        noteButton.state = notesOn ? .on : .off
        noteButton.layer?.backgroundColor = notesOn ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        noteButton.contentTintColor = notesOn ? .white : Theme.text
        noteButton.setAccessibilityValue(notesOn ? "on" : "off")
    }

    /// The height its contents need.
    var fittingHeight: CGFloat {
        let swatchStep = SwatchButton.size + 6 + Self.spacing
        return 8 + CGFloat(swatches.count) * swatchStep + 8 + 2 * (Self.buttonSize + Self.spacing) + 4
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutParts() }

    private func layoutParts() {
        var y: CGFloat = 8
        let side = SwatchButton.size + 6
        for button in swatches {
            button.frame = NSRect(x: (bounds.width - side) / 2, y: y, width: side, height: side)
            y += side + Self.spacing
        }
        line.frame = NSRect(x: 8, y: y + 2, width: max(0, bounds.width - 16), height: 1)
        y += 8
        for button in [noteButton, closeButton] {
            button.frame = NSRect(x: (bounds.width - Self.buttonSize) / 2, y: y, width: Self.buttonSize, height: Self.buttonSize)
            y += Self.buttonSize + Self.spacing
        }
    }

    /// Presses a swatch (checks).
    func choose(_ index: Int) { if swatches.indices.contains(index) { swatches[index].performClick(nil) } }
    var chosenIndex: Int? { swatches.firstIndex { $0.isChosen } }
    var swatchCount: Int { swatches.count }

    @objc private func toggleNotes() { onToggleNotes?() }
    @objc private func close() { onClose?() }
}
