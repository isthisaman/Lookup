import AppKit
import UniformTypeIdentifiers

// Settings ▸ Math's own controls: the shortcuts (a small text editor that points out lines it can't read), which TeX
// the fallback uses (what was found, Choose…, Use the Usual Places), and its extra packages. Each keeps itself in step
// with the stored value, as SettingsForm's controls do. (Placeholder wording: the owner's to come.)

/// The math shortcuts, one per line, saved as they're typed (a moment after the last key, and when typing ends).
@MainActor
final class MathShortcutsView: NSView, NSTextViewDelegate {
    let textView = NSTextView(usingTextLayoutManager: false)
    private let scroll = NSScrollView()
    let message = NSTextField(wrappingLabelWithString: "")
    private var saveTimer: Timer?

    init() {
        super.init(frame: .zero)
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.isRichText = false
        textView.allowsUndo = true
        // Typed as is: no curly quotes, dashes or replaced text in LaTeX.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = self
        textView.setAccessibilityLabel("Math shortcuts")
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.textColor = .secondaryLabelColor
        message.preferredMaxLayoutWidth = 420
        let stack = NSStackView(views: [scroll, message])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.widthAnchor.constraint(equalToConstant: 420),
            scroll.heightAnchor.constraint(equalToConstant: 140),
            message.widthAnchor.constraint(equalToConstant: 420),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Preferences.didChange, object: nil)
        textView.string = Preferences.mathShortcuts
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows the stored shortcuts (unless they're being typed) and whether each line could be read.
    @objc private func refresh() {
        let typing = window?.firstResponder === textView
        if !typing, saveTimer == nil, textView.string != Preferences.mathShortcuts {
            textView.string = Preferences.mathShortcuts   // Restore Defaults, or the other window
        }
        let enabled = Preferences.typesetsMath
        textView.isEditable = enabled
        textView.textColor = enabled ? .labelColor : .tertiaryLabelColor
        showProblems()
    }

    private func showProblems() {
        let bad = MathShortcuts(text: textView.string).badLines
        if bad.isEmpty {
            message.stringValue = "One per line: \\name{#1}{#2} = replacement, or \\name = replacement. "
                + "Lines starting with % are skipped."
            message.textColor = .secondaryLabelColor
        } else {
            let lines = bad.map(String.init).joined(separator: ", ")
            message.stringValue = (bad.count == 1 ? "Line \(lines) can't be read" : "Lines \(lines) can't be read")
                + " and \(bad.count == 1 ? "is" : "are") ignored. Write \\name{#1} = replacement."
            message.textColor = .systemRed
        }
    }

    func textDidChange(_ notification: Notification) {
        showProblems()
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func textDidEndEditing(_ notification: Notification) { save() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { save() }
        super.viewWillMove(toWindow: newWindow)
    }

    /// Stores what's typed, if it changed.
    func save() {
        saveTimer?.invalidate()
        saveTimer = nil
        if textView.string != Preferences.mathShortcuts { Preferences.mathShortcuts = textView.string }
    }
}

/// Which pdflatex the fallback uses: what was found (or that none was), Choose… for another, and a way back to
/// looking in the usual places.
@MainActor
final class TeXChoiceView: NSView {
    let status = NSTextField(wrappingLabelWithString: "")
    let chooseButton = NSButton(title: "Choose…", target: nil, action: nil)
    let usualButton = NSButton(title: "Use the Usual Places", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.preferredMaxLayoutWidth = 420
        chooseButton.target = self
        chooseButton.action = #selector(choose(_:))
        chooseButton.toolTip = "Pick a pdflatex that isn't in one of the usual places."
        usualButton.target = self
        usualButton.action = #selector(useUsual(_:))
        usualButton.toolTip = "Look for pdflatex in /Library/TeX/texbin, ~/Library/TinyTeX and Homebrew again."
        let buttons = NSStackView(views: [chooseButton, usualButton])
        buttons.spacing = 8
        let stack = NSStackView(views: [status, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            status.widthAnchor.constraint(equalToConstant: 420),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Preferences.didChange, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func refresh() {
        status.stringValue = TeXFallback.shared.status
        usualButton.isHidden = (Preferences.texPath ?? "").isEmpty
        let enabled = Preferences.typesetsMath && Preferences.mathUsesTeX
        chooseButton.isEnabled = enabled
        usualButton.isEnabled = enabled
        status.textColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
    }

    @objc private func choose(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.message = "Choose pdflatex (in MacTeX it's in /Library/TeX/texbin)."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/Library/TeX/texbin")
        let apply: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            TeXFallback.shared.lookAgain()
            Preferences.texPath = url.path
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: apply) } else { apply(panel.runModal()) }
    }

    @objc private func useUsual(_ sender: Any?) {
        TeXFallback.shared.lookAgain()
        Preferences.texPath = nil
    }
}

/// The fallback's extra LaTeX packages ("cancel, slashed"), saved when typing ends.
@MainActor
final class TeXPackagesField: NSView, NSTextFieldDelegate {
    let field = NSTextField()

    init() {
        super.init(frame: .zero)
        field.placeholderString = "e.g. cancel, slashed"
        field.setAccessibilityLabel("Extra LaTeX packages")
        field.toolTip = "Package names, separated by commas, for the installed TeX to load. Only names are used."
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: topAnchor),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.widthAnchor.constraint(equalToConstant: 260),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Preferences.didChange, object: nil)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func refresh() {
        if field.currentEditor() == nil, field.stringValue != Preferences.texPackages { field.stringValue = Preferences.texPackages }
        field.isEnabled = Preferences.typesetsMath && Preferences.mathUsesTeX
    }

    func controlTextDidEndEditing(_ notification: Notification) { save() }

    func save() {
        if field.stringValue != Preferences.texPackages { Preferences.texPackages = field.stringValue }
    }
}
