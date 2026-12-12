import AppKit

/// The menu bar, built in code (no storyboard / nib).
/// Items made from a `Command` get their shortcut from `ShortcutStore`, so Settings can change them.
@MainActor
enum MainMenu {
    static func build() -> NSMenu {
        let bar = NSMenu()

        let appMenu = submenu("Lookup", in: bar)
        appMenu.addItem(withTitle: "About Lookup", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(withTitle: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Lookup", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Lookup", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu("File", in: bar)
        add(Commands.open, to: file)
        add(Commands.reopenClosedTab, to: file)
        add(Commands.restoreSession, to: file)
        file.addItem(.separator())
        add(Commands.saveCopy, to: file)
        add(Commands.renameFile, to: file)
        // Read Text here too (the owner's choice), a plain copy of the Edit ▸ Find item: same action, so the same
        // enabling and title; ShortcutStore keeps one item per command, so a shortcut shows on the Edit ▸ Find one.
        file.addItem(withTitle: Commands.readText.title, action: Commands.readText.action, keyEquivalent: "")
        file.addItem(.separator())
        add(Commands.closeTab, to: file)
        add(Commands.closeWindow, to: file)

        // Text fields (the ⌘K search bar) need these items for ⌘Z / ⌘X / ⌘V to work.
        let edit = submenu("Edit", in: bar)
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            .keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")   // clean paragraphs from a PDF
        add(Commands.copyAsLaidOut, to: edit)
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        add(Commands.highlight, to: edit)   // "Highlight", or "Start / Stop Marker Mode" with nothing selected
        add(Commands.addNote, to: edit)
        let highlightColours = submenu("Highlight Colour", in: edit)   // the colours, listed afresh each time it opens
        highlightColours.delegate = HighlightColorsMenu.shared
        add(Commands.copyHighlights, to: edit)
        add(Commands.clearHighlights, to: edit)
        edit.addItem(.separator())
        let find = submenu("Find", in: edit)
        add(Commands.find, to: find)
        add(Commands.findNext, to: find)
        add(Commands.findPrevious, to: find)
        add(Commands.findWithSelection, to: find)
        find.addItem(.separator())
        add(Commands.readText, to: find)
        add(Commands.forgetText, to: find)

        let view = submenu("View", in: bar)
        add(Commands.toggleTabPosition, to: view)   // title switches between "…to Top" / "…to Side"
        add(Commands.toggleTabsHidden, to: view)    // title switches between "Hide Sidebar" / "Show Sidebar"
        view.addItem(.separator())
        add(Commands.toggleContents, to: view)      // "Show / Hide Table of Contents"
        let links = submenu("Contents and Links", in: view)
        add(Commands.makeLinks, to: links)          // a sheet: links, a table of contents, or both
        add(Commands.removeLinks, to: links)
        links.addItem(.separator())
        add(Commands.makeContents, to: links)
        add(Commands.useOwnContents, to: links)     // "…Lookup's Table of Contents" while the PDF's own shows
        add(Commands.removeContents, to: links)
        view.addItem(.separator())
        add(Commands.fitPage, to: view)             // checked while the page is kept fitted
        let layouts = submenu("Page Layout", in: view)   // the tab's layout checked
        Commands.pageLayouts.forEach { add($0, to: layouts) }
        layouts.addItem(.separator())
        add(Commands.coverAlone, to: layouts)
        add(Commands.nextPage, to: view)
        add(Commands.previousPage, to: view)
        // The themes (the one in use checked) are listed afresh each time it opens, above these.
        let colours = submenu("Page Colours", in: view)
        colours.addItem(.separator())
        add(Commands.newPageTheme, to: colours)
        add(Commands.editPageThemes, to: colours)
        colours.addItem(.separator())
        add(Commands.cyclePageColors, to: colours)
        colours.delegate = PageThemesMenu.shared
        PageThemesMenu.shared.menuNeedsUpdate(colours)
        view.addItem(.separator())
        add(Commands.toggleSplit, to: view)         // "Split View With Previous Tab" / "Close Split View"
        add(Commands.splitWithChosen, to: view)
        add(Commands.openInSplit, to: view)
        add(Commands.switchSplitHalf, to: view)
        add(Commands.swapSplitHalves, to: view)
        add(Commands.toggleSplitStacked, to: view)  // "Stack Halves" / "Place Halves Side by Side"

        let go = submenu("Go", in: bar)
        add(Commands.goBack, to: go)
        add(Commands.goForward, to: go)
        go.addItem(.separator())
        add(Commands.goToPage, to: go)
        add(Commands.searchContents, to: go)
        go.addItem(.separator())
        add(Commands.addBookmark, to: go)
        let bookmarks = submenu("Bookmarks", in: go)   // this PDF's, listed afresh each time it opens
        bookmarks.delegate = BookmarksMenu.shared
        add(Commands.nextBookmark, to: go)
        add(Commands.previousBookmark, to: go)
        add(Commands.clearBookmarks, to: go)

        let window = submenu("Window", in: bar)
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        add(Commands.searchTabs, to: window)
        add(Commands.recentTab, to: window)
        add(Commands.recentTabReverse, to: window)
        add(Commands.nextTab, to: window)
        add(Commands.previousTab, to: window)
        let goToTab = submenu("Go to Tab", in: window)
        Commands.goToTab.forEach { add($0, to: goToTab) }
        window.addItem(.separator())
        add(Commands.searchWindows, to: window)
        add(Commands.openInNewWindow, to: window)
        add(Commands.nameWindow, to: window)
        add(Commands.mergeAllWindows, to: window)
        // Filled with the other windows each time it opens. Its action only greys it out when there are none.
        let mergeWith = submenu("Merge Window With", in: window)
        window.items.last?.action = #selector(ReaderWindowController.mergeWindowList(_:))
        mergeWith.delegate = MergeWindowList.shared
        window.addItem(.separator())
        NSApp.windowsMenu = window

        // As the app's help menu, macOS gives it a search field; HelpMenuSearch adds Lookup's topics to it.
        let help = submenu("Help", in: bar)
        add(Commands.showHelp, to: help)
        add(Commands.showShortcutsHelp, to: help)
        NSApp.helpMenu = help

        return bar
    }

    private static func add(_ command: Command, to menu: NSMenu) {
        let item = NSMenuItem(title: command.title, action: command.action, keyEquivalent: "")
        item.tag = command.tag
        menu.addItem(item)
        ShortcutStore.shared.register(item, for: command)
    }

    private static func submenu(_ title: String, in parent: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        parent.addItem(item)
        return menu
    }
}

/// Go ▸ Bookmarks: the bookmarks of the PDF in the half you're in, in page order, listed afresh each time it opens.
@MainActor
final class BookmarksMenu: NSObject, NSMenuDelegate {
    static let shared = BookmarksMenu()

    /// The reader whose bookmarks are listed: the key window's (none while Settings, Help or About is in front).
    /// Checks, whose windows are never key, set their own.
    var reader: () -> ReaderWindowController? = { NSApp.keyWindow?.windowController as? ReaderWindowController }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let list = reader()?.selectedTab?.bookmarks ?? []
        guard !list.isEmpty else {
            let none = NSMenuItem(title: "No Bookmarks", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
            return
        }
        for (index, bookmark) in list.enumerated() {
            let item = NSMenuItem(title: bookmark.name, action: #selector(ReaderWindowController.goToBookmark(_:)), keyEquivalent: "")
            item.tag = index
            if MathText.hasMath(bookmark.name) {   // its math as small pictures, in the menu's text colour
                var color = NSColor.labelColor
                NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                    color = NSColor.labelColor.usingColorSpace(.sRGB) ?? .labelColor
                }
                item.attributedTitle = MathText.attributed(bookmark.name, font: .menuFont(ofSize: 0), color: color,
                                                           failedColor: color, oneLine: true)
                item.toolTip = bookmark.name   // as typed
            }
            menu.addItem(item)
        }
    }
}

/// View ▸ Page Colours: every theme (Normal, Sepia, Dark, the owner's own), listed afresh each time it opens, above
/// New Theme…, Edit Themes… and Next Page Colours (which are commands, kept as they are).
@MainActor
final class PageThemesMenu: NSObject, NSMenuDelegate {
    static let shared = PageThemesMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where item.action == #selector(AppDelegate.setPageTheme(_:)) { menu.removeItem(item) }
        for (index, theme) in Preferences.pageThemes.enumerated() {
            let item = NSMenuItem(title: theme.name, action: #selector(AppDelegate.setPageTheme(_:)), keyEquivalent: "")
            item.tag = index
            menu.insertItem(item, at: index)
        }
    }
}

/// Window ▸ Merge Window With: the other reader windows, front to back, listed afresh each time it opens.
/// Choosing one brings its tabs into the window you're in.
@MainActor
final class MergeWindowList: NSObject, NSMenuDelegate {
    static let shared = MergeWindowList()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let reader = NSApp.keyWindow?.windowController as? ReaderWindowController else { return }
        for other in reader.otherReaders {
            let item = NSMenuItem(title: other.menuLabel, action: #selector(ReaderWindowController.mergeChosenWindow(_:)),
                                  keyEquivalent: "")
            item.tag = other.window?.windowNumber ?? 0   // not the controller itself: a menu item would keep it alive
            menu.addItem(item)
        }
    }
}
