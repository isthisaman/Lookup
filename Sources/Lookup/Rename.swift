import AppKit
import PDFKit

// Renaming a PDF: File ▸ Rename… and a tab's Rename… (the sheet), and what follows when a PDF's file is now somewhere
// else, however that happened: renamed here, renamed or moved in Finder (FileWatcher.swift), or a temporary PDF kept
// by Save a Copy. The name rule and path matching are in FileRename.swift.

extension AppDelegate {
    /// The file at `oldURL` is now at `newURL`: its bookmarks, highlights, notes and read text go with it, every tab
    /// reading it reads it there (opened again, so everything made from now on is saved under the new path), each at
    /// the same spot, and ⇧⌘T, Open Recent and the file watches know it by its new path. Nothing if no tab reads it, or
    /// if the tabs are there already (Lookup's own rename, reported again by its watch).
    func fileMoved(from oldURL: URL, to newURL: URL) {
        let newURL = newURL.standardizedFileURL
        guard !FileRename.samePlace(oldURL.path, newURL.path),   // the same place, spelled differently
              let tab = readerControllers.flatMap(\.tabs).first(where: { FileRename.samePlace($0.url.path, oldURL.path) })
        else { return }
        let oldURL = tab.url.standardizedFileURL   // as the tabs know it
        // Typing in progress (a note box, a bookmark's new name) is saved first, under the file it was typed for.
        for reader in readerControllers { reader.window?.makeFirstResponder(nil) }
        let key = BookmarkKey(document: tab.source, url: oldURL)
        BookmarkStore.shared.move(key, to: newURL.path)
        HighlightStore.shared.move(key, to: newURL.path)
        LinksStore.shared.move(key, to: newURL.path)
        if FileManager.default.fileExists(atPath: OCRStore.shared.indexURL.path) { OCRStore.shared.move(key, to: newURL.path) }
        OCRReader.shared.fileMoved(from: oldURL, to: newURL)
        RecentlyClosed.shared.fileMoved(from: oldURL.path, to: newURL.path)
        guard let document = loadDocument(newURL) else { return }
        for reader in readerControllers { reader.moveTabs(from: oldURL, to: newURL, document: document) }
        NSDocumentController.shared.noteNewRecentDocumentURL(newURL)
        FileWatcher.shared.moved(from: oldURL.path, to: newURL.path)
        FileWatcher.shared.update()
    }
}

extension ReaderWindowController {
    /// File ▸ Rename…: the PDF in the half you're in.
    @objc func renameFile(_ sender: Any?) {
        guard isKey, let tab = selectedTab else { return }
        beginRenaming(tab)
    }

    /// A tab's right-click Rename… (its tag is the tab's index).
    @objc func renameTabFromMenu(_ sender: NSMenuItem) {
        guard tabs.indices.contains(sender.tag) else { return }
        beginRenaming(tabs[sender.tag])
    }

    /// The Rename sheet: the name without its extension, selected; Rename is greyed out, with the reason under the
    /// field, while the name can't be used. A PDF in a temporary folder (a browser's, which macOS empties) gets Save a
    /// Copy's sheet instead: renaming it there would last only until it's emptied (the owner's choice).
    func beginRenaming(_ tab: ReaderTab) {
        guard let window, window.attachedSheet == nil else { return }
        if SaveCopy.isTemporary(tab.url) { beginSaveCopy(of: tab); return }
        let alert = NSAlert()
        alert.messageText = "Rename “\(tab.url.lastPathComponent)”"
        let checker = RenameSheetChecker(url: tab.url)
        alert.accessoryView = checker.view
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        checker.renameButton = alert.buttons.first
        checker.check()
        alert.window.initialFirstResponder = checker.field
        alert.beginSheetModal(for: window) { [weak self, weak tab] response in
            withExtendedLifetime(checker) {}
            guard response == .alertFirstButtonReturn, let self, let tab else { return }
            self.rename(tab, to: checker.field.stringValue)
        }
    }

    /// Renames `tab`'s file to `name` (its extension kept), and everything follows (`AppDelegate.fileMoved`). The name
    /// is checked again against where the file is now (it may have been renamed elsewhere meanwhile). Checks call this.
    @discardableResult
    func rename(_ tab: ReaderTab, to name: String) -> Bool {
        let old = tab.url
        if let problem = FileRename.problem(name, for: old) {
            NSSound.beep()
            readerView.flashTitle("Couldn’t rename “\(old.lastPathComponent)”: \(problem)")
            return false
        }
        let new = FileRename.url(name, for: old)
        guard new.lastPathComponent != old.lastPathComponent else { return true }
        do {
            try FileRename.rename(old, to: new)
        } catch {
            NSSound.beep()
            readerView.flashTitle("Couldn’t rename “\(old.lastPathComponent)”: \(error.localizedDescription)")
            return false
        }
        (NSApp.delegate as? AppDelegate)?.fileMoved(from: old, to: new)
        readerView.flashTitle("Renamed: \(new.lastPathComponent)")
        return true
    }
}

/// The Rename sheet's field and the reason line under it; keeps Rename greyed out while the name can't be used.
@MainActor
final class RenameSheetChecker: NSObject, NSTextFieldDelegate {
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 22))
    let reason = NSTextField(wrappingLabelWithString: "")
    let view: NSStackView
    weak var renameButton: NSButton?
    private let url: URL

    init(url: URL) {
        self.url = url
        field.stringValue = FileRename.editableName(of: url)
        field.lineBreakMode = .byTruncatingMiddle
        field.setAccessibilityLabel("New name")
        reason.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        reason.textColor = .secondaryLabelColor
        reason.preferredMaxLayoutWidth = 320
        view = NSStackView(views: [field, reason])
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 6
        super.init()
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 320).isActive = true
        view.frame = NSRect(x: 0, y: 0, width: 320, height: 44)
    }

    func controlTextDidChange(_ notification: Notification) { check() }

    /// Greys Rename out, and says why, while the typed name can't be used (unchanged is fine: Rename does nothing).
    func check() {
        let problem = FileRename.problem(field.stringValue, for: url)
        reason.stringValue = problem ?? ""
        renameButton?.isEnabled = problem == nil
    }
}
