<!--
Lookup's help, shown in Help ▸ Lookup Help. Each "# Title {#id}" starts a topic; "settings=page" ends that topic
with a Customize box holding the page's settings (general, tabs, search, split, highlights, math, shortcuts).

  ## Heading             a heading inside a topic
  - text                 a bullet (indented lines below it continue it)
  **bold**               bold
  `Esc`                  a key, drawn like a key cap
  {find}                 a command's current shortcut, or where it is in the menus when it has none
                         (ids are in Sources/Lookup/Commands.swift)
  [words](help:find)     a link to another topic
  [words](settings:tabs) a link that opens a Settings page
  {{shortcuts}}          the list of every command and its current shortcut

Text before the first topic, and lines inside comments like this one, are not shown.
-->

# Opening PDFs {#opening}

Lookup shows each PDF as a tab in a window. There are several ways to open one.

## From Finder and the Dock

- **Double-click a PDF in Finder.** This works when Lookup is your Mac's default PDF app; otherwise Preview opens
  it. To make Lookup the default, select a PDF, choose File ▸ Get Info, pick Lookup under "Open with" and click
  Change All.
- **Right-click a PDF in Finder** and choose Open With ▸ Lookup.
- **Drop PDFs on Lookup's icon in the Dock**, one or several at once.
- **Right-click Lookup's icon in the Dock** to pick one of your recent PDFs.

## Inside Lookup

- **Opening Lookup by itself** (from the Dock, Launchpad or Spotlight) shows an empty window with two choices in
  the middle: Open PDF… and Restore Last Session (when there's a session to bring back, with how many windows and
  tabs it holds). Click one, or press its shortcut. A PDF you open, drop on the window or pick with {searchTabs}
  opens in that same window. Clicking Lookup's Dock icon when no window is open shows it again.
- {open} (File ▸ Open…) shows the Open window. Only PDFs can be chosen, and you can choose several at once with
  `⌘`-click or `⇧`-click.
- **Drag PDFs from Finder onto a Lookup window.** Drop them anywhere in the window: they open as tabs in that
  window. Other kinds of files, and folders, are ignored.
- {searchTabs} opens the [search bar](help:search). Besides your open tabs, it lists the PDFs you opened before and
  the PDFs in your [search folders](settings:search) (to start with, Downloads), even ones you've
  never opened. Choosing one opens it as a tab in the window you're in.
- {splitWithChosen} shows the same list. A PDF chosen there opens in the other half of a [split view](help:split).

## Bringing back what was open

- {reopenClosedTab} brings back the last tab you closed, at the page you left it. A window closed with several tabs
  comes back whole, in a new window. Lookup remembers the last 20 closings until it quits.
- {restoreSession} reopens every window and tab you had when Lookup last quit, each at its page.

## Keeping a copy

- {saveCopy} (File ▸ Save a Copy…) puts a copy of the PDF in a folder you choose. Lookup never changes the PDF
  itself, so the copy can't go on top of it.
- **PDFs from your browser.** A browser that opens a PDF in Lookup first puts it in a temporary folder, which macOS
  empties by itself after a while. Save a copy to keep it: the tab then reads the copy you kept, at the same page,
  and its bookmarks, highlights, notes and read text go with it.

## Renaming a PDF

- {renameFile} (File ▸ Rename…, or Rename… when you right-click a tab) renames the PDF's file. Type the new name
  without ".pdf", which stays. Every tab of it, in every window, takes the new name at the same page, and its
  bookmarks, highlights, notes and read text go with it. A PDF from your browser gets Save a Copy instead, since
  macOS empties its folder later.
- Renamed or moved in Finder while it's open, a PDF is followed at once (a folder holding it, when you next come back
  to Lookup). Moved to the Trash, its tab stays as it was, so Put Back changes nothing. Renamed while Lookup was closed,
  it's found again when you reopen your windows or a closed tab.

## Links to a page

