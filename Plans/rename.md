# Plan: renaming a PDF, in Lookup and in Finder

Planned 2026-12-04, after the owner asked for a way to rename the file, and for Lookup to follow when they rename it in
Finder. Choices marked (proposed) are Claude's; the owner may change them. Questions are at the end.

**Built 2026-12-04** (owner: "Yes, build it", all three stages, the proposed answers; Rename… in a tab's right-click
menu too, as they asked). CLAUDE.md, "Renaming", describes what was built. Found while checking: risk 8 for real — a
Finder rename right after Lookup's own reached a watch still under the name from before, so the file was lost track
of; the watch now takes the new path at once (`FileWatcher.moved`). And a case change also reports "deleted", so a
"deleted" event drops a watch only when the file has no name left (`fstat`).

## What it's for

Today a PDF's name is fixed while it's open: renaming it means closing it, renaming it in Finder and opening it again.
Rename it in Finder while it's open and Lookup keeps the old name and path, so ⇧⌘T, the session, Open Recent and Save
a Copy all point at a file that isn't there any more. (Bookmarks, highlights and read text survive, because Lookup
finds a renamed PDF by its file number on the disk, but only once something asks for them.)

## What was measured (2026-12-04, a small test program on a temporary folder)

A kqueue watch on the file itself (`open(path, O_EVTONLY)` + `DispatchSource.makeFileSystemObjectSource`, events
`.rename` and `.delete`) tells where the file went, with `fcntl(F_GETPATH)` on the same file handle:

| What happened | Event | Path read afterwards |
|---|---|---|
| Renamed (`b.pdf`) | rename | the new path, at once |
| Only the case changed (`B.pdf`) | rename + delete | the new path |
| Moved to another folder | rename | the new path |
| **The folder holding it renamed** | **none** | the new path (asked for, not told) |
| Replaced by another file (a sync tool's save) | delete | the same path (it's another file now) |

So a watch per open PDF catches renames and moves the moment they happen (Finder, Terminal, a sync tool on another Mac:
all do a plain rename). A renamed *folder* sends nothing, but the handle still knows the new path, so Lookup can ask
each open PDF where it is whenever Lookup comes to the front.

## What you'll see (proposed)

- **File ▸ Rename…** (below Save a Copy…) and **Rename…** in a tab's right-click menu. No default shortcut (it can be
  given one in Settings ▸ Shortcuts).
- A sheet on the window: *Rename “kinetic.pdf”*, a field with the name selected, without ".pdf" (as Finder does), and
  Rename / Cancel. Rename is greyed out, with the reason under the field, while the name can't be used: empty, with "/"
  or ":" in it, starting with "." (that hides a file), too long for the disk (255 bytes), or another file in the folder
  already has it. Changing only the case ("kinetic" → "Kinetic") is fine.
