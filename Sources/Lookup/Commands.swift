import AppKit

/// A menu command whose keyboard shortcut can be changed in Settings.
struct Command {
    let id: String              // stable key used when saving shortcuts
    let title: String           // menu title
    let settingsTitle: String   // label in Settings
    let action: Selector
    let defaultShortcut: Shortcut?
    let tag: Int

    init(id: String, title: String, settingsTitle: String? = nil, action: Selector,
         shortcut: Shortcut?, tag: Int = 0) {
        self.id = id
        self.title = title
        self.settingsTitle = settingsTitle ?? title
        self.action = action
        self.defaultShortcut = shortcut
        self.tag = tag
    }
}

/// Every customizable command, with its default shortcut. Add new commands here.
@MainActor
enum Commands {
    static let open = Command(
        id: "open", title: "Open…",
        action: #selector(AppDelegate.openDocument(_:)), shortcut: Shortcut("o", .command))
    static let closeTab = Command(
        id: "closeTab", title: "Close Tab",
        action: #selector(ReaderWindowController.closeTab(_:)), shortcut: Shortcut("w", .command))
    static let closeWindow = Command(
        id: "closeWindow", title: "Close Window",
        action: #selector(NSWindow.performClose(_:)), shortcut: Shortcut("W", [.command, .shift]))

    /// The search bar over the window: find an open tab or a recent PDF.
    static let searchTabs = Command(
        id: "searchTabs", title: "Search Tabs…", settingsTitle: "Search Tabs and Recent PDFs",
        action: #selector(ReaderWindowController.searchTabs(_:)), shortcut: Shortcut("k", .command))

    /// Bring back the last closed tab (or window), or every window from when Lookup last quit.
    static let reopenClosedTab = Command(
        id: "reopenClosedTab", title: "Reopen Closed Tab",
        action: #selector(AppDelegate.reopenClosedTab(_:)), shortcut: Shortcut("T", [.command, .shift]))
    /// A copy of the PDF in a folder you choose (a PDF in a temporary folder is then read from the copy).
    static let saveCopy = Command(
        id: "saveCopy", title: "Save a Copy…", settingsTitle: "Save a Copy of the PDF",
        action: #selector(ReaderWindowController.saveCopy(_:)), shortcut: Shortcut("S", [.command, .shift]))
    static let renameFile = Command(
        id: "renameFile", title: "Rename…", settingsTitle: "Rename the PDF",
        action: #selector(ReaderWindowController.renameFile(_:)), shortcut: nil)
    static let restoreSession = Command(
        id: "restoreSession", title: "Restore Last Session", settingsTitle: "Restore Tabs From Last Quit",
        action: #selector(AppDelegate.restoreLastSession(_:)), shortcut: Shortcut("T", [.control, .shift]))

    /// Back to where a link or a table of contents entry jumped from, and forward again.
    static let goBack = Command(
        id: "goBack", title: "Back", settingsTitle: "Back (Before a Link or Contents Jump)",
        action: #selector(ReaderWindowController.goBackInPDF(_:)), shortcut: Shortcut("[", .command))
    static let goForward = Command(
        id: "goForward", title: "Forward",
        action: #selector(ReaderWindowController.goForwardInPDF(_:)), shortcut: Shortcut("]", .command))

    /// Type a page number to go to (the page box at the bottom right). ⌘G stays Find Next.
    static let goToPage = Command(
        id: "goToPage", title: "Go to Page…",
        action: #selector(ReaderWindowController.goToPageNumber(_:)), shortcut: Shortcut("g", [.command, .option]))

    /// ⌥⌘C: copy the selection as laid out (⌘C copies clean paragraphs).
    static let copyAsLaidOut = Command(
        id: "copyAsLaidOut", title: "Copy As Laid Out", settingsTitle: "Copy Text As Laid Out (Line Breaks Kept)",
        action: #selector(ReaderView.copyAsLaidOut(_:)), shortcut: Shortcut("c", [.command, .option]))

    /// Highlights and notes: ⇧⌘H highlights the selection (with nothing selected it starts or stops marker mode;
    /// its menu title follows), ⇧⌘N adds a note. Shift-letter shortcuts arrive as capitals.
    static let highlight = Command(
        id: "highlight", title: "Highlight", settingsTitle: "Highlight the Selection, or Start / Stop Marker Mode",
        action: #selector(ReaderWindowController.highlightOrMark(_:)), shortcut: Shortcut("H", [.command, .shift]))
    static let addNote = Command(
        id: "addNote", title: "Add Note", settingsTitle: "Add a Note (to the Selection, or at the Pointer)",
        action: #selector(ReaderWindowController.addNote(_:)), shortcut: Shortcut("N", [.command, .shift]))
    static let copyHighlights = Command(
        id: "copyHighlights", title: "Copy Highlights and Notes", settingsTitle: "Copy This PDF’s Highlights and Notes",
        action: #selector(ReaderWindowController.copyHighlightsAndNotes(_:)), shortcut: nil)
    static let clearHighlights = Command(
        id: "clearHighlights", title: "Clear All Highlights and Notes…", settingsTitle: "Clear All of This PDF’s Highlights and Notes",
        action: #selector(ReaderWindowController.clearAllHighlights(_:)), shortcut: nil)

    /// Bookmarks: ⌘D marks the spot; Go ▸ Bookmarks lists them, with Next / Previous; ⌘; searches this PDF's
    /// contents, bookmarks and highlights. ⌘; arrives as ";" (see the shortcut encoding notes).
    static let addBookmark = Command(
        id: "addBookmark", title: "Add Bookmark", settingsTitle: "Add a Bookmark Here",
        action: #selector(ReaderWindowController.addBookmark(_:)), shortcut: Shortcut("d", .command))
    static let nextBookmark = Command(
        id: "nextBookmark", title: "Next Bookmark",
        action: #selector(ReaderWindowController.nextBookmark(_:)), shortcut: nil)
    static let previousBookmark = Command(
        id: "previousBookmark", title: "Previous Bookmark",
        action: #selector(ReaderWindowController.previousBookmark(_:)), shortcut: nil)
    static let clearBookmarks = Command(
        id: "clearBookmarks", title: "Clear All Bookmarks…", settingsTitle: "Clear All of This PDF’s Bookmarks",
        action: #selector(ReaderWindowController.clearAllBookmarks(_:)), shortcut: nil)
    static let searchContents = Command(
        id: "searchContents", title: "Search Contents, Bookmarks and Highlights…",
        settingsTitle: "Search This PDF’s Contents, Bookmarks and Highlights",
        action: #selector(ReaderWindowController.searchContentsAndBookmarks(_:)), shortcut: Shortcut(";", .command))

    /// The find bar over the page: search the PDF's text.
    static let find = Command(
        id: "find", title: "Find…", settingsTitle: "Find in PDF",
        action: #selector(ReaderWindowController.findInPDF(_:)), shortcut: Shortcut("f", .command))
    /// Reading a scanned PDF's text (OCR); while it reads, the item stops it ("Stop Reading Text").
    static let readText = Command(
        id: "readText", title: "Read Text", settingsTitle: "Read the Text of a Scanned PDF",
        action: #selector(ReaderWindowController.readText(_:)), shortcut: nil)
    static let forgetText = Command(
        id: "forgetText", title: "Forget Text…", settingsTitle: "Forget a Scanned PDF’s Text",
        action: #selector(ReaderWindowController.forgetText(_:)), shortcut: nil)
    static let findNext = Command(
        id: "findNext", title: "Find Next", settingsTitle: "Next Match",
        action: #selector(ReaderWindowController.findNextMatch(_:)), shortcut: Shortcut("g", .command))
    static let findPrevious = Command(
        id: "findPrevious", title: "Find Previous", settingsTitle: "Previous Match",
        action: #selector(ReaderWindowController.findPreviousMatch(_:)), shortcut: Shortcut("G", [.command, .shift]))
    static let findWithSelection = Command(
        id: "findWithSelection", title: "Use Selection for Find", settingsTitle: "Find Selected Text",
        action: #selector(ReaderWindowController.findWithSelection(_:)), shortcut: Shortcut("e", .command))

    /// Quick tap: the previously active tab. Held longer (or tapped again), it walks down the sidebar from where it
    /// started; with quick taps off in Settings, every tap goes to the next tab. In a split, it stays in the half
    /// you're in.
    static let recentTab = Command(
        id: "recentTab", title: "Switch to Recent Tab", settingsTitle: "Switch Tab (Quick Tap: Last Active)",
        action: #selector(ReaderWindowController.switchToRecentTab(_:)), shortcut: Shortcut("\t", .control))
    static let recentTabReverse = Command(
        id: "recentTabReverse", title: "Switch to Recent Tab (Reverse)", settingsTitle: "Switch Tab, Upward",
        action: #selector(ReaderWindowController.switchToRecentTabReverse(_:)),
        shortcut: Shortcut("\u{19}", [.control, .shift]))   // ⌃⇧⇥ arrives as "backtab"
    static let nextTab = Command(
        id: "nextTab", title: "Show Next Tab", settingsTitle: "Next Tab in List",
        action: #selector(ReaderWindowController.selectNextTab(_:)),
        shortcut: Shortcut("\u{F701}", [.command, .option]))   // ⌥⌘↓
    static let previousTab = Command(
        id: "previousTab", title: "Show Previous Tab", settingsTitle: "Previous Tab in List",
        action: #selector(ReaderWindowController.selectPreviousTab(_:)),
        shortcut: Shortcut("\u{F700}", [.command, .option]))   // ⌥⌘↑
    static let goToTab: [Command] = (1...9).map { number in
        let last = number == 9
        return Command(
            id: last ? "lastTab" : "tab\(number)",
            title: last ? "Last Tab" : "Tab \(number)",
            settingsTitle: last ? "Go to Last Tab" : "Go to Tab \(number)",
            action: #selector(ReaderWindowController.selectTabByNumber(_:)),
            shortcut: Shortcut("\(number)", .command), tag: number)
    }

    /// Windows: find a window (the ⌘K bar listing windows), move the current tab into a window of its own, name a
    /// window, bring every other window's tabs into this one. (Window ▸ Merge Window With, for one chosen window, is a list, not a command.)
    static let searchWindows = Command(
        id: "searchWindows", title: "Search Windows…", settingsTitle: "Search Windows",
        action: #selector(ReaderWindowController.searchWindows(_:)), shortcut: Shortcut("l", .command))
    static let openInNewWindow = Command(
        id: "openInNewWindow", title: "Open in New Window", settingsTitle: "Open Tab in New Window",
        action: #selector(ReaderWindowController.openTabInNewWindow(_:)), shortcut: Shortcut("w", .control))
    static let nameWindow = Command(
        id: "nameWindow", title: "Name Window…",
        action: #selector(ReaderWindowController.nameThisWindow(_:)), shortcut: nil)
    static let mergeAllWindows = Command(
        id: "mergeAllWindows", title: "Merge All Windows",
        action: #selector(ReaderWindowController.mergeAllReaderWindows(_:)), shortcut: Shortcut("W", [.control, .shift]))

    /// ⌘0: the whole page in view. It keeps fitting when the view changes size, until another zoom.
    static let fitPage = Command(
        id: "fitPage", title: "Fit Page",
        action: #selector(ReaderWindowController.fitPageInView(_:)), shortcut: Shortcut("0", .command))

    /// View ▸ Page Layout: the four layouts (one action, the tag says which) and Cover Alone. No default shortcuts.
    static let pageLayouts: [Command] = PageLayout.allCases.enumerated().map { index, layout in
        Command(id: "layout" + layout.rawValue.prefix(1).uppercased() + layout.rawValue.dropFirst(), title: layout.title,
                settingsTitle: "Page Layout: \(layout.title)", action: #selector(ReaderWindowController.setPageLayout(_:)),
                shortcut: nil, tag: index)
    }
    static let coverAlone = Command(
        id: "coverAlone", title: "Cover Alone", settingsTitle: "Page Layout: Cover Alone (Two Pages Like a Book)",
        action: #selector(ReaderWindowController.toggleCoverAlone(_:)), shortcut: nil)
    /// View ▸ Next Page / Previous Page (they were in the page's right-click menu, PDFKit's). No default shortcuts.
    static let nextPage = Command(
        id: "nextPage", title: "Next Page", action: #selector(ReaderWindowController.nextPageInPDF(_:)), shortcut: nil)
    static let previousPage = Command(
        id: "previousPage", title: "Previous Page", action: #selector(ReaderWindowController.previousPageInPDF(_:)), shortcut: nil)

    /// Page colours: ⇧⌘D goes to the next theme (Normal → Sepia → Dark → the owner's own); making and editing themes.
    static let cyclePageColors = Command(
        id: "cyclePageColors", title: "Next Page Colours", settingsTitle: "Next Page Colours Theme",
        action: #selector(AppDelegate.cyclePageColors(_:)), shortcut: Shortcut("D", [.command, .shift]))
    static let newPageTheme = Command(
        id: "newPageTheme", title: "New Theme…", settingsTitle: "New Page Colours Theme",
        action: #selector(AppDelegate.newPageTheme(_:)), shortcut: nil)
    static let editPageThemes = Command(
        id: "editPageThemes", title: "Edit Themes…", settingsTitle: "Edit Page Colours Themes",
        action: #selector(AppDelegate.editPageThemes(_:)), shortcut: nil)

    static let toggleTabPosition = Command(
        id: "toggleTabPosition", title: "Move Tabs to Top", settingsTitle: "Move Tabs Between Side and Top",
        action: #selector(AppDelegate.toggleTabPosition(_:)), shortcut: Shortcut("t", [.command, .option]))
    static let toggleTabsHidden = Command(
        id: "toggleTabsHidden", title: "Hide Sidebar", settingsTitle: "Show or Hide Sidebar",
        action: #selector(AppDelegate.toggleTabsHidden(_:)), shortcut: Shortcut("s", [.command, .control]))
    /// Lookup's own links in a book: references to its equations, figures, sections and citations (ReferenceLinks.swift).
    static let makeLinks = Command(
        id: "makeLinks", title: "Make Links and Contents…",
        settingsTitle: "Make Links and a Table of Contents (Choose Which)",
        action: #selector(ReaderWindowController.makeLinks(_:)), shortcut: nil)
    /// A table of contents from the printed Contents page (MadeContents.swift), switched, removed.
    static let makeContents = Command(
        id: "makeContents", title: "Make Table of Contents", settingsTitle: "Make a Table of Contents From the Printed Contents",
        action: #selector(ReaderWindowController.makeContents(_:)), shortcut: nil)
    static let useOwnContents = Command(
        id: "useOwnContents", title: "Use the PDF’s Own Table of Contents",
        settingsTitle: "Switch Between the PDF’s Own and Lookup’s Table of Contents",
        action: #selector(ReaderWindowController.toggleOwnContents(_:)), shortcut: nil)
    static let removeContents = Command(
        id: "removeContents", title: "Remove Table of Contents", settingsTitle: "Remove the Table of Contents Lookup Made",
        action: #selector(ReaderWindowController.removeContents(_:)), shortcut: nil)
    static let removeLinks = Command(
        id: "removeLinks", title: "Remove Links", settingsTitle: "Remove the Links Lookup Made",
        action: #selector(ReaderWindowController.removeLinks(_:)), shortcut: nil)
    static let toggleContents = Command(
        id: "toggleContents", title: "Show Table of Contents", settingsTitle: "Show or Hide Table of Contents",
        action: #selector(AppDelegate.toggleContents(_:)), shortcut: Shortcut("c", [.command, .control]))

    /// Split view: two tabs at once. ⌘\ splits with the previous tab (or ends the split), ⇧⌘\ asks which
    /// PDF goes in the other half. ⇧\ arrives as "|" (see the shortcut encoding notes).
    static let toggleSplit = Command(
        id: "toggleSplit", title: "Split View With Previous Tab", settingsTitle: "Split With Previous Tab, or Close Split",
        action: #selector(ReaderWindowController.toggleSplitView(_:)), shortcut: Shortcut("\\", .command))
    static let splitWithChosen = Command(
        id: "splitWithChosen", title: "Split View With…", settingsTitle: "Split, Choosing the Other PDF",
        action: #selector(ReaderWindowController.splitWithChosenPDF(_:)), shortcut: Shortcut("|", [.command, .shift]))
    static let openInSplit = Command(
        id: "openInSplit", title: "Open in Split View", settingsTitle: "Open This PDF in the Other Half",
        action: #selector(ReaderWindowController.openInSplitView(_:)), shortcut: nil)
    static let switchSplitHalf = Command(
        id: "switchSplitHalf", title: "Switch to Other Half",
        action: #selector(ReaderWindowController.switchSplitHalf(_:)), shortcut: Shortcut("\\", [.command, .option]))
    static let swapSplitHalves = Command(
        id: "swapSplitHalves", title: "Swap Halves",
        action: #selector(ReaderWindowController.swapSplitHalves(_:)), shortcut: nil)
    static let toggleSplitStacked = Command(
        id: "toggleSplitStacked", title: "Stack Halves", settingsTitle: "Halves Side by Side or Stacked",
        action: #selector(AppDelegate.toggleSplitStacked(_:)), shortcut: Shortcut("\\", [.command, .control]))

    /// The Help window. ⌘? arrives as "?" with ⇧ held (see the shortcut encoding notes). Not `showHelp:`, which
    /// NSApplication implements itself (it looks for an Apple help book) and would catch first.
    static let showHelp = Command(
        id: "showHelp", title: "Lookup Help",
        action: #selector(AppDelegate.openHelp(_:)), shortcut: Shortcut("?", [.command, .shift]))
    static let showShortcutsHelp = Command(
        id: "showShortcutsHelp", title: "Keyboard Shortcuts", settingsTitle: "Keyboard Shortcuts (in Help)",
        action: #selector(AppDelegate.openShortcutsHelp(_:)), shortcut: nil)

    /// Sections shown in Settings, in order.
    static let groups: [(title: String, commands: [Command])] = [
        ("File", [open, reopenClosedTab, restoreSession, saveCopy, renameFile, closeTab, closeWindow]),
        ("Edit", [copyAsLaidOut]),
        ("Highlights", [highlight, addNote, copyHighlights, clearHighlights]),
        ("Go", [goBack, goForward, goToPage]),
        ("Bookmarks", [addBookmark, nextBookmark, previousBookmark, clearBookmarks, searchContents]),
        ("Find", [find, findNext, findPrevious, findWithSelection, readText, forgetText]),
        ("Tabs", [searchTabs, recentTab, recentTabReverse, nextTab, previousTab] + goToTab),
        ("Windows", [searchWindows, openInNewWindow, nameWindow, mergeAllWindows]),
        ("View", [toggleTabPosition, toggleTabsHidden, toggleContents, fitPage] + pageLayouts
            + [coverAlone, nextPage, previousPage, cyclePageColors, newPageTheme, editPageThemes]),
        ("Contents and Links", [makeLinks, removeLinks, makeContents, useOwnContents, removeContents]),
        ("Split View", [toggleSplit, splitWithChosen, openInSplit, switchSplitHalf, swapSplitHalves, toggleSplitStacked]),
        ("Help", [showHelp, showShortcutsHelp]),
    ]

    static let all: [Command] = groups.flatMap(\.commands)
}

/// Current shortcut for every Command: saves the user's changes and keeps the menu bar in sync.
@MainActor
final class ShortcutStore {
    static let shared = ShortcutStore()

    /// Posted after any shortcut changes.
    static let didChange = Notification.Name("LookupShortcutsDidChange")

    /// A user's choice for one command. `shortcut == nil` means "no shortcut".
    private struct Override: Codable {
        var shortcut: Shortcut?
    }

    private static let defaultsKey = "shortcuts"
    private var overrides: [String: Override]
    private var menuItems: [String: NSMenuItem] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([String: Override].self, from: data) {
            overrides = saved
        } else {
            overrides = [:]
        }
    }

    func shortcut(for command: Command) -> Shortcut? {
        if let override = overrides[command.id] { return override.shortcut }
        return command.defaultShortcut
    }

    /// Gives `command` a new shortcut (nil removes it). If another command was using that
    /// shortcut, it loses it, and that command is returned so the UI can say so.
    @discardableResult
    func set(_ shortcut: Shortcut?, for command: Command) -> Command? {
        var displaced: Command?
        if let shortcut {
            displaced = Commands.all.first { $0.id != command.id && self.shortcut(for: $0) == shortcut }
            if let displaced { overrides[displaced.id] = Override(shortcut: nil) }
        }
        overrides[command.id] = shortcut == command.defaultShortcut ? nil : Override(shortcut: shortcut)
        changed()
        return displaced
    }

    func restoreDefaults() {
        overrides = [:]
        changed()
    }

    /// Connects a menu item to its command so it always shows the current shortcut.
    func register(_ item: NSMenuItem, for command: Command) {
        menuItems[command.id] = item
        apply(command)
    }

    /// Where a command is in the menu bar, e.g. "View ▸ Swap Halves" (nil before the menus exist).
    func menuPath(for command: Command) -> String? {
        guard let item = menuItems[command.id] else { return nil }
        var titles = [item.title]
        var menu = item.menu
        while let current = menu, let parent = current.supermenu {
            if let owner = parent.items.first(where: { $0.submenu === current }) { titles.insert(owner.title, at: 0) }
            menu = parent
        }
        return titles.joined(separator: " ▸ ")
    }

    /// Title of a built-in menu item (such as "Quit Lookup") that already uses `shortcut`.
    func builtInMenuTitle(using shortcut: Shortcut) -> String? {
        let commandItems = Set(menuItems.values.map(ObjectIdentifier.init))
        func search(_ menu: NSMenu) -> String? {
            for item in menu.items {
                if let submenu = item.submenu, let title = search(submenu) { return title }
                guard !commandItems.contains(ObjectIdentifier(item)), !item.keyEquivalent.isEmpty,
                      // Items needing Fn (Window ▸ Fill is fn⌃F) can't clash: recorded shortcuts never include Fn.
                      !item.keyEquivalentModifierMask.contains(.function) else { continue }
                if Shortcut(item.keyEquivalent, item.keyEquivalentModifierMask) == shortcut { return item.title }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(search)
    }

    private func apply(_ command: Command) {
        guard let item = menuItems[command.id] else { return }
        let shortcut = shortcut(for: command)
        item.keyEquivalent = shortcut?.key ?? ""
        item.keyEquivalentModifierMask = shortcut?.modifiers ?? []

        // AppKit adds hidden ⌥ alternates (e.g. "Close All" after "Close Window"); keep them paired.
        if let menu = item.menu {
            let next = menu.index(of: item) + 1
            if next > 0, next < menu.numberOfItems, let alternate = menu.item(at: next), alternate.isAlternate {
                if let shortcut, !shortcut.modifiers.contains(.option) {
                    alternate.keyEquivalent = shortcut.key
                    alternate.keyEquivalentModifierMask = shortcut.modifiers.union(.option)
                    alternate.isHidden = false
                } else {
                    alternate.keyEquivalent = ""
                    alternate.isHidden = true
                }
            }
        }
    }

    private func changed() {
        if let data = try? JSONEncoder().encode(overrides) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        Commands.all.forEach(apply)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