A link starting with `lookup:` opens a PDF at a page, from your notes or any app that opens links: for example
`lookup:///Users/you/Books/Tong.pdf#page=54`. Write the PDF's whole path after the three slashes, with each space as
`%20`. The page number counts the file's pages from the first, as "#page=" does in other PDF apps, not the numbers
printed on them. If the PDF is open already, its tab moves to that page, and {goBack} takes you back to where you were.
A page past the end goes to the last page; a link without one just opens the PDF.

## When Lookup asks for a PDF

Starting Lookup without a PDF (from the Dock, the Applications folder or Spotlight), or clicking its icon in the
Dock while no window is open, shows the Open window straight away.

## Good to know

- **No duplicates.** If the PDF is already open, Lookup takes you to its tab and brings its window to the front.
  The one exception is split view, which can show the same PDF in both halves: that adds a second tab for it.
- **Which window.** PDFs open in the front Lookup window, or in the one you dropped them on or searched in. A new
  window opens only when none is open. To give a tab a window of its own afterwards, use {openInNewWindow}.
- **Where the tab goes.** At the end of the tab list, and it becomes the current tab.
- **Which page.** A PDF you open starts at page 1, or at the page a `lookup:` link names. Reopening a closed tab or
  restoring the last session returns to the page you were on.
- **The recent list.** Every PDF you open joins it, so the search bar and the Dock menu can find it later.
- **Problems.** A file that isn't a readable PDF, or that has been moved or deleted, gets a message saying so.
- **Your notes come along.** Highlights, notes and bookmarks are kept apart from the PDF, so they're back whenever
  you open it, even after the file is renamed or moved.

## Closing

{closeTab} closes the current tab, and closing the last tab closes the window. {closeWindow} closes the window with
all its tabs. Closed something by mistake? See [Reopening](help:reopening).

## Windows

- {searchWindows} opens a search bar like [the one for tabs](help:search), listing your windows instead. Type part
  of a window's name, or of the name of a PDF in it, and press `Return` to go to that window.
- {searchTabs} lists the tabs of every window: choosing a tab in another window takes you there.
- {openInNewWindow} moves the PDF you're reading into a new window of its own. It's also in the right-click menu
  of the page and of a tab.
- {nameWindow} gives the window a name, shown in the Window menu and in Mission Control. A window without a name
  is called after the PDF you're reading.
- {mergeAllWindows} brings the tabs of every other window into this one. To bring in just one window, choose it
  in Window ▸ Merge Window With.

# Tabs and the sidebar {#tabs settings=tabs}

Each PDF is a tab. The tabs are listed in a sidebar on the left, or in a bar along the top: switch between the two
with {toggleTabPosition}. {toggleTabsHidden} hides or shows them. Drag the sidebar's edge to make it wider or
narrower.

## Moving between tabs

- Click a tab, or press {tab1} to go to the first tab, {lastTab} for the last one (the numbers in between work
  too, up to 8).
- {nextTab} and {previousTab} go down and up the list.
- {searchTabs} finds a tab by its name: see [Search](help:search).
- Drag a tab along the list (up or down in the sidebar, left or right with tabs on top) to change the order. The
  numbers follow the new order.

## Back and forth between two tabs

A quick tap of {recentTab} goes back to the tab you used before, so tapping again takes you back and forth between
two tabs. Hold the modifier key a little longer and Lookup goes down the sidebar instead: each extra tap moves one
more tab down ({recentTabReverse} goes up), and letting go stays on that tab. Two taps in a row also go two tabs
down.

Prefer every tap to simply go to the next tab? Turn off the quick tap below. How long counts as "quick" can be set
too.

When you switch to another tab, its name shows at the top of the page for a moment.

## Peeking at a hidden sidebar

