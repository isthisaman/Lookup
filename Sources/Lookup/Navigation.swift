import AppKit
import PDFKit

// Going back and forward after a jump (⌘[ / ⌘]), reopening closed tabs (⇧⌘T) and restoring the last
// session (⌃⇧T). Everything here is plain data except the small PDFView extension.

// MARK: - Reading position

/// A place in a PDF: the page (0-based) and the point on it (page space) at the top-left of the view,
/// plus the zoom when it isn't "fit width" (nil = fit). Saved with sessions and closed tabs.
struct ReadingPosition: Codable, Equatable, Sendable {
    var page: Int
    var x: Double
    var y: Double
    var scale: Double?
    /// Whether the page was kept fitted in the view (⌘0). Optional, so older sessions still load.
    var fitsPage: Bool? = nil
    /// The tab's page layout (`PageLayout` raw value; nil: Single Page Continuous) and whether, with two pages, the
    /// first is alone. Optional, so older sessions still load; an unknown layout reads as the standard one.
    var layout: String? = nil
    var coverAlone: Bool? = nil

    /// How far down its page this point is as the page is shown (bigger is lower). Page space is turned by the
    /// page's rotation: on a page turned a quarter, "down" runs along x.
    func down(rotation: Int) -> Double {
        switch (rotation % 360 + 360) % 360 {
        case 90: x
        case 180: y
        case 270: -x
        default: -y
        }
    }

    /// How far right on its page this point is as the page is shown (bigger is further right), like `down`.
    func across(rotation: Int) -> Double {
        switch (rotation % 360 + 360) % 360 {
        case 90: y
        case 180: -x
        case 270: -y
        default: x
        }
    }

    /// Whether this is earlier in the PDF than `other`: an earlier page, or higher up the same one (as shown, on a
    /// page with that `rotation`) by more than a couple of points.
    func comesBefore(_ other: ReadingPosition, rotation: Int = 0) -> Bool {
        page != other.page ? page < other.page : down(rotation: rotation) < other.down(rotation: rotation) - 2
    }

    /// Whether `other` is somewhere else (a different page, or moved by more than a couple of points).
    func isFar(from other: ReadingPosition) -> Bool {
        page != other.page || abs(x - other.x) > 2 || abs(y - other.y) > 2
    }
}

extension PDFView {
    /// The line being read: a little below the top edge of the view (15%, at most 120pt), or the bottom edge once
    /// scrolled to the very end, since the last pages can't scroll up to the top. One position per page the line
    /// crosses, in page order: two when pages sit side by side (`ContentsIndex.entry(lines:)` and
    /// `PDFDocument.bookmark(in:at:)` pick from them). The contents panel highlights the entry there and ⌘; picks it.
    var readingLines: [ReadingPosition] { lines(followingEnd: true) }

    /// Goes to a table of contents entry's place without moving sideways while its spot is already in view across, as
    /// Find does: PDFKit puts the spot (a heading's left edge) at the view's left edge, which shifted a page narrower
    /// than the view (the document is as wide as its widest page) partly under the contents panel. A spot off to the
    /// side (zoomed in) is still scrolled to; a turned page, or another document's page (a scan's text copy), goes as is.
    func goKeepingSideways(to destination: PDFDestination) {
        let unspecified = kPDFDestinationUnspecifiedValue
        let point = destination.point
        guard let page = destination.page, page.document === document, page.rotation % 360 == 0,
              point.x != unspecified, point.x.isFinite else { go(to: destination); return }
        let shown = convert(point, from: page)
        guard shown.x >= bounds.minX, shown.x <= bounds.maxX - 40 else { go(to: destination); return }
        let kept = PDFDestination(page: page, at: CGPoint(x: unspecified, y: point.y))
        kept.zoom = destination.zoom
        go(to: kept)
    }

    /// The same line a little below the top, even at the very end: a new bookmark is named after the entry there, as
    /// it marks the top of the window (the bottom edge can be a screen further on, even another page).
    var readingLinesBelowTop: [ReadingPosition] { lines(followingEnd: false) }

    private func lines(followingEnd: Bool) -> [ReadingPosition] {
        guard let document, bounds.height > 0 else { return [] }
        let probeY: CGFloat
        if followingEnd, isScrolledToEnd {
            probeY = isFlipped ? bounds.maxY - 1 : bounds.minY + 1
        } else {
            let drop = min(bounds.height * 0.15, 120)
            probeY = isFlipped ? bounds.minY + drop : bounds.maxY - drop
        }
        // A quarter in from each side: with two pages side by side, one on each (the view's middle is the gap
        // between them); with one page, both on it.
        var found: [ReadingPosition] = []
        for probeX in [bounds.minX + bounds.width / 4, bounds.maxX - bounds.width / 4] {
            let probe = NSPoint(x: probeX, y: probeY)
            guard let page = page(for: probe, nearest: true) else { continue }
            let index = document.index(for: page)
            guard index != NSNotFound, !found.contains(where: { $0.page == index }) else { continue }
            let point = convert(probe, to: page)
            found.append(ReadingPosition(page: index, x: Double(point.x), y: Double(point.y), scale: nil))
        }
        return found.sorted { $0.page < $1.page }
    }

