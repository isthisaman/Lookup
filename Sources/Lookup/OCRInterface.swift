import AppKit
import PDFKit

// Reading a scanned book's text, the parts you see: Read Text / Stop Reading Text / Forget Text (Edit ▸ Find, and Read
// Text in the File menu too), the progress box at the page's bottom left, and switching the book's tabs to its text
// when it's done. Wording is a placeholder until the owner gives theirs.

/// "Reading text · 312 of 719" with a × that stops, at the page's bottom left, in the page box's style.
@MainActor
final class OCRProgressView: NSView {
    let label = NSTextField(labelWithString: "")
    private let stopButton = NSButton()
    var onStop: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.searchPanel.cgColor
        layer?.cornerRadius = FindLook.cornerRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.panelBorder.cgColor
        shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            return shadow
        }()
        label.font = .monospacedDigitSystemFont(ofSize: FindLook.countFontSize, weight: .regular)
        label.textColor = Theme.text
        label.lineBreakMode = .byClipping
        addSubview(label)
        stopButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Stop Reading Text")
        stopButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: FindLook.iconSize, weight: .medium)
        stopButton.imagePosition = .imageOnly
        stopButton.isBordered = false
        stopButton.contentTintColor = Theme.text
        stopButton.refusesFirstResponder = true
        stopButton.toolTip = "Stop Reading Text"
        stopButton.target = self
        stopButton.action = #selector(stopClicked(_:))
        addSubview(stopButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    static func text(done: Int, total: Int, waiting: Bool) -> String {
        waiting ? "Waiting to read text" : "Reading text · \(done) of \(total)"
    }

    func show(_ text: String) {
        label.stringValue = text
        setAccessibilityLabel(text)
        layoutParts()
    }

    var fittingWidth: CGFloat { ceil(label.intrinsicContentSize.width) + 12 + 6 + FindLook.buttonSize + 4 }

    override func resizeSubviews(withOldSize oldSize: NSSize) { layoutParts() }

    private func layoutParts() {
        let height = bounds.height
        let button = FindLook.buttonSize
        stopButton.frame = NSRect(x: bounds.width - 4 - button, y: ((height - button) / 2).rounded(), width: button, height: button)
        let labelHeight = label.intrinsicContentSize.height
        label.frame = NSRect(x: 12, y: ((height - labelHeight) / 2).rounded(), width: max(0, stopButton.frame.minX - 18), height: labelHeight)
    }

    @objc private func stopClicked(_ sender: Any?) { onStop?() }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) {}   // a click on the box doesn't reach the page
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension ReaderView {
    /// Shows (or updates) the progress box; `onStop` is what its × does.
    func showReading(_ text: String, onStop: @escaping () -> Void) {
        let box = readingBox ?? {
            let box = OCRProgressView()
            readingBox = box
            addSubview(box)
            return box
        }()
        box.onStop = onStop
        box.show(text)
        if box.superview !== self { addSubview(box) }
        placeReadingBox()
    }

    func hideReading() {
        readingBox?.removeFromSuperview()
        readingBox = nil
    }

    /// At the bottom left, as far in as the page box is at the bottom right.
    func placeReadingBox() {
        guard let box = readingBox else { return }
        let width = min(box.fittingWidth, max(0, bounds.width - 2 * FindLook.margin))
        let height = FindLook.height
        let y = isFlipped ? bounds.maxY - FindLook.margin - height : bounds.minY + FindLook.margin
        box.frame = NSRect(x: (bounds.minX + FindLook.margin).rounded(), y: y.rounded(), width: width, height: height)
    }
}

extension ReaderWindowController {
    // MARK: Read Text / Stop Reading Text, Forget Text

    /// Reads the current tab's text (a mostly scanned PDF), or stops reading it.
    @objc func readText(_ sender: Any?) {
        guard isKey || sender is FindBarView, let tab = selectedTab else { return }
        toggleReading(tab)
    }

    /// Reads `tab`'s text, or stops reading it (checks call this: a quiet window is never key).
    func toggleReading(_ tab: ReaderTab) {
        let reader = OCRReader.shared
        if reader.isReading(tab.url) || reader.isWaiting(tab.url) {
            reader.stop(tab.url)
            return
        }
        guard canReadText(tab) else { NSSound.beep(); return }
        reader.read(tab.url, document: tab.source)
        readerView.flashTitle(reader.isReading(tab.url) ? "Reading the text of “\(tab.title)”…" : "“\(tab.title)” will be read next")
    }