With the sidebar hidden, rest the pointer on the window's left edge: the sidebar slides in over the page, without
moving it. Move the pointer back to the page and the sidebar slides away. This works only with tabs on the side.
You can drag its edge while it's out; it keeps that width when shown for real, and the other way round. The table of
contents' edge doesn't move while the sidebar is out over it, so it isn't dragged by mistake.

## Memory

To keep memory low, Lookup keeps only the three tabs you used most recently ready to show. Going back to an older
tab opens it again at the same place, which can take a moment.

# Search {#search settings=search}

{searchTabs} opens a search bar over the window. Type part of a name to find:

- tabs that are open, in any Lookup window,
- PDFs you opened before,
- PDFs in your search folders (to start with, Downloads), even ones you've never opened.

Every word you type has to match, in any order. Matches at the start of a name or of a word come first; you can
also type part of a folder's name. Capitals and accents don't matter. When matches are equally good, open tabs
come first, then recent PDFs, then the rest.

## Keys in the search bar

- `↑` and `↓` (or `⌃P` and `⌃N`, or `Tab`) move through the results; `Page Up` and `Page Down` jump.
- `Return` opens the chosen PDF. An open tab is shown where it is; anything else opens as a new tab.
- `Esc` closes the bar, and so does switching tabs or clicking another window.

## Search folders

Lookup looks through each search folder and all the folders inside it, newest PDFs first. Add or remove folders
in [Settings ▸ Search](settings:search). The first time Lookup looks in Downloads, macOS asks whether to allow it.

# Find in the PDF {#find}

{find} opens a small find bar at the top right of the page. Type to search the PDF's text: matches are highlighted
and the bar shows how many there are.

- {findNext} and {findPrevious} go to the next and previous match. In the bar, `Return` and `⇧Return` do the same.
- {findWithSelection} searches for the text you have selected.
- Capitals and accents don't matter, and a phrase is found even where it breaks across two lines.
- Each tab remembers its own search. `Esc` closes the bar.

Lookup reads a long book's text in the background the first time you search it, so matches on later pages can take
a moment to show up.

## Scanned books

A scanned book is pictures of pages, with no text Find can see. {readText} reads the words off the pictures (also in
the File menu), in the background while you go on reading; a box at the bottom left of the page shows how far it has
got, and its `×` stops it. When Find finds nothing in a scanned book, the find bar offers **Read Text** too.

- It takes a second or two per ten pages, once. Stopping, closing the book or quitting loses nothing: reading it again
  carries on where it stopped.
- When it's done, the book shows its text in place: Find, selecting, copying and highlights work as in any PDF. Your
  file isn't changed: Lookup keeps the text separately, and other apps still see a plain scan.
- Equations, formulas and tables of numbers come out garbled, and handwriting reads less well; the words around them
  are found.
- {forgetText} deletes a book's text, after asking; the book goes back to a plain scan.

# Table of contents {#contents}

{toggleContents} shows the PDF's table of contents in a panel between the tabs and the page. Click an entry to go
there; {goBack} brings you back to where you were.

- As you scroll, the chapter you're reading is highlighted.
- Click the arrows to open or close a section. Each tab remembers which sections are open and where the list was.
- Drag the panel's edge to make it wider or narrower.
- A PDF without a table of contents says so, and offers to make one.

## A table of contents from the printed Contents

{makeContents} reads the book's printed Contents page and makes a table of contents from it, each entry going to its
heading's line. A PDF with a table of contents of its own keeps the entries that are right; Lookup fixes the ones that
go to the wrong place or have a junk title, and adds the missing ones (sections under chapters, for instance). A line
under the list says what Lookup did. Lookup keeps it for that book, never inside the PDF; everything that uses the table
of contents uses it, from the chapter highlight to bookmark names and section links.