    /// The pages from the view's top edge to its bottom edge. (`visiblePages` is briefly empty after a long jump,
    /// and its change notice comes before it's right again.)
    /// The clip view the pages scroll in (PDFKit keeps the scroll view inside).
    var clipView: NSClipView? { documentView?.enclosingScrollView?.contentView }

    var pagesInView: ClosedRange<Int>? {
        guard let document, document.pageCount > 0 else { return nil }
        // A quarter in from each side too: with two pages side by side, the middle is the gap between them.
        let xs = [bounds.minX + bounds.width / 4, bounds.midX, bounds.maxX - bounds.width / 4]
        let edges = xs.flatMap { x in [NSPoint(x: x, y: bounds.minY + 1), NSPoint(x: x, y: bounds.maxY - 1)] }
            .compactMap { page(for: $0, nearest: true) }.map { document.index(for: $0) }
        guard let first = edges.min(), let last = edges.max() else { return nil }
        return first...last
    }

    /// True when the PDF is taller than its view and scrolled all the way down.
    var isScrolledToEnd: Bool {
        guard let scrollView = documentView?.enclosingScrollView, let document = scrollView.documentView else { return false }
        let visible = scrollView.documentVisibleRect
        let content = document.bounds
        guard content.height > visible.height + 1 else { return false }
        return document.isFlipped ? visible.maxY >= content.maxY - 1 : visible.minY <= content.minY + 1
    }

    /// The rotation of page `index` (0 if there's no such page).
    func rotation(ofPage index: Int) -> Int { document?.rotation(ofPage: index) ?? 0 }

    /// Where the reader is now (the top-left of the view), with the zoom if it isn't "fit width".
    var readingPosition: ReadingPosition? {
        guard let destination = currentDestination, let document else { return nil }
        var position = ReadingPosition(destination: destination, in: document, scale: autoScales ? nil : scaleFactor)
        if (self as? ReaderView)?.fitsPage == true { position?.fitsPage = true }
        let layout = PageLayout(displayMode)
        if layout != .standard { position?.layout = layout.rawValue }
        if displaysAsBook { position?.coverAlone = true }
        return position
    }

    /// Scrolls to `position`. With `applyingScale`, also restores its layout and zoom (nil = fit width; a fitted
    /// page is fitted again, to this view's size).
    func go(to position: ReadingPosition, applyingScale: Bool) {
        guard let document, document.pageCount > 0,
              let page = document.page(at: min(max(position.page, 0), document.pageCount - 1)) else { return }
        if applyingScale {
            let layout = position.layout.flatMap(PageLayout.init(rawValue:)) ?? .standard
            if displayMode != layout.mode { displayMode = layout.mode }
            if displaysAsBook != (position.coverAlone == true) { displaysAsBook = position.coverAlone == true }
            if position.fitsPage == true, let view = self as? ReaderView, view.applyFitPageScale(for: page) {
                // fitted below
            } else if let scale = position.scale {
                autoScales = false
                scaleFactor = CGFloat(scale)
            } else {
                autoScales = true
            }
            layoutDocumentView()
        }
        go(to: PDFDestination(page: page, at: NSPoint(x: position.x, y: position.y)))
        // The saved point is on a page, so the gap above a fitted page is lost: centre it again.
        if applyingScale, position.fitsPage == true { (self as? ReaderView)?.centerPageIfWhollyInView() }
    }
}

extension ReadingPosition {
    init?(destination: PDFDestination, in document: PDFDocument, scale: CGFloat?) {
        guard let page = destination.page else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        self.init(page: index, x: Double(destination.point.x), y: Double(destination.point.y), scale: scale.map(Double.init))
    }
}

// MARK: - Back / forward

/// One tab's back and forward lists, like a browser's. A jump (a link, a table of contents entry)
/// records where the reader was; going back remembers where it left so forward can return.
struct NavigationHistory: Equatable, Sendable {
    private(set) var back: [ReadingPosition] = []
    private(set) var forward: [ReadingPosition] = []
    /// The oldest places are forgotten beyond this many.
    static let limit = 50

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    /// A jump left `from`: it goes on the back list, and the forward list is dropped.
    mutating func recordJump(from: ReadingPosition) {
        if back.last.map({ $0.isFar(from: from) }) ?? true { back.append(from) }
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
        forward.removeAll()
    }

    /// Where ⌘[ goes from `current` (nil if there's nowhere to go back to).
    mutating func goBack(from current: ReadingPosition) -> ReadingPosition? {
        guard let target = back.popLast() else { return nil }
        forward.append(current)
        return target
    }

