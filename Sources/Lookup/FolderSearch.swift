import Foundation

// ⌘K also finds PDFs in folders chosen in Settings (and in their subfolders), even when they've never been
// opened. The folders are scanned in the background each time the search bar opens; the last scan is kept and
// shown straight away, and the list updates if the new scan finds something different. Nothing is scanned at
// launch.

/// A PDF found in one of the search folders.
struct FolderPDF: Sendable, Equatable {
    let url: URL          // symlinks resolved, so it can be compared with open tabs and recent PDFs
    let modified: Date
}

enum FolderScan {
    /// Every PDF in `folders` and their subfolders, newest first. Hidden files and folders, and the insides of
    /// packages (apps, bundles), are skipped; folders that are missing or can't be read are passed over. Stops
    /// after `limit` PDFs, so a huge folder can't make the search bar slow.
    nonisolated static func pdfs(in folders: [URL], limit: Int = 20_000) -> [FolderPDF] {
        var found: [FolderPDF] = []
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        for folder in folders {
            guard let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true })   // an unreadable subfolder doesn't stop the rest
            else { continue }
            for case let url as URL in walker {
                guard url.pathExtension.caseInsensitiveCompare("pdf") == .orderedSame,
                      let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
                else { continue }
                let resolved = url.resolvingSymlinksInPath()
                guard seen.insert(resolved.path).inserted else { continue }   // folders that overlap
                found.append(FolderPDF(url: resolved, modified: values.contentModificationDate ?? .distantPast))
                if found.count >= limit { break }
            }
            if found.count >= limit { break }
        }
        return found.sorted { $0.modified > $1.modified }
    }
}

/// The PDFs in the search folders, as of the last scan. Shared by all windows.
@MainActor
final class FolderLibrary {
    static let shared = FolderLibrary()

    /// Posted when a scan finishes with a different list (an open search bar then refreshes its results).
    static let didChange = Notification.Name("LookupFolderLibraryDidChange")

    private var pdfs: [FolderPDF] = []
    private var scannedFolders: [String] = []
    private var scanning = false
    private var scanAgain = false

    /// The PDFs to offer: nothing if the setting is off, or if the last scan was of other folders.
    var current: [FolderPDF] {
        Preferences.searchesFolders && scannedFolders == Preferences.searchFolders ? pdfs : []
    }

    /// Scans the folders again in the background (when the search bar opens).
    func refresh() {
        guard Preferences.searchesFolders else { return }
        guard !scanning else { scanAgain = true; return }
        scanning = true
        let folders = Preferences.searchFolders
        DispatchQueue.global(qos: .userInitiated).async {
            let found = FolderScan.pdfs(in: folders.map { URL(fileURLWithPath: $0) })
            DispatchQueue.main.async {
                MainActor.assumeIsolated { FolderLibrary.shared.finished(found, from: folders) }
            }
        }
    }

    private func finished(_ found: [FolderPDF], from folders: [String]) {
        scanning = false
        let changed = found != pdfs || folders != scannedFolders
        pdfs = found
        scannedFolders = folders
        if changed { NotificationCenter.default.post(name: Self.didChange, object: nil) }
        if scanAgain {
            scanAgain = false
            refresh()
        }
    }
}