- If Lookup can't find the Contents page, go to it and choose {makeContents} again.
- {useOwnContents} switches back to the PDF's own (and to Lookup's again); {removeContents} forgets Lookup's.
- A Contents page without page numbers works too: the headings are found in order through the book.
- The printed Contents page's lines become links to their entries, except lines the PDF already links itself.
- A PDF with no printed Contents page (most papers and theses, some old books) gets a table of contents from its
  headings: numbered lines set apart from the text ("3.2 Spin", "IV. RESULTS", "§12 Gravity waves"), titles in large
  type, and headings such as "Problems" or "References". If the PDF has a table of contents of its own, Lookup leaves it
  as it is.

## Lookup's own links

{makeLinks} asks whether to make links, a table of contents from the printed Contents page (below), or both. Links: Lookup
finds the references in a book's text to its equations, figures, tables, sections and citations, such as
"(2.3)", "Fig. 3.2", "Section 4.1" or "[12]", and makes each one a link: rest the pointer on it to see where it goes,
click to go there, and {goBack} brings you back. Lookup keeps them for that book, never inside the PDF, so they're
there again when you open it; {removeLinks} takes them away.

- Links the PDF already has stay, but Lookup checks where its links to equations, figures, tables and citations go.
  One that goes somewhere else (in some books a page or two before the equation) is sent where Lookup's link would go,
  in Lookup only. To keep the PDF's links as they are, turn off "Fix a PDF's own links" in
  [Settings ▸ General](settings:general).
- Section references need a table of contents whose entries start with their numbers.
- A scanned book without text can't have links.

## Bookmarks

{addBookmark} marks the spot at the top of the window. The bookmark is named after the chapter you're reading and the
printed page, such as "3.1 Transport and Magnetization Currents · p. 16"; pressing it again at the same spot adds
nothing. Bookmarks are kept by Lookup, never inside the PDF, and they stay with a PDF you rename or move.

- The switch at the top of the panel shows the PDF's bookmarks instead of its contents, in page order, with the one
  you're at highlighted. Click one to go there ({goBack} brings you back). Press `Return` or double-click to rename
  it, `Delete` to delete it (Undo puts it back), and `Esc` to go back to the page.
- Go ▸ Bookmarks lists them too, and {nextBookmark} and {previousBookmark} go from one to the next.
- {clearBookmarks} deletes all of the PDF's bookmarks (it asks first; Undo puts them back), as does Clear All… under the
  list. To delete a few, select them with ⌘-click or ⇧-click and press `Delete`.

## Searching contents, bookmarks and highlights

{searchContents} opens a search bar over the PDF you're in: type part of a chapter's or bookmark's name, or of a
highlight or note, such as "mag cur" for "Magnetization Currents", and press `Return` to go there. With nothing typed it
lists the bookmarks, then the highlights and notes, then the whole table of contents with the chapter you're reading picked, so the arrow keys go to the ones around it. A
sub-section says which chapter it's in. `Esc` closes it; the contents panel doesn't need to be open.

# Highlights and notes {#highlights settings=highlights}

{highlight} highlights the selected text in the colour you used last. With nothing selected it starts marker mode:
every selection becomes a highlight, and a box at the page's right edge picks the colour (`1` to `8` do too), turns
note mode on and off, and ends marker mode (as `Esc` and {highlight} do).

{addNote} adds a note: to the selected text, as a highlight with a note; with nothing selected, a note at the pointer.
A highlight with a note has a small pencil at its end: rest the pointer on it to read the note, click it to edit.
Drag a note, or a highlight's pencil, to move it. Right-click a highlight or a note to change its colour or remove
it. Right-click a colour in the marker box to change it, name it, add a colour or remove one.

- The contents panel's Highlights side lists them in page order; {searchContents} finds them too. Select several with
  ⌘-click or ⇧-click and press `Delete` to delete them together.
- {copyHighlights} copies them all as text, by chapter, with page numbers. {clearHighlights} deletes them all (it asks
  first; Undo puts them back), as does Clear All… under the panel's list.
- Highlights are kept by Lookup, never inside the PDF.

# Math in notes {#math settings=math}

