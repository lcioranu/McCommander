# McCommander

A two-panel ("orthodox") file manager for macOS, written in Swift with AppKit. Keyboard first: function keys
copy, move, view and edit; two panels show source and target side by side.

Free and open source under the [MIT licence](LICENSE).

![Two panels side by side, each with its own folder](docs/screenshots/list.png)

| Preview of the file under the cursor in the other panel | Folder tree inside a panel |
| --- | --- |
| ![Preview panel](docs/screenshots/preview.png) | ![Folder tree](docs/screenshots/main.png) |

| A terminal in the other panel | Any terminal program runs in it, here Claude Code |
| --- | --- |
| ![Terminal in a panel](docs/screenshots/terminal.png) | ![Claude Code in the panel terminal](docs/screenshots/terminal-claude.png) |

| Compare and merge two files | Compare and synchronise two folders |
| --- | --- |
| ![File comparison](docs/screenshots/compare-files.png) | ![Folder comparison](docs/screenshots/compare-folders.png) |

| Multi-rename with preview | Viewer with syntax colours |
| --- | --- |
| ![Multi-rename](docs/screenshots/multi-rename.png) | ![Viewer](docs/screenshots/viewer.png) |

## Download

Ready-made builds are on the [Releases page](https://github.com/lcioranu/McCommander/releases/latest):
download `McCommander-X.Y.Z.zip`, unpack it and move `McCommander.app` to Applications.

Builds after 0.1.1 are signed with an Apple Developer ID certificate and notarised by Apple, so they open
like any other downloaded app.

The 0.1.0 and 0.1.1 builds are not, and macOS refuses to open them the first time. Either allow the app
under System Settings › Privacy & Security › Open Anyway, or run once:

    xattr -dr com.apple.quarantine /Applications/McCommander.app

## Build it yourself

You need a Mac with macOS 13 or later and Swift 5.9 or later. Swift comes with Xcode; the smaller Command
Line Tools (`xcode-select --install`) are enough to build the app, but running the tests needs Xcode.
No Apple developer account is needed. The first build downloads two open-source packages, the terminal
component [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and the Markdown reader
[swift-cmark](https://github.com/swiftlang/swift-cmark), so it needs an internet connection.

    git clone https://github.com/lcioranu/McCommander.git
    cd McCommander
    ./build.sh --open       # builds build/McCommander.app and starts it

Other ways to run the build script, and the tests:

    ./build.sh              # only builds build/McCommander.app
    ./build.sh --install    # builds and copies it to /Applications
    swift test              # tests of the file engine

The first build takes a minute or two; it makes one app for both Apple Silicon and Intel Macs where the
installed Swift can, and for your own Mac's processor otherwise. An app you build yourself opens without
a macOS warning, because it was never downloaded.

The script signs the app for use on your own Mac. If your keychain holds a Developer ID Application
certificate it signs with that instead; `docs/RELEASING.md` describes signing, notarisation and releases.

Optional tools, found on the `PATH` when they are installed:

- `psql` for PostgreSQL in the Databases plugin: `brew install libpq`

## Using it

macOS asks for permission the first time the app opens Desktop, Documents, Downloads or an external
drive. To avoid these questions, add McCommander under System Settings › Privacy & Security › Full Disk Access.

The function keys need the `fn` key unless "Use F1, F2, etc. keys as standard function keys" is on in
System Settings › Keyboard. Help › Keyboard Shortcuts lists all keys.

## Layout

- `Sources/McCommanderCore`: listing, sorting, masks, copy/move/delete engine, search, archives. No UI; tested.
- `Sources/McCommander`: the AppKit interface.
- `App/Info.plist`: bundle settings and the version. `scripts/make-icon.swift` draws the icon.
- `App/Resources`: files the app reads while it runs, such as the draw.io viewer. `THIRD-PARTY.md` there
  names their origin and licence.
- `Plugins`: the plugins that come with the app. `docs/PLUGINS.md` describes them and the plugin interface.
- `docs/RELEASING.md`: versions, releases, signing and notarisation.

## Archives, servers, compare and synchronise

- **Archives as folders.** Enter on a zip, jar, tar, tgz, 7z, rar or iso opens it like a folder:
  F3 views a file, F5 copies files out. F5 from a folder on the Mac also adds files and F8 deletes entries, in
  zip, jar, tar, tgz, tar.bz2, tar.xz, 7z and cpio; rar and iso can only be read. Apart from zip and jar, the whole
  archive is written again for every change, which takes a while when it is large.
- **Administrator.** Commands › Restart as Administrator starts the app again as root, for files your own
  account may not touch. The window title says so. Quit and reopen to go back.
- **SFTP.** Commands › Connect to Server (⌘K), or type `sftp://user@host/folder` in the path line.
  It uses the `ssh` and `sftp` tools of macOS, so keys, the SSH agent and `~/.ssh/config` work as in the
  terminal. A password is asked for when the server wants one and is never stored. F3, F4 (every save sends
  the file back), F5, F6, F7, F8 and ⇧F6 work on a server; a server has no trash.
- **FTP and FTPS.** Commands › Connect to Server (⌘K), or type `ftp://user@host/folder` or
  `ftps://user@host/folder` in the path line. It uses the `curl` of macOS. Plain FTP sends the password and the
  files unencrypted; use FTPS or SFTP where the server offers it. The password is kept in memory until you
  disconnect or quit. The same keys work as with SFTP.
- **Compare and merge** (⇧F3): mark two items in one panel, or put the cursor on one item in each panel.
  Two folders open in the folder comparison. A file in an archive or on a server is compared as a read-only
  copy. For two files, differences are coloured and the changed characters are marked; ⌘→ and ⌘← copy a
  difference to the other side, ⌘Z takes it back, ⌘S saves.
- **Compare and synchronise folders** (⇧⌘S): shows the two folders as aligned trees, by date and size or by
  content, and copies the newer and the missing files. It never deletes a file. A side may be a folder in an
  archive, on a server or in a plugin; dates there are coarse, so files of the same size whose dates are
  close count as the same, and contents are not compared.

## Tools

- **Multi-rename** (⌃M): rename the marked files from a pattern with counter, date, search and replace (also
  regular expressions) and letter case. Every new name is previewed; the last rename can be undone.
- **Large files**: a file over 8 MB opens in a viewer that reads only what is on screen, as text or hex,
  with search and go to line. Files of many gigabytes open at once.
- **Folder tree** (⌥F10): shows the folders as a tree inside the panel, left of the file list. Moving in the
  tree shows that folder's files; Enter or Tab goes to the list, ⌥F10 hides the tree again.
- **Branch view** (⌃B): the files of all subfolders in one list.
- **Terminal in a panel** (⌃T): a real terminal in the panel opposite the active one, with your login shell
  started in the active panel's folder. Tab goes into it, ⌃Tab goes back to the file list; ⌃T or `exit`
  closes it. Function keys go to the program in the terminal while it has the focus; ⌘3 … ⌘8 still act on
  the files. ⌃⇧T moves the terminal into a window of its own with everything in it still running, or opens
  a new terminal window when no panel shows one. ⇧⌘T opens the Terminal app instead.
- **Checksums**: Files › Create Checksum File writes MD5, SHA-1, SHA-256 or SHA-512 sums in the format of
  `shasum`; Verify Checksum File checks them.
- **Background transfers**: a copy or move between folders on the Mac has a Background button. It then runs in
  Commands › Background Transfers, where it can be paused and stopped, and other work goes on.
- **Saved servers**: the Connect to Server dialog lists the servers you connected to. Passwords are never saved.
- **Three views per panel**: a list with columns (⌥⌘1), brief with only names in several columns (⌥⌘2), and
  thumbnails (⌥⌘3). Files that are only in the cloud show their icon, so nothing is downloaded for a thumbnail.
- **Columns**: right-click the column titles, or Show › Columns of This Panel, to choose from thirteen columns, for
  example kind, date created, owner, Finder tags or picture size. Drag a title to move it. Each panel has its
  own set. Sorting works by name, extension, size and date.
- **Colours and fonts** (Configuration › Colours and Fonts): fonts of the file list and of text windows, the colours
  of the panels, and a colour for file types such as `*.jpg;*.png`.
- **Customise** (⌘,): change the shortcut of any menu command, and choose and order the toolbar buttons.
  Function keys that the main window handles itself (F2 … F9) keep working next to a new shortcut.

- **Markdown preview**: a `.md` file shows as a formatted page in the preview panel (⌃Q) and in the viewer
  (F3); the viewer's Text mode still shows the source. Pictures on the web are not loaded.
- **Coloured text in the preview panel**: YAML, JSON, TOML and source code show with the same syntax colours
  as the viewer, with line numbers. Click an arrow in the gutter to collapse a YAML node, a JSON object, a
  function or a class; right-click the gutter for Collapse All and Expand All.
- **draw.io diagrams**: a `.drawio` file shows as the drawing in the preview panel and in the viewer, with
  buttons for pages and zoom. It works offline; pictures that a diagram takes from the web are not loaded.
- **Link to the previewed file**: the path line above a preview is a link; a click opens the file in its app.
- **Cloud folders in the drive bar**: when the Google Drive, OneDrive or Dropbox app is installed and signed
  in, or iCloud Drive is on, the account shows as a button next to the disks. Nothing to set up.
- **Plugins** (⌘P): Databases (SQLite and PostgreSQL tables as CSV files) comes with the app.
  `docs/PLUGINS.md` explains how to set it up and how to write your own plugin in any language.

## Not built yet

Sorting by the added columns, creating folders or renaming inside archives, and copying straight from one server to another.

## Licence

MIT. See [LICENSE](LICENSE). The terminal in a panel is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)
by Miguel de Icaza, also under the MIT licence. Markdown is read with
[swift-cmark](https://github.com/swiftlang/swift-cmark) (BSD 2-clause). draw.io diagrams are drawn by the
viewer of [draw.io](https://github.com/jgraph/drawio), © JGraph Ltd, under the Apache License 2.0; see
`App/Resources/THIRD-PARTY.md`.
