import Foundation

/// App-wide settings, stored in UserDefaults.
@MainActor
enum Preferences {
    enum TabPosition: String {
        case side, top
    }

    /// Posted when `tabPosition`, `tabsHidden`, `showsSidebarAtLeftEdge` or `contentsShown` changes.
    static let didChange = Notification.Name("LookupPreferencesDidChange")

    private static var defaults: UserDefaults { .standard }

    /// Where the tab bar goes: a sidebar (vertical tabs) or a strip on top (horizontal tabs).
    static var tabPosition: TabPosition {
        get { TabPosition(rawValue: defaults.string(forKey: "tabPosition") ?? "") ?? .side }
        set { defaults.set(newValue.rawValue, forKey: "tabPosition"); changed() }
    }

    static var tabsHidden: Bool {
        get { defaults.bool(forKey: "tabsHidden") }
        set { defaults.set(newValue, forKey: "tabsHidden"); changed() }
    }

    /// Whether resting the pointer on a window's left edge shows the hidden sidebar (over the page).
    static var showsSidebarAtLeftEdge: Bool {
        get { defaults.object(forKey: "showsSidebarAtLeftEdge") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showsSidebarAtLeftEdge"); changed() }
    }

    /// Whether the table of contents panel is open (between the tab sidebar and the page).
    static var contentsShown: Bool {
        get { defaults.bool(forKey: "contentsShown") }
        set { defaults.set(newValue, forKey: "contentsShown"); changed() }
    }

    /// Seconds the sidebar / tab bar / contents panel take to slide in or out (0 = instant).
    static var tabBarAnimationDuration: Double {
        get { defaults.object(forKey: "tabBarAnimationDuration") as? Double ?? 0.25 }
        set { defaults.set(newValue, forKey: "tabBarAnimationDuration") }
    }

    /// Width of the tab sidebar, in points.
    static var sidebarWidth: Double {
        get { let width = defaults.double(forKey: "sidebarWidth"); return width > 0 ? width : 220 }
        set { defaults.set(newValue, forKey: "sidebarWidth") }
    }

    /// Width of the table of contents panel, in points.
    static var contentsWidth: Double {
        get { let width = defaults.double(forKey: "contentsWidth"); return width > 0 ? width : 260 }
        set { defaults.set(newValue, forKey: "contentsWidth") }
    }

    /// Whether a split shows its halves top and bottom instead of side by side.
    static var splitStacked: Bool {
        get { defaults.bool(forKey: "splitStacked") }
        set { defaults.set(newValue, forKey: "splitStacked"); changed() }
    }

    /// The first (left or top) half's share of a split, 0…1.
    static var splitRatio: Double {
        get { let ratio = defaults.double(forKey: "splitRatio"); return ratio > 0 && ratio < 1 ? ratio : 0.5 }
        set { defaults.set(newValue, forKey: "splitRatio") }
    }

    /// ⌃⇥: whether a quick tap goes to the last active tab (holding then walks the sidebar). Off, every ⌃⇥ goes
    /// straight to the next tab down the sidebar.
    static var quickTapGoesBack: Bool {
        get { defaults.object(forKey: "quickTapGoesBack") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "quickTapGoesBack"); changed() }
    }

    /// ⌃⇥ counts as a quick tap if the keys are let go within this many milliseconds.
    nonisolated static let quickTapRange = 50...1000
    static var quickTapMilliseconds: Int {
        get { (defaults.object(forKey: "quickTapMilliseconds") as? Int).map(clampQuickTap) ?? 200 }
        set { defaults.set(clampQuickTap(newValue), forKey: "quickTapMilliseconds"); changed() }
    }

    nonisolated static func clampQuickTap(_ milliseconds: Int) -> Int {
        min(max(milliseconds, quickTapRange.lowerBound), quickTapRange.upperBound)
    }

    /// Whether the search bar (⌘K) also finds PDFs in `searchFolders` and their subfolders.
    static var searchesFolders: Bool {
        get { defaults.object(forKey: "searchesFolders") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "searchesFolders"); changed() }
    }

    /// Folders (full paths) whose PDFs the search bar finds even when they've never been opened.
    static var searchFolders: [String] {
        get { defaults.stringArray(forKey: "searchFolders") ?? defaultSearchFolders }
        set { defaults.set(newValue, forKey: "searchFolders"); changed() }
    }

    /// Downloads and the owner's ~/Drive/Books.
    static var defaultSearchFolders: [String] {
        let home = NSHomeDirectory()
        return [home + "/Downloads", home + "/Drive/Books"]
    }

    /// Whether ⌘Q asks before quitting while PDFs are open.
    static var warnsBeforeQuitting: Bool {
        get { defaults.object(forKey: "warnsBeforeQuitting") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "warnsBeforeQuitting"); changed() }
    }

    /// Whether resting the pointer on a link to another place in the PDF shows a preview of where it goes.
    static var showsLinkPreviews: Bool {
        get { defaults.object(forKey: "showsLinkPreviews") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showsLinkPreviews"); changed() }
    }

    /// Link previews: how long the pointer rests on a link before its preview shows (ms), and the preview's largest
    /// width and height (points). Kept within these ranges.
    nonisolated static let linkPreviewDelayRange = 100...2000
    nonisolated static let linkPreviewWidthRange = 200...1200
    nonisolated static let linkPreviewHeightRange = 100...800
    static var linkPreviewDelay: Int {
        get { clamp(defaults.object(forKey: "linkPreviewDelay") as? Int ?? 400, linkPreviewDelayRange) }
        set { defaults.set(clamp(newValue, linkPreviewDelayRange), forKey: "linkPreviewDelay"); changed() }
    }
    static var linkPreviewWidth: Int {
        get { clamp(defaults.object(forKey: "linkPreviewWidth") as? Int ?? 600, linkPreviewWidthRange) }
        set { defaults.set(clamp(newValue, linkPreviewWidthRange), forKey: "linkPreviewWidth"); changed() }
    }
    static var linkPreviewHeight: Int {
        get { clamp(defaults.object(forKey: "linkPreviewHeight") as? Int ?? 240, linkPreviewHeightRange) }
        set { defaults.set(clamp(newValue, linkPreviewHeightRange), forKey: "linkPreviewHeight"); changed() }
    }

    nonisolated static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Tells every window that settings changed (after Restore Defaults removed some).
    static func notifyChanged() { changed() }

    private static func changed() {
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
