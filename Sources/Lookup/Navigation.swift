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

    /// Whether this is earlier in the PDF than `other` (an earlier page, or higher up the same one by more than a
    /// couple of points).
    func comesBefore(_ other: ReadingPosition) -> Bool {
        page != other.page ? page < other.page : y > other.y + 2
    }

    /// Whether `other` is somewhere else (a different page, or moved by more than a couple of points).
    func isFar(from other: ReadingPosition) -> Bool {
        page != other.page || abs(x - other.x) > 2 || abs(y - other.y) > 2
    }
}

extension PDFView {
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

    var url: URL { URL(fileURLWithPath: path) }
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
