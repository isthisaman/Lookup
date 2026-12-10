import Foundation

/// App-wide settings, stored in UserDefaults.
@MainActor
enum Preferences {
    enum TabPosition: String {
        case side, top
    }

    /// Posted when any setting changes, except the remembered sizes (`sidebarWidth`, `contentsWidth`, `splitRatio`)
    /// and `tabBarAnimationDuration`.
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

    /// Downloads, the one folder every Mac has. (The owner's own list, with ~/Drive/Books, is saved in their settings.)
    static var defaultSearchFolders: [String] {
        [NSHomeDirectory() + "/Downloads"]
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

    /// Whether a PDF's own links that go to the wrong place are sent where Lookup's links would go, in a book whose
    /// links Lookup made (ReferenceLinks.swift). Off: the PDF's own are kept as they are.
    static var fixesWrongPDFLinks: Bool {
        get { defaults.object(forKey: "fixesWrongPDFLinks") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "fixesWrongPDFLinks"); changed() }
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

    /// Which side of the contents panel shows: the table of contents, or the PDF's bookmarks (the side last used).
    static var contentsShowsBookmarks: Bool {
        get { defaults.bool(forKey: "contentsShowsBookmarks") }
        set { defaults.set(newValue, forKey: "contentsShowsBookmarks"); changed() }
    }

    /// Whether ⌘C copies selected text as clean paragraphs (CopyText.swift); off, as laid out.
    static var copiesCleanText: Bool {
        get { defaults.object(forKey: "copiesCleanText") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "copiesCleanText"); changed() }
    }

    /// Page colours (PageColors.swift): the owner's own themes, in the order they were made.
    static var customPageThemes: [PageTheme] {
        get { PageThemeStorage.customThemes(in: defaults) }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: PageThemeStorage.themesKey)
            changed()
        }
    }

    /// Every theme: Normal, Sepia, Dark, then the owner's own (the menu's and ⇧⌘D's order).
    static var pageThemes: [PageTheme] { PageTheme.builtIn + customPageThemes }

    /// The theme every PDF's pages are drawn in (a deleted one means Normal).
    static var pageTheme: PageTheme {
        get { PageThemeStorage.choice(in: defaults).theme }
        set { defaults.set(newValue.id, forKey: PageThemeStorage.choiceKey); changed() }
    }

    /// Whether pictures and embedded figures keep their own colours (on white) while the rest is recoloured.
    static var leavesFiguresAlone: Bool {
        get { defaults.bool(forKey: PageThemeStorage.figuresKey) }
        set { defaults.set(newValue, forKey: PageThemeStorage.figuresKey); changed() }
    }

    /// Adds one of the owner's own themes and uses it.
    @discardableResult
    static func addPageTheme(name: String, paper: ThemeColor, ink: ThemeColor) -> PageTheme {
        let theme = PageTheme.custom(name: name, paper: paper, ink: ink)
        defaults.set(try? JSONEncoder().encode(customPageThemes + [theme]), forKey: PageThemeStorage.themesKey)
        pageTheme = theme
        return theme
    }

    /// Saves changes to one of the owner's own themes (pages in it redraw).
    static func updatePageTheme(_ theme: PageTheme) {
        var themes = customPageThemes
        guard let index = themes.firstIndex(where: { $0.id == theme.id }) else { return }
        themes[index] = theme
        customPageThemes = themes
    }

    /// Deletes one of the owner's own themes; if it was in use, pages go back to Normal.
    static func deletePageTheme(id: String) {
        if pageTheme.id == id { defaults.set(PageTheme.normal.id, forKey: PageThemeStorage.choiceKey) }
        customPageThemes = customPageThemes.filter { $0.id != id }
    }

    /// Highlights (Highlights.swift): the colours, in order (1 to 8; names optional).
    static var highlightColors: [HighlightColor] {
        get { HighlightColorStorage.colors(in: defaults) }
        set {
            let colors = Array(newValue.prefix(HighlightColor.maxCount))
            defaults.set(colors.isEmpty ? nil : try? JSONEncoder().encode(colors), forKey: HighlightColorStorage.colorsKey)
            changed()
        }
    }

    /// The colour new highlights take: the one used last (one that's gone means the first).
    static var highlightColorID: String {
        get {
            let colors = highlightColors
            let id = defaults.string(forKey: HighlightColorStorage.chosenKey)
            return colors.first { $0.id == id }?.id ?? colors[0].id
        }
        set {
            guard newValue != defaults.string(forKey: HighlightColorStorage.chosenKey) else { return }
            defaults.set(newValue, forKey: HighlightColorStorage.chosenKey)
            changed()
        }
    }

    /// Whether highlights take on the page colours (recoloured with Sepia, Dark…); off, they keep their own.
    static var highlightsFollowPageColors: Bool {
        get { defaults.object(forKey: HighlightColorStorage.followsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: HighlightColorStorage.followsKey); changed() }
    }

    /// LaTeX math in notes and bookmark names (MathText.swift): typeset `$…$` (else shown as typed).
    static var typesetsMath: Bool {
        get { defaults.object(forKey: "typesetsMath") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "typesetsMath"); changed() }
    }

    /// The owner's math shortcuts, one per line (`\abs{#1} = \left|#1\right|`); pre-filled the first time.
    static var mathShortcuts: String {
        get { defaults.string(forKey: "mathShortcuts") ?? MathShortcuts.defaultText }
        set { defaults.set(newValue, forKey: "mathShortcuts"); changed() }
    }

    /// Whether a formula SwiftMath can't read goes to an installed TeX (TeXFallback.swift).
    static var mathUsesTeX: Bool {
        get { defaults.object(forKey: "mathUsesTeX") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mathUsesTeX"); changed() }
    }

    /// The pdflatex chosen in Settings (nil: looked for in the usual places).
    static var texPath: String? {
        get { defaults.string(forKey: "texPath") }
        set { defaults.set(newValue, forKey: "texPath"); changed() }
    }

    /// Extra LaTeX packages for the TeX fallback ("cancel, slashed").
    static var texPackages: String {
        get { defaults.string(forKey: "texPackages") ?? "" }
        set { defaults.set(newValue, forKey: "texPackages"); changed() }
    }

    /// Whether the contents panel shows the Highlights side (else Contents or Bookmarks, `contentsShowsBookmarks`).
    static var contentsShowsHighlights: Bool {
        get { defaults.bool(forKey: "contentsShowsHighlights") }
        set { defaults.set(newValue, forKey: "contentsShowsHighlights"); changed() }
    }

    /// Tells every window that settings changed (after Restore Defaults removed some).
    static func notifyChanged() { changed() }

    private static func changed() {
        PageColors.use(PageThemeStorage.choice(in: defaults))   // read by page drawing on other threads (also after Restore Defaults)
        HighlightColors.use(HighlightColorStorage.palette(in: defaults))
        NotificationCenter.default.post(name: didChange, object: nil)
        MathText.settingsChanged()
    }
}