- If the disk refuses (a locked file, a folder you can't write to), the title banner says so: *Couldn’t rename
  “kinetic.pdf”: …*.
- **After renaming,** every tab of that PDF, in every window and either half of a split, shows the new name: the tab
  list, the window's title, the title banner (*Renamed: Kinetic Theory.pdf*) and ⌘K. The reading place, zoom, back /
  forward, find query and split stay as they were. Bookmarks, highlights, notes and read text go with the file. ⇧⌘T, the
  session and Open Recent know it by its new name.
- **Renamed or moved in Finder** (or anywhere else) while it's open: Lookup does all the same at once, without the
  banner. A **folder** holding it renamed or moved: Lookup notices when it next comes to the front.
- **Moved to the Trash** in Finder: the tab stays open as it is, under its old name, and nothing moves, so Put Back
  leaves everything as it was. (Question 1.)
- **Replaced or deleted** on disk: as today (Lookup doesn't reload a changed PDF: an accepted limit), but it keeps
  watching whatever file is at that path from then on.

## How it works

- **The rule for names** (`FileRename`, FileRename.swift, plain Swift, no AppKit, so the planned Linux app can use it):
  `problem(newName:for:exists:)` gives the reason a name can't be used, or nil; `url(newName:for:)` keeps the
  extension. Pure, so a window-free check covers it.
- **Renaming:** `FileManager.moveItem`; for a change of case only, `rename(2)` straight (the disk ignores case, so
  `moveItem` may think the name is taken; stage 1 checks which).
- **One path for "this file is now there"** (`AppDelegate.fileMoved(from:to:)`): what Save a Copy's kept copy does
  today (`keepCopy(of:at:)`, which becomes a caller of it), plus a little more:
  - typing in progress (a note, a bookmark's new name) is saved first, under the old name;
  - the bookmarks, highlights and read-text entries move to the new path (`BookmarkStore` / `HighlightStore` /
    `OCRStore.move`), and a reading in progress reports for the new path (`OCRReader.fileMoved`);
  - the PDF is opened again from its new path (`loadDocument`; a scan's text copy comes along) and every window's tabs
    of it move to it (`moveTabs`), each at the same spot. Opening it again is what keeps highlights right: a
    `PDFDocument` keeps the path it was opened from, and highlights are saved under it;
  - Open Recent gets the new path, ⇧⌘T's closed tabs and windows have their paths rewritten, and the session saves the
    new one at quit;
  - the undo lists of the windows showing it are cleared, as Save a Copy does: their steps name the old path. (So ⌘Z
    can't undo a bookmark or highlight change made before the rename.)
- **Following Finder** (`FileWatcher`, FileWatcher.swift, Foundation only): one watch per open file, shared by its
  tabs, made when a tab opens it (after the window has drawn, like the highlights) and let go when its last tab closes.
  - rename → where it is now (`F_GETPATH`) → in a Trash folder (`.Trash`, `.Trashes`): question 1; else
    `fileMoved(from:to:)`;
  - delete (replaced or gone) → watch the file now at that path, if there is one; nothing else;
  - Lookup coming to the front (`applicationDidBecomeActive`) → every watch compares where its file is with its path:
    a renamed folder shows up there;
  - Lookup's own rename also fires the watch: `fileMoved` finds the tabs already at the new path and does nothing.
  - Paths are compared the way Save a Copy does (`isSameFile`: links followed, "/private" dropped), since `F_GETPATH`
    gives the real path.
- **A guard in the stores** (`SavedEntries.index(for:)`): today it moves a PDF's entry to whatever path the asker
  gives. After a rename, anything still holding the old name (an Undo record, a timer, a field being typed in) would
  quietly move the PDF's bookmarks and highlights back under the old name. From now on an entry's path is changed only
  to a path that exists on disk.
- **Costs:** one file handle per open PDF (seven tabs: seven), nothing at launch, nothing polled.

## Stages

1. **Rename in Lookup:** the sheet, the name rule, `fileMoved(from:to:)` (Save a Copy's kept copy moved onto it),
   Help.md and CLAUDE.md. The command needs a sentence in Help (help-content checks every command is mentioned).
2. **Follow Finder:** `FileWatcher` and the check when Lookup comes to the front.
3. **Renamed while Lookup was closed** (the owner: "a good addition", so built with 1–2): each saved tab (the session, ⇧⌘T) also keeps a macOS file bookmark
   (`URL.bookmarkData`), which follows a file through renames and moves; reopening a path that's gone tries it. Open
   Recent already does this by itself. (Question 4.)

## Where bugs could get in, and the guard for each

Found by going through the places in the code a rename touches (2026-12-04). Each has a check below.

**Two names for one file.**
1. **`/var` and `/private/var`.** A browser's PDFs live in `/var/folders/…`, which macOS really keeps at
   `/private/var/folders/…` (`/tmp` likewise). The watch reports the real path, the tabs hold the short one: compared as
   text, every browser PDF would seem to have moved each time Lookup comes to the front. Guard: compare as Save a Copy
   does (`isSameFile`: links followed, "/private" dropped), and keep the form the tabs already show.
2. **A change of case only.** The disk counts "kinetic.pdf" and "Kinetic.pdf" as the same name, the code as different.
   The "name already taken" test must let a file take its own name in another case, and the rename itself must still
   count as a rename.
3. **Accents and Devanagari.** The same name can be stored with letters composed or decomposed. Swift compares them as
   equal (good), but the 255-byte limit is counted on the decomposed form, which an older external disk stores.

**The old name left behind.**
4. **Stale keys move things back.** Undo records, a note's 0.5 s save timer and a bookmark being renamed all carry the
   PDF's path. Asked with the old path after the move, the store would move the entry back to it (and the next ask with
   the new path would move it again, rewriting the file each time). Guards: typing ends first and the undo lists are
   cleared (as Save a Copy does), and the store guard above (only a path that exists).
5. **Keeping the same opened PDF.** A `PDFDocument` keeps the path it was opened from: a highlight made after the
   rename would be saved under the old name (`document.structure.documentURL`), and the Highlights list, which keeps
   its PDF's key and since the 2026-12-01 cleanup ignores changes for other paths, would stop updating. Guard: always
   open it again from the new path (the plan does); a check makes a highlight after renaming and looks for it under the
   new name and in the list.
6. **Everything else that holds the path:** each tab's `url`, ⇧⌘T's closed tabs and windows, the session, Open Recent,
   a reading's job and the waiting ones (`OCRReader`), Find's text reader, the window's title and name, the title
   banner, `indexOfTab(for:)` (opening the new name from Finder must go to the open tab, not open a second one), and the
   folder search's last scan (⌘K may offer the old path until its rescan ends; ⌘K already hides recent PDFs that are
   gone, checked). The check walks through each.

**Timing.**
7. **Lookup's own rename** sets off the watch too, after the work is done: it must change nothing, and the watch must
   already know the new path, or the next "come to the front" check moves it again.
8. **Several renames before Lookup reacts** (a → b → c, or a → b → a): always act on where the file is now, compared with
   where the tabs are; a → b → a is then nothing.
9. **Renamed in Finder while Lookup's Rename sheet is up** for it: the sheet checks the name again against where the
   file is when Rename is pressed.
10. **The tab closed, moved to another window, or its window closed** while the sheet is up or an event is on its way:
    the rename still happens to the file, and whatever tabs of it are left follow; none left is fine.
11. **Text being read** when the file is renamed: the reading helper keeps the file it opened (fine); its job and any
    waiting job get the new path (`OCRReader.fileMoved`, already there for Save a Copy).

**Watches: one per open file, never lost, never leaked.**
12. Tabs come and go in many ways: duplicated for a split, moved between windows, merged, reopened with ⇧⌘T, restored
    with the session, moved by Save a Copy's kept copy, closed. Counting watches up and down in each of those would miss
    one sooner or later (a lost watch, or a file handle kept open). Guard: after any of them, the watches are made to
    match the paths of the open tabs (one place), rather than counted.
13. The file handle closes when the watch goes (in its cancel handler); an ejected disk (`.revoke`) or a path that
    can't be read gives nothing, never a crash.
14. A file replaced on save (a sync tool, Preview saving over it) leaves the watch on the old, deleted file: it must
    move to the file now at that path, or later renames go unnoticed.

**Where the file goes.**
15. **The Trash** is `~/.Trash` on the Mac's disk but `.Trashes/<user>` on others; Put Back is a rename back to where it
    was, which then changes nothing (the tabs never moved).
16. **Another disk:** moving there copies and deletes, so the watch only sees "deleted". Lookup keeps the old path
    (as today).
17. **Cloud folders** (Google Drive, iCloud Drive): a rename made on another Mac may arrive as a delete and a new file,
    so it looks deleted, not renamed. Stage 3's file bookmark may still find it; if not, as today.
18. **Folders Lookup may not change** (a read-only disk, another user's folder, a locked file): the rename fails as a
    whole, with a message; never half done.

**Stage 3.**
19. Finding a file from its bookmark can wait on a network or unplugged disk: only for a tab whose path is gone, never
    showing macOS's own prompts or mounting disks (`.withoutUI`, `.withoutMounting`), never before the first window
    has drawn.
20. A bookmark can lead into the Trash (the Trash rule applies) or, if it's stale, to another file: Lookup checks the
    page count first.
21. Older sessions, without bookmarks, still load (the field is optional); a session grows about 1 KB per tab.

**The rest.**
22. **Save a Copy's kept copy moves onto the shared path:** its checks (save-copy, savecopy) must still pass, and its
    temporary-folder rule mustn't apply to a rename.
23. **Launch time:** watches are made after the first window has drawn; `LOOKUP_TIMING` before and after.
24. **The Linux app later:** `FileRename` and `FileWatcher` use Foundation only; macOS's file watching (kqueue) doesn't
    exist on Linux, so the watcher sits behind a small interface a Linux version (inotify) can fill.

## Checks

- **file-rename** (window-free): the name rule (empty, "/", ":", leading ".", 255 bytes counted decomposed, taken, a
  change of case only, the extension kept, accents and Devanagari); paths (`/var` against `/private/var`); the watcher
  on a temporary folder: rename, move, case change, a → b → a, folder rename + the front-app check, replaced (the watch
  moves to the new file), moved to a folder named like a Trash, handle closed when the watch goes; the store guard (an
  old path that's gone doesn't claim the entry).
- **rename** (test app, quiet): renaming a PDF open in two windows and in a split (the function, not the sheet), then
  every tab's name and place, the window titles, the stores' entries under the new path, ⇧⌘T, Open Recent, opening
  the new name (goes to the open tab); a highlight made after renaming (saved under the new name, shown in the list);
  a scanned book with read text and one being read; renaming it with `FileManager` (as Finder would) and waiting for
  Lookup to follow; a folder renamed, then the front-app check; a browser-style PDF under `/var/folders` not "moved"
  by the front-app check; the watches after split, move, merge, ⇧⌘T and close match the open files.
- **memory**: a renamed PDF's old document is let go (no second copy kept).
- Save a Copy's checks (save-copy, savecopy) still pass on the shared path.
- Focus run: the sheet itself (typing a name, the greyed-out Rename and its reason, Return).

## Questions for the owner (proposed answers)

1. **Moved to the Trash in Finder:** keep the tab as it is and move nothing (proposed; Put Back leaves everything as
   it was), follow it into the Trash like any move, or close its tabs?
2. **The name field:** the name without ".pdf", which always stays (proposed, as Finder does), or the whole name?
3. **A PDF from a browser** (a temporary folder macOS empties later): Rename… opens Save a Copy… with the name to
   change (proposed: renaming a file that's going away does nothing lasting), or renames it where it is?
4. ~~Stage 3~~: answered 2026-12-04, built with stages 1–2.
