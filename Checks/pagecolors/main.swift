import AppKit
import PDFKit
@testable import Lookup

// UI checks for page colours (quiet): opened PDFs draw through ThemedPage; the menu, ⇧⌘D and Settings choose a theme;
// the New / Edit Theme box (a name is required, no two alike); deleting; Restore Defaults keeps the owner's themes;
// open page views redraw.
launchStart = CFAbsoluteTimeGetCurrent()

@MainActor
final class PageColorsHarness {
    var failures = 0, passes = 0

    var reader: ReaderWindowController? {
        NSApp.windows.compactMap { $0.windowController as? ReaderWindowController }.first { $0.window?.isVisible == true }
    }
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passes += 1 } else { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")"); fflush(stdout)
    }
    func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    /// A picture of `view` in Checks/out/pagecolors (for looking at the layout; not a check).
    func snapshot(_ view: NSView?, _ name: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let dir = ProcessInfo.processInfo.environment["HARNESS_OUT"] ?? NSTemporaryDirectory()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    func select(_ title: String) {
        guard let reader, let index = reader.tabs.firstIndex(where: { $0.title == title }) else { return }
        reader.selectTab(at: index)
    }
    func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }
    /// The theme items in View ▸ Page Colours, as the menu lists them when it opens.
    func menuThemes() -> [NSMenuItem] {
        guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu?
            .items.first(where: { $0.title == "Page Colours" })?.submenu else { return [] }
        PageThemesMenu.shared.menuNeedsUpdate(menu)
        return menu.items.filter { $0.action == #selector(AppDelegate.setPageTheme(_:)) }
    }
    func ticked(_ appDelegate: AppDelegate) -> [String] {
        menuThemes().filter { _ = appDelegate.validateMenuItem($0); return $0.state == .on }.map(\.title)
    }
    /// Waits until PDFKit has finished drawing what's on screen; the number of page draws so far.
    func settledDraws() async -> Int {
        var settled = ThemedPage.drawCount
        for _ in 0..<10 {
            await pause(300)
            if ThemedPage.drawCount == settled { break }
            settled = ThemedPage.drawCount
        }
        return settled
    }

    func run() async {
        await pause(900)
        guard let reader, reader.tabs.count == 2, let appDelegate = NSApp.delegate as? AppDelegate,
              let page = reader.selectedTab?.pdfView else {
            print("ABORT  expected one window with 2 tabs"); failures += 1; return
        }
        check("starts Normal, with no themes of yours", Preferences.pageTheme == .normal && Preferences.customPageThemes.isEmpty
              && PageColors.current.theme == .normal)
        check("opened PDFs draw through ThemedPage", reader.tabs.allSatisfy { $0.document.page(at: 0) is ThemedPage })

        // The menu: Normal, Sepia, Dark (ticked: Normal), then New Theme…, Edit Themes…, Next Page Colours (⇧⌘D).
        check("View ▸ Page Colours lists Normal, Sepia, Dark", menuThemes().map(\.title) == ["Normal", "Sepia", "Dark"])
        check("…with Normal ticked", ticked(appDelegate) == ["Normal"], "\(ticked(appDelegate))")
        check("New Theme… and Edit Themes… are there too", ShortcutStore.shared.menuPath(for: Commands.newPageTheme) == "View ▸ Page Colours ▸ New Theme…"
              && ShortcutStore.shared.menuPath(for: Commands.editPageThemes) == "View ▸ Page Colours ▸ Edit Themes…")
        check("⇧⌘D, in that menu", ShortcutStore.shared.shortcut(for: Commands.cyclePageColors) == Shortcut("D", [.command, .shift])
              && ShortcutStore.shared.menuPath(for: Commands.cyclePageColors) == "View ▸ Page Colours ▸ Next Page Colours")

        // Choosing Sepia from the menu: the setting, the drawing, the tick, and the page on screen draws again.
        var before = await settledDraws()
        if let sepia = menuThemes().first(where: { $0.title == "Sepia" }) { appDelegate.setPageTheme(sepia) }
        check("choosing Sepia sets it, for drawing too", Preferences.pageTheme == .sepia && PageColors.current.theme == .sepia)
        check("…ticks it", ticked(appDelegate) == ["Sepia"], "\(ticked(appDelegate))")
        await pause(800)
        check("…and the page on screen draws again", ThemedPage.drawCount > before && page.drawnColors.theme == .sepia,
              "\(ThemedPage.drawCount - before) page draws")
        appDelegate.cyclePageColors(nil)
        check("⇧⌘D: Sepia → Dark", Preferences.pageTheme == .dark && page.drawnColors.theme == .dark)

        // A new theme: New Theme… opens Settings ▸ General with the box.
        appDelegate.newPageTheme(nil)
        await pause(300)
        guard let editor = PageThemeEditor.current else { check("New Theme… opens the box", false); return }
        check("New Theme… opens the box on Settings", editor.window?.sheetParent === SettingsWindowController.shared.window
              && editor.editing == nil && editor.saveButton.title == "Create")
        check("…starting from the colours in use (Dark)", ThemeColor(editor.paperWell.color) == PageTheme.dark.paper)
        check("no name: Create stays off", !editor.saveButton.isEnabled && editor.message.stringValue.isEmpty)
        editor.nameField.stringValue = "   "
        editor.update()
        check("spaces only: still off", !editor.saveButton.isEnabled)
        editor.nameField.stringValue = "dark"
        editor.update()
        check("a name that's taken (any capitals): off, and it says why", !editor.saveButton.isEnabled
              && editor.message.stringValue == "There’s already a theme called “Dark”.", editor.message.stringValue)
        editor.nameField.stringValue = "  Night  "
        editor.paperWell.color = NSColor(srgbRed: 0.05, green: 0.1, blue: 0.25, alpha: 1)
        editor.inkWell.color = NSColor(srgbRed: 1, green: 0.75, blue: 0.3, alpha: 1)
        editor.update()
        check("a good name: Create on", editor.saveButton.isEnabled && editor.message.stringValue.isEmpty)
        editor.window?.appearance = NSAppearance(named: .aqua)
        snapshot(editor.window?.contentView, "new-theme")
        // The corner's raw sRGB bytes (no colour conversion on the way out): the paper colour, 13 26 64.
        let corner = (editor.preview.image?.representations.first as? NSBitmapImageRep)?.cgImage.flatMap { image -> [Int]? in
            guard let data = image.dataProvider?.data as Data? else { return nil }
            let at = 2 * image.bytesPerRow + 2 * (image.bitsPerPixel / 8)
            return [Int(data[at]), Int(data[at + 1]), Int(data[at + 2])]
        }
        check("the preview shows the colours (paper at its corner)", corner.map { abs($0[0] - 13) <= 3 && abs($0[1] - 26) <= 3 && abs($0[2] - 64) <= 3 } == true,
              "\(String(describing: corner))")
        before = await settledDraws()
        editor.save(nil)
        await pause(300)
        let night = Preferences.customPageThemes.first
        check("Create: the theme is made (name trimmed) and used", Preferences.customPageThemes.count == 1 && night?.name == "Night"
              && Preferences.pageTheme.id == night?.id && PageColors.current.theme.id == night?.id)
        check("…with its colours", night.map { abs($0.paper.b - 0.25) < 0.01 && abs($0.ink.g - 0.75) < 0.01 } == true)
        check("…the box closes", PageThemeEditor.current == nil)
        check("…the menu lists it, ticked", menuThemes().map(\.title) == ["Normal", "Sepia", "Dark", "Night"] && ticked(appDelegate) == ["Night"],
              "\(menuThemes().map(\.title)) \(ticked(appDelegate))")
        await pause(800)
        check("…and the page on screen draws in it", ThemedPage.drawCount > before && page.drawnColors.theme.id == night?.id)
        appDelegate.cyclePageColors(nil)
        check("⇧⌘D after your theme: back to Normal", Preferences.pageTheme == .normal)

        // Settings ▸ General: the list, Edit…, −, and the figures checkbox.
        guard let general = SettingsWindowController.shared.view(of: .general),
              let list = all(PageThemesView.self, in: general).first, let night else {
            check("Settings ▸ General has the theme list", false); return
        }
        SettingsWindowController.shared.window?.appearance = NSAppearance(named: .aqua)
        snapshot(general, "settings-general")
        check("the list: Normal, Sepia, Dark, Night, with Normal chosen", list.themes.map(\.name) == ["Normal", "Sepia", "Dark", "Night"]
              && list.table.selectedRow == 0)
        check("built-in themes can't be edited or deleted", !list.editButton.isEnabled && !list.removeButton.isEnabled)
        list.table.selectRowIndexes([3], byExtendingSelection: false)
        check("choosing Night in the list uses it", Preferences.pageTheme.id == night.id && list.editButton.isEnabled && list.removeButton.isEnabled)
        list.editTheme(nil)
        await pause(300)
        if let edit = PageThemeEditor.current {
            check("Edit… opens the box with the theme", edit.editing?.id == night.id && edit.nameField.stringValue == "Night"
                  && edit.saveButton.title == "Save" && edit.saveButton.isEnabled)
            edit.nameField.stringValue = "Sepia"
            edit.update()
            check("renaming it to another theme's name: Save off", !edit.saveButton.isEnabled)
            edit.nameField.stringValue = "Midnight"
            edit.inkWell.color = NSColor(srgbRed: 0.9, green: 0.9, blue: 1, alpha: 1)
            edit.update()
            edit.save(nil)
            await pause(300)
            check("Save: renamed and recoloured, still in use", Preferences.customPageThemes.map(\.name) == ["Midnight"]
                  && Preferences.pageTheme.name == "Midnight" && abs(PageColors.current.theme.ink.r - 0.9) < 0.01)
            check("…the menu says so", menuThemes().map(\.title).last == "Midnight" && ticked(appDelegate) == ["Midnight"])
            check("…and so does the list", list.themes.last?.name == "Midnight" && list.table.selectedRow == 3)
        } else {
            check("Edit… opens the box", false)
        }
        // Cancel leaves things as they were.
        list.addTheme(nil)
        await pause(300)
        PageThemeEditor.current?.nameField.stringValue = "Unsaved"
        PageThemeEditor.current?.cancel(nil)
        await pause(300)
        check("Cancel makes nothing", Preferences.customPageThemes.count == 1 && PageThemeEditor.current == nil)

        // Figures checkbox.
        let figures = all(NSButton.self, in: general).first { $0.title == "Leave figures and images as they are" }
        figures?.performClick(nil)
        check("“Leave figures and images as they are” turns it on, for drawing too", Preferences.leavesFiguresAlone
              && PageColors.current.leavesFigures && page.drawnColors.leavesFigures)

        // Deleting the theme in use: Normal again; the menu and list drop it.
        let midnight = Preferences.customPageThemes[0]
        Preferences.deletePageTheme(id: midnight.id)
        check("deleting the theme in use: back to Normal", Preferences.customPageThemes.isEmpty && Preferences.pageTheme == .normal
              && PageColors.current.theme == .normal)
        check("…gone from the menu and the list", menuThemes().map(\.title) == ["Normal", "Sepia", "Dark"] && list.themes.count == 3)

        // Restore Defaults keeps your themes, and goes back to Normal with figures recoloured.
        Preferences.addPageTheme(name: "Kept", paper: ThemeColor(hex: 0xFFF8E7), ink: ThemeColor(hex: 0x2B2B2B))
        general.restoreDefaults()
        check("General ▸ Restore Defaults: Normal, figures off, your themes kept", Preferences.pageTheme == .normal
              && !Preferences.leavesFiguresAlone && Preferences.customPageThemes.map(\.name) == ["Kept"]
              && PageColors.current == PageColorsChoice(theme: .normal, leavesFigures: false))

        // A tab shown after a change draws in it too.
        Preferences.pageTheme = .dark
        select("a")
        await pause(200)
        check("a tab shown after the change: Dark too", reader.selectedTab?.pdfView?.drawnColors.theme == .dark)
        Preferences.pageTheme = .normal
        print("RESULT \(passes) passed, \(failures) failed, 0 skipped"); fflush(stdout)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
QuietMode.setUp()
let harness = PageColorsHarness()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        await harness.run()
        exit(harness.failures == 0 ? 0 : 1)
    }
}
app.run()