Notes and bookmark names can hold LaTeX math: put it between `$` signs in a line, like `$E = mc^2$`, or between `$$`
on a line of its own, set larger. `\(…\)` and `\[…\]` work too. `\$` is a dollar sign, and "costs $5 and $10"
stays text.

- Math shows typeset in the note shown on a pencil or a note icon, under the note box while you type, in the
  panel's Highlights and Bookmarks lists, and in Go ▸ Bookmarks. {searchContents}, renaming a bookmark and
  {copyHighlights} use what you typed.
- Fractions, roots, Greek letters, sums and integrals, matrices, `cases`, accents and letters such as `\mathbb{R}`
  all work. For a symbol with no command, type the character itself (Edit ▸ Emoji & Symbols).
- For a command Lookup doesn't know, add a shortcut in [Settings ▸ Math](settings:math), like
  `\abs{#1} = \left|#1\right|`. With TeX installed (MacTeX, BasicTeX or TinyTeX), a formula Lookup can't typeset is
  typeset by it instead, a moment later the first time; without one, it shows as you typed it, a little dimmer.

# Pages, back and forward {#pages}

## The page box

While you scroll, a small box at the bottom right of the page shows where you are, like "10 / 120". It fades once
you stop; rest the pointer there to bring it back. In a book with printed page numbers it shows the printed number
first, then the file's page.

## Going to a page

Click the number in the page box, or press {goToPage}, type a page and press `Return`. You can type a printed page
number (like "xii" or "45") or the file's page. `Esc` cancels.

## Back and forward

{goBack} takes you back to where you were before you clicked a link, a table of contents entry or went to a page;
{goForward} goes forward again. Scrolling and searching aren't remembered, so Back always returns to a real jump.
Each tab has its own history.

## Copying text

Copy (⌘C) gives you the selected text as clean paragraphs: the PDF's lines joined, a word split at a line's end
("sys- tem") made whole again (a real hyphen, as in "well-known", stays), ligatures such as "ﬁ" as plain letters, and a
blank line between paragraphs. {copyAsLaidOut} copies the text exactly as the PDF lays it out, line breaks and all. You
can turn clean copying off in [Settings ▸ General](settings:general).

## Page layout

A PDF can be shown in four layouts:

- one page under another, scrolling (the usual): {layoutSinglePageContinuous}
- one page at a time: {layoutSinglePage}
- two pages side by side, scrolling: {layoutTwoPagesContinuous}
- two pages at a time: {layoutTwoPages}

With two pages, {coverAlone} puts the first page on its own,
so later pages pair up as in a printed book. Each tab keeps its own layout, also when it's reopened, and {fitPage} fits
a whole two-page spread. {nextPage} and {previousPage} turn the page (they have no shortcut until you give them one in
[Settings ▸ Shortcuts](settings:shortcuts)).

## Link previews

