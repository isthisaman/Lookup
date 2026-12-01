import AppKit
import PDFKit
import UniformTypeIdentifiers

// File ▸ Save a Copy…: puts a copy of the PDF, as it is, in a folder you choose. A PDF a browser handed to Lookup sits
// in a temporary folder macOS empties by itself, so for one of those the tab then reads the kept copy, and its
// bookmarks, highlights, notes and read text go with it. The original file is only ever read. (Highlights written
// into the copy come later: Plans/save-a-copy.md.)

enum SaveCopy {
    enum Failure: LocalizedError {
        case original
        case folderInTheWay
        case openInLookup

        var errorDescription: String? {
            switch self {
            case .original: "Lookup never changes your PDFs. Choose another name or folder."
            case .folderInTheWay: "A folder of that name is already there."
            case .openInLookup: "That PDF is open in Lookup. Close its tab first, or choose another name."
            }
        }
    }

    /// Whether `url` is in a folder macOS empties by itself: the temporary folders under /var/folders (where browsers
    /// put a PDF they open in another app) and /tmp.
    nonisolated static func isTemporary(_ url: URL, temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> Bool {
        let path = plainPath(url)
        return [plainPath(temporaryDirectory), "/var/folders", "/tmp"].contains { folder in
            path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
        }
    }

    /// The name the save sheet starts with: the file's own, without the six letters and dash WebKit puts in front of a
    /// second PDF of the same name in its folder ("F6znvY-2105.08074v2.pdf").
    nonisolated static func suggestedName(for url: URL) -> String {
        let name = url.lastPathComponent
        guard url.deletingLastPathComponent().lastPathComponent.hasPrefix("WebKitPDFs-"), name.count > 7 else { return name }
        let prefix = name.prefix(7)
        guard prefix.last == "-", prefix.dropLast().allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return name }
        return String(name.dropFirst(7))
    }

    /// Whether `a` and `b` are the same file: the same path (links followed; /private/var is /var), or, both
    /// existing, the same file on the disk (another spelling of its name on a disk that ignores case, a hard link).
    nonisolated static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if plainPath(a) == plainPath(b) { return true }
        guard let one = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let other = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier else { return false }
        return one.isEqual(other)
    }

    /// Why `source` can't be saved as `destination`, if it can't: it's the PDF itself, or a PDF open in Lookup.
    @MainActor
    static func problem(saving source: URL, to destination: URL) -> Failure? {
        if isSameFile(source, destination) { return .original }
        let open = (NSApp.delegate as? AppDelegate)?.readerControllers.flatMap(\.tabs) ?? []
        if open.contains(where: { isSameFile($0.url, destination) }) { return .openInLookup }
        return nil
    }

    /// Copies the file at `source` to `destination`, replacing a file there (the save sheet has asked), as a file you
    /// can change (browsers hand over read-only ones). Never onto `source` itself. A failure leaves nothing behind.
    nonisolated static func copy(_ source: URL, to destination: URL) throws {
        guard !isSameFile(source, destination) else { throw Failure.original }
        let manager = FileManager.default
        var isFolder: ObjCBool = false
        if manager.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue { throw Failure.folderInTheWay }
        // Copied next to where it goes under a hidden name first, so a half-made copy never takes the file's place. The
        // name is short whatever the PDF's is: a long name plus a suffix could pass the 255-byte limit.
        let partial = destination.deletingLastPathComponent().appendingPathComponent(".lookup-partial-\(UUID().uuidString).pdf")
        do {
            try manager.copyItem(at: source, to: partial)
            try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: partial.path)
            if manager.fileExists(atPath: destination.path) {
                // Swapped in one step: there's never a moment with neither file. The copy keeps its own
                // permissions and dates, not the old file's.
                _ = try manager.replaceItemAt(destination, withItemAt: partial, options: .usingNewMetadataOnly)
            } else {
                try manager.moveItem(at: partial, to: destination)
            }
        } catch {
            try? manager.removeItem(at: partial)
            throw error
        }
    }

    /// The path with links followed and without the "/private" that /var and /tmp really live in.
    private nonisolated static func plainPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }
}

/// The save sheet's checks: the copy never goes onto the PDF itself, nor replaces another PDF open in Lookup (its tab
/// would go on showing the file that was replaced).
final class SaveCopySheetDelegate: NSObject, NSOpenSavePanelDelegate {
    let source: URL
    init(source: URL) { self.source = source }

    func panel(_ sender: Any, validate url: URL) throws {
        if let problem = SaveCopy.problem(saving: source, to: url) { throw problem }
    }
}

extension ReaderWindowController {
    /// File ▸ Save a Copy…: the save sheet for the PDF in the half you're in, then the copy.
    @objc func saveCopy(_ sender: Any?) {
        guard isKey, let tab = selectedTab, let window else { return }
        let source = tab.url
        let panel = NSSavePanel()
        let delegate = SaveCopySheetDelegate(source: source)
        panel.delegate = delegate
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = SaveCopy.suggestedName(for: source)
        panel.prompt = "Save"
        panel.beginSheetModal(for: window) { [weak self, weak tab] response in
            withExtendedLifetime(delegate) {}
            guard response == .OK, let destination = panel.url, let self, let tab else { return }
            self.saveCopy(of: tab, to: destination)
        }
    }

    /// Copies `tab`'s PDF to `destination` and says so (or what went wrong). A PDF in a temporary folder is then read
    /// from the kept copy (`AppDelegate.keepCopy`).
    func saveCopy(of tab: ReaderTab, to destination: URL) {
        let source = tab.url
        do {
            if let problem = SaveCopy.problem(saving: source, to: destination) { throw problem }
            try SaveCopy.copy(source, to: destination)
        } catch {
            NSSound.beep()
            readerView.flashTitle("Couldn’t save a copy of “\(tab.title)”: \(error.localizedDescription)")
            return
        }
        if SaveCopy.isTemporary(source), let app = NSApp.delegate as? AppDelegate {
            app.keepCopy(of: source, at: destination)
        }
        readerView.flashTitle("Saved: \(destination.lastPathComponent)")
    }
}

extension AppDelegate {
    /// `oldURL` (a PDF in a temporary folder) was saved as `newURL`: its bookmarks, highlights, notes and read text go
    /// with it, and every tab reading it reads the kept copy instead, each at the same spot. Text still being read
    /// carries on and lands on the kept copy.
    func keepCopy(of oldURL: URL, at newURL: URL) {
        let oldURL = oldURL.standardizedFileURL, newURL = newURL.standardizedFileURL
        guard let tab = readerControllers.flatMap(\.tabs).first(where: { $0.url.standardizedFileURL.path == oldURL.path })
        else { return }
        // Typing in progress (a note box, a bookmark's new name) is saved first, under the file it was typed for.
        for reader in readerControllers { reader.window?.makeFirstResponder(nil) }
        let key = BookmarkKey(document: tab.source, url: oldURL)
        BookmarkStore.shared.move(key, to: newURL.path)
        HighlightStore.shared.move(key, to: newURL.path)
        if FileManager.default.fileExists(atPath: OCRStore.shared.indexURL.path) { OCRStore.shared.move(key, to: newURL.path) }
        OCRReader.shared.fileMoved(from: oldURL, to: newURL)
        guard let document = loadDocument(newURL) else { return }
        for reader in readerControllers { reader.moveTabs(from: oldURL, to: newURL, document: document) }
        NSDocumentController.shared.noteNewRecentDocumentURL(newURL)
    }
}