    /// Deletes the current tab's text, after asking: the book goes back to a plain scan.
    @objc func forgetText(_ sender: Any?) {
        guard isKey, let tab = selectedTab, tab.isRecognized, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Forget the text of “\(tab.title)”?"
        alert.informativeText = "The book goes back to a plain scan: Find and copying won’t see its words. Highlights made on its text "
            + "stay where they are, but can’t be extended or copied as text until it’s read again."
        alert.addButton(withTitle: "Forget Text")
        alert.addButton(withTitle: "Cancel")
        let path = tab.url.path
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            (NSApp.delegate as? AppDelegate)?.forgetText(forPath: path)
        }
    }

    /// Read Text is offered for a mostly scanned PDF whose text isn't read yet.
    func canReadText(_ tab: ReaderTab) -> Bool { !tab.isRecognized && tab.isMostlyScanned }

    /// Menu state for the two items (also the File menu's copy of Read Text): nil for other actions.
    func validateTextItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(readText(_:)):
            guard let tab = selectedTab else { item.title = "Read Text"; return false }
            let busy = OCRReader.shared.isReading(tab.url) || OCRReader.shared.isWaiting(tab.url)
            item.title = busy ? "Stop Reading Text" : "Read Text"
            return isKey && (busy || canReadText(tab))
        case #selector(forgetText(_:)):
            return isKey && selectedTab?.isRecognized == true
        default:
            return nil
        }
    }

    // MARK: Progress

    func watchReading() {
        NotificationCenter.default.addObserver(self, selector: #selector(readingChanged(_:)), name: OCRReader.progressChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(readingChanged(_:)), name: OCRReader.finished, object: nil)
    }

    @objc private func readingChanged(_ notification: Notification) {
        updateReadingBoxes()
        find?.refreshCount()
    }

    /// The progress box on each half showing a PDF being read (or waiting its turn); gone from the others.
    func updateReadingBoxes() {
        let reader = OCRReader.shared
        for tab in tabs {
            guard let view = tab.pdfView else { continue }
            let onScreen = tab === selectedTab || tab === splitPartner
            if onScreen, let progress = reader.progress(for: tab.url) {
                view.showReading(OCRProgressView.text(done: progress.done, total: progress.total, waiting: false)) { [url = tab.url] in
                    OCRReader.shared.stop(url)
                }
            } else if onScreen, reader.isWaiting(tab.url) {
                view.showReading(OCRProgressView.text(done: 0, total: 0, waiting: true)) { [url = tab.url] in OCRReader.shared.stop(url) }
            } else {
                view.hideReading()
            }
        }
    }

    /// Closing a book's last tab stops its reading (what was read is kept: Read Text carries on later). Checked on the
    /// next turn, after any move to another window has landed.
    func stopReadingIfClosed(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let open = Set((NSApp.delegate as? AppDelegate)?.readerControllers.flatMap { $0.tabs.map(\.url.path) } ?? [])
                for path in paths where !open.contains(path) { OCRReader.shared.stop(URL(fileURLWithPath: path)) }
            }
        }
    }
}

extension AppDelegate {
    /// A book's reading ended: done → its tabs switch to the text (and the banner says so); failed → a message.
    @objc func ocrReadingFinished(_ notification: Notification) {
        guard let path = notification.object as? String else { return }
        let title = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let windows = readerControllers.filter { reader in reader.tabs.contains { $0.url.path == path } }
        if notification.userInfo?["ok"] as? Bool == true {
            showTextCopy(forPath: path)
            for reader in windows { reader.readerView.flashTitle("“\(title)” now has text") }
            // An older copy of a book read again, which no tab shows any more, goes.
            let open = readerControllers.flatMap(\.tabs).filter(\.isRecognized)
                .compactMap { $0.document.documentURL?.deletingPathExtension().lastPathComponent }
            OCRStore.shared.removeUnusedFiles(inUse: Set(open))
        } else if let message = notification.userInfo?["message"] as? String {
            for reader in windows { reader.readerView.flashTitle("Couldn’t read the text of “\(title)”: \(message)") }
        }
    }
}