Rest the pointer on a link to another place in the PDF, such as a citation, an equation or a figure, and a small
preview of where it goes appears above the link (below it when there's no room above). Move the pointer into the
preview and scroll to read on, onto the next pages too; click the preview to go there. Move the pointer away, scroll
the page or click elsewhere to close it. Clicking the link itself still follows it, and {goBack} brings you back
either way. A web link shows its address instead, such as arxiv.org/abs/2301.01234. In
[Settings ▸ General](settings:general) you can turn previews off, or set how long they wait and how big they get.

## Zoom

Pinch on the trackpad to zoom. Each tab keeps its own zoom.

{fitPage} fits the whole page in view, and keeps it fitted when the window changes size, until you zoom again.

# Split view {#split settings=split}

Split view shows two tabs of a window at once, side by side or one above the other.

- {toggleSplit} splits the window with the tab you used before (a single tab is shown twice), and ends the split
  again. Both tabs stay open.
- {splitWithChosen} lets you pick the other half from the search list. Picking the PDF you're reading shows it
  twice, each half at its own page: that adds a second tab for it.
- {openInSplit} shows the PDF you're reading in the other half too, the same way. It's also in the page's
  right-click menu, and in a tab's right-click menu, where it puts that tab beside the one you're reading.
- Click into a half, or start scrolling it, to read there. {switchSplitHalf} switches halves from the keyboard. A
  blue line marks the half you're in, and the other half's tab is outlined in the list.
- {recentTab} changes only the half you're in: it passes over the other half's tab, and a quick tap goes to the tab
  you used before that isn't already on screen.
- Find, back and forward, the table of contents and closing a tab all work on the half you're in.
- Drag the divider to change the sizes. Rest the pointer on it to show a ⇄ button that swaps the two halves
  ({swapSplitHalves} does the same).
- {toggleSplitStacked} switches between side by side and one above the other.
- Closing either tab ends the split.

# Reopening and sessions {#reopening settings=general}

- {reopenClosedTab} brings back the last tab you closed, at the page you left it. Closing a window with several
  tabs counts as one: they all come back together, in a new window. Lookup remembers the last 20 until it quits.
- {restoreSession} reopens the windows and tabs you had when Lookup last quit, each at its page. PDFs that are
  already open stay where they are.

## Quitting

While PDFs are open, `⌘Q` (Lookup ▸ Quit) asks first. Quitting from the Dock, logging out and shutting down never
ask. Tick "Don't ask again" in the question, or turn it off below.

# Look and layout {#look}

Reader windows are always dark, with a black page area, so the pages stand out.

## Page colours

View ▸ Page Colours shows every PDF's pages in a theme: Normal, Sepia (warm paper, dark brown text), Dark (light text
on dark grey) or one of your own. {cyclePageColors} goes to the next one. Links and figures keep their colours; in Dark
and your own themes only their lightness turns over.

To make your own, choose {newPageTheme}, or + under Page colours in [Settings ▸ General](settings:general). Give it a
name (every theme needs one, and no two can share it), a paper colour and a text colour; the preview shows text, a link
and red, green and blue as they'll look. {editPageThemes} opens the list, where Edit… changes one of yours and −
deletes it. Normal, Sepia and Dark stay as they are.

"Leave figures and images as they are" (also in Settings ▸ General) keeps pictures and embedded figures in their own
colours, on white. Scanned books are recoloured anyway (each page is one picture), and so are figures drawn straight
into the page instead of embedded, as in some older papers.

## Layout

- Drag the edge of the sidebar, the table of contents or the split divider to resize them. Lookup remembers the
  sizes.
- The sidebar, tab bar and table of contents slide in and out. Set how fast, or turn it off, in
  [Settings ▸ Tabs](settings:tabs). Reduce Motion (System Settings ▸ Accessibility ▸ Display) turns sliding off
  too.
- With Reduce Transparency on, the search bar darkens the window behind it instead of blurring it.
- Tabs can sit on the side or on top: see [Tabs and the sidebar](help:tabs).

# Updates {#updates}

Lookup ▸ Check for Updates… looks for a newer version of Lookup. When there is one, it shows what's new, and can
download and install it and then reopen Lookup. The second time you open Lookup, it asks whether to check by itself
once a day. Your settings, bookmarks, highlights and notes stay as they are.

# Keyboard shortcuts {#shortcuts settings=shortcuts}

These are the shortcuts as they're set now. Change any of them in [Settings ▸ Shortcuts](settings:shortcuts).

{{shortcuts}}

## Other keys

- In the search bar: `↑` `↓` to choose, `Return` to open, `Esc` to close.
- In the find bar: `Return` for the next match, `⇧Return` for the previous one, `Esc` to close.
- In the page box: type a page, `Return` to go there, `Esc` to cancel.
- `⌘,` opens Settings, `⌘Q` quits.
- {showHelp} opens this window, and {showShortcutsHelp} opens this page. In Help, {find} goes to the search field.
