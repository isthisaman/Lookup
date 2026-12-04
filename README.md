# Lookup

A fast, minimal PDF reader for macOS, written in Swift with Apple's own PDFKit.

## What it does

- **Tabs**, in a sidebar or along the top. Drag them to reorder, move them between windows, and tap `⌃⇥` to go
  back to the tab you were just reading.
- **Search bar** (`⌘K`): finds open tabs, PDFs you opened before, and PDFs in folders you choose.
- **Split view**: two PDFs, or two places in the same one, side by side or stacked.
- **Find** (`⌘F`), quick even in long books; it also finds phrases broken across lines.
- **Table of contents** panel, **bookmarks** (`⌘D`), and **back / forward** after following a link (`⌘[` `⌘]`).
- **Link previews**: rest the pointer on a link to see where it goes.
- **Highlights and notes**, kept outside the PDF. Notes can hold LaTeX math.
- **Page colours**: sepia, dark, or your own.
- **Clean copying**: copied text comes out as paragraphs, without the line breaks and split words of the page.
- **Scanned books**: Lookup can read their text, so you can find and copy it.
- **Links to a page** for your notes: `lookup:///path/to/book.pdf#page=54` opens the PDF at that page.
- Every shortcut can be changed in Settings, and Help (`⌘?`) explains everything.

## Requirements

- macOS 14 (Sonoma) or later
- A Mac with Apple Silicon or an Intel processor

## Install

### Download

1. Download the latest `Lookup-….zip` from [Releases](../../releases/latest).
2. Unzip it and drag **Lookup** into your Applications folder.
3. Open it. The first time, macOS says it can't check Lookup for malicious software: Lookup isn't notarized by
   Apple, which needs a paid developer account. Click **Done**, open **System Settings ▸ Privacy & Security**,
   scroll down to the message about Lookup, click **Open Anyway** and confirm.

   Or, instead, run this once in Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Lookup.app
   ```

You only do this once: after that, Lookup updates itself.

### Build it yourself

You need Apple's Command Line Tools with Swift 6 (Xcode isn't needed):

```bash
xcode-select --install
```

Then:

```bash
git clone https://github.com/isthisaman/lookup.git
cd lookup
./build.sh
mv build/Lookup.app /Applications/
```

The first build downloads [Sparkle](https://sparkle-project.org), the updater, and takes a few minutes. An app you
build yourself opens without the Open Anyway step.

## Updates

**Lookup ▸ Check for Updates…** finds, downloads and installs a new version. The second time you open Lookup, it
asks whether to check by itself once a day.

Your settings, bookmarks, highlights, notes and the text read from scanned books are kept outside the app, so they
stay as they are when Lookup updates.

## Privacy

Lookup never changes your PDFs: bookmarks, highlights and notes are saved in
`~/Library/Application Support/local.lookup.reader/`. It goes online only to check GitHub for updates.

## Math in notes

Notes can hold LaTeX (`$…$`, `$$…$$`). Lookup typesets most of it itself. For anything it can't, it uses TeX if you
have it installed ([MacTeX](https://tug.org/mactex/) or [TinyTeX](https://yihui.org/tinytex/)).

## For developers

- `./build.sh` builds `build/Lookup.app`; `./build.sh open` also launches it.
- `Checks/checks.sh` runs Lookup's checks (there's no Xcode test target).
- `release.sh` makes a release: the app for both kinds of Mac, zipped, and the update feed.
- `CLAUDE.md` describes how everything works.

## License

MIT: see [LICENSE](LICENSE). Lookup includes [SwiftMath](https://github.com/mgriebling/SwiftMath) (MIT), the
Latin Modern Math font (GUST Font License) and [Sparkle](https://sparkle-project.org) (MIT).