    /// Where ⌘] goes from `current`.
    mutating func goForward(from current: ReadingPosition) -> ReadingPosition? {
        guard let target = forward.popLast() else { return nil }
        back.append(current)
        return target
    }
}

// MARK: - Closed tabs and sessions

/// A tab as it's saved: the file and where the reader was.
struct SavedTab: Codable, Equatable, Sendable {
    var path: String
    var position: ReadingPosition?
    /// A macOS file bookmark, which follows the file through renames and moves made while Lookup wasn't watching
    /// it (closed, or the tab closed), and the PDF's page count, to tell it leads to the same PDF. Optional, so older
    /// sessions still load.
    var bookmark: Data? = nil
    var pageCount: Int? = nil

    var url: URL { URL(fileURLWithPath: path) }

    /// The tab with its file where it is now: its path, else (gone from there) where its bookmark leads, if that's
    /// the same PDF (its page count) and not in a Trash. Asked only when the path is gone, never showing macOS's own
    /// prompts or mounting a disk.
    func located() -> SavedTab {
        guard !FileManager.default.fileExists(atPath: path), let bookmark else { return self }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil,
                                 bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path), !FileRename.isInTrash(url.path) else { return self }
        if let pageCount, CGPDFDocument(url as CFURL)?.numberOfPages != pageCount { return self }
        var found = self
        found.path = FileRename.shownPath(url.standardizedFileURL.path)
        return found
    }
}

/// A reader window as it's saved: its tabs in order, the selected one, its frame, and its split if any.
struct SavedWindow: Codable, Equatable, Sendable {
    var tabs: [SavedTab]
    var selected: Int
    var frame: String?   // NSStringFromRect
    /// In a split, the other half's tab (`selected` is the half the reader was in).
    var splitPartner: Int? = nil
    /// In a split, whether the half the reader was in is the first (left or top) one.
    var focusedFirst: Bool? = nil
    /// The name given with Window ▸ Name Window… (nil: called after its PDF).
    var name: String? = nil
}

/// Something ⇧⌘T can bring back: one tab, or a whole window that was closed.
enum ClosedItem: Equatable, Sendable {
    case tab(SavedTab)
    case window(SavedWindow)
}

/// Tabs and windows closed since launch, most recent last. Not kept across launches (the last
/// session is, see `Session`).
@MainActor
final class RecentlyClosed {
    static let shared = RecentlyClosed()
    static let limit = 20

    private(set) var items: [ClosedItem] = []

    func add(_ item: ClosedItem) {
        items.append(item)
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
    }

    func popLast() -> ClosedItem? { items.popLast() }

    /// A file was renamed or moved: closed tabs of it reopen it at `new`.
    func fileMoved(from old: String, to new: String) {
        func moved(_ tab: SavedTab) -> SavedTab {
            var tab = tab
            if FileRename.samePlace(tab.path, old) { tab.path = new }
            return tab
        }
        items = items.map { item -> ClosedItem in
            switch item {
            case .tab(let tab):
                return .tab(moved(tab))
            case .window(var window):
                window.tabs = window.tabs.map(moved)
                return .window(window)
            }
        }
    }
}

/// The windows and tabs open when Lookup last quit, for ⌃⇧T. Kept in UserDefaults.
@MainActor
enum Session {
    private static let key = "lastSession"

    static var saved: [SavedWindow] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let windows = try? JSONDecoder().decode([SavedWindow].self, from: data) else { return [] }
        return windows
    }

    /// Saves `windows` (front to back). An empty list keeps the previous session: quitting with nothing
    /// open shouldn't erase what ⌃⇧T would bring back.
    static func save(_ windows: [SavedWindow]) {
        let windows = windows.filter { !$0.tabs.isEmpty }
        guard !windows.isEmpty, let data = try? JSONEncoder().encode(windows) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// MARK: - Quitting

/// Whether ⌘Q should ask first: the setting is on, PDFs are open, and the quit came from the menu or
/// the keyboard. Quitting from the Dock, by a script, or at log out / shut down arrives as an Apple
/// event, and never asks (a shutdown mustn't wait on an alert).
enum QuitWarning {
    static func shouldAsk(enabled: Bool, openTabs: Int, fromAppleEvent: Bool) -> Bool {
        enabled && openTabs > 0 && !fromAppleEvent
    }

    /// "7 PDFs are open." and how to get them back.
    static func message(openTabs: Int, restoreShortcut: String?) -> String {
        let count = openTabs == 1 ? "1 PDF is open." : "\(openTabs) PDFs are open."
        let restore = restoreShortcut.map { " (\($0))" } ?? ""
        return count + " You can open them again later with File ▸ Restore Last Session\(restore)."
    }
}

extension PDFDocument {
    /// The rotation of page `index` (0 if there's no such page).
    func rotation(ofPage index: Int) -> Int { page(at: index)?.rotation ?? 0 }
}
