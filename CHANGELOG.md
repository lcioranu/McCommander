# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.2.2] - 2026-12-24

### Fixed
- Move to Trash failed on Google Drive and other cloud drives with "you don't have permission to access it".
  The file now goes to the drive's own trash.

## [0.2.1] - 2026-12-23

### Fixed
- Select All (⌘A) did nothing in the list with columns; it worked only in the brief and thumbnail views.

## [0.2.0] - 2026-12-23

### Added
- Marking several files with the mouse, as in Total Commander: ⇧-click marks from the cursor to the file
  clicked, ⌘-click marks one file and a drag with ⌘ held marks every file it passes, and a drag with the right
  button does the same. A right click without a drag still opens the context menu, now when the button is let go.
- Marking with the keyboard: ⇧Home, ⇧End, ⇧Page Up and ⇧Page Down mark up to there, and ⇧← ⇧→ in the brief
  and thumbnail views. Mark menu: mark or unmark the files with the same extension as the one under the cursor
  (⌥ with the grey + and −); ⌃ with the grey + and − marks and unmarks all.
- Customise › Keyboard Shortcuts warns about overlaps: before a shortcut is taken from another command it asks,
  it also asks when the key is one the file list or macOS already uses, and a ⚠ marks every overlap in the list.
  Mark › Mark and Move Down can now be given a shortcut (useful on keyboards without Insert).
- Keyboards without a numeric keypad: ⌘= marks by mask, ⌘− unmarks by mask and ⌥⌘A inverts the marks.
- FTP: Connect to Server (⌘K) now also takes FTP and FTPS (FTP with encryption) servers, or type
  `ftp://user@host/folder` in the path line. Copying, viewing, editing, renaming and deleting work as on an
  SFTP server. The password is asked for when it is needed and never stored; a certificate that cannot be
  verified is asked about.
- Brief view (⌥⌘2): names only, in several columns. Thumbnails (⌥⌘3): a picture of every file. ⌥⌘1 goes back
  to the list with columns. Each panel remembers its view.
- Columns: right-click the column titles to choose them, drag a title to move it. New ones: kind, date created,
  added and last opened, owner, group, permissions as a number, Finder tags, and picture size in pixels.
- Colours and fonts (Configuration › Colours and Fonts): the font of the file list and of text windows, the
  colours of names, background, marks, cursor and path line, a colour per file type, and the size of thumbnails.
- Archives: files can be added to and deleted from tar, tgz, tar.bz2, tar.xz, 7z and cpio archives, as
  in zip before. The old archive is replaced only after the new one is complete.

### Changed
- "Other Panel Shows the Same Folder" moved from ⌘= to ⌥⌘=, so that ⌘= (the + key) can mark by mask.

### Fixed
- Move to Trash on a disk without a Trash no longer fails once per file: it asks whether to delete for good.
  On a read-only disk, such as one in Windows (NTFS) format, it says so at once.
- The downloaded app opens whichever tool unpacks the zip. Unpacked with some tools, such as `unzip` in the
  terminal, 0.1.2 had a broken signature.

## [0.1.2] - 2026-12-20

### Added
- Terminal in a panel (⌃T): a real terminal in the panel opposite the active one, started in the active
  panel's folder. ⌃⇧T detaches it into a window of its own, with the shell still running.
- Drive bar: Google Drive, OneDrive, Dropbox and iCloud Drive show next to the disks when their own app is
  installed and signed in. Nothing to set up.
- Markdown files (.md) are shown as a formatted page, with headings, tables, task lists, code blocks and the
  pictures next to the file, in the preview panel (⌃Q) and in the viewer (F3, new mode Preview). The page runs
  no scripts and loads nothing from the network; web links open in the browser.
- Preview panel (⌃Q): YAML, JSON, TOML, source code and the other text files the viewer knows are shown as
  text with syntax colours and line numbers. Quick Look showed YAML and some others as a bare icon.
- Preview panel: collapse and expand parts of a text file, as in an editor. An arrow in the gutter marks every
  line that has lines indented below it: a YAML node, a JSON object, a function, a class. Right-click the
  gutter for Collapse All and Expand All.
- Preview panel: the path line shows the previewed file as a link; a click opens the file in its app.
- draw.io diagrams (.drawio, .dio) are drawn in the preview panel and in the viewer (F3, mode Preview), with
  buttons for pages and zoom. The drawing is done by draw.io's own viewer, which comes with the app and
  works offline.

### Changed
- README: screenshots, and step-by-step instructions to build the app from source.
- The released build is signed with a Developer ID certificate and notarised by Apple, so macOS opens it
  without a warning. The 0.1.0 and 0.1.1 builds were signed for local use only.

### Removed
- The Cloud Storage plugin and its use of rclone. Signing in to Google Drive through rclone's shared Google
  app is often refused ("rate limit exceeded"). Cloud accounts now show in the drive bar through the
  service's own app.

### Fixed
- Drive bar: in a narrow panel the buttons on the right were hidden under the free-space text.
- Multi-rename: the label "start" of the counter was cut off.
- Preview panel: a picture with transparent parts showed the file list through it.

## [0.1.1] - 2026-12-19

### Changed
- The folder tree (⌥F10) opens inside the panel, left of the file list, and follows the panel's folder. It
  was a separate window.
- New app icon: two sheets with a two-way arrow between them.

## [0.1.0] - 2026-12-19

### Added
- Multi-rename tool (⌃M) with patterns, counter, date, search and replace, letter case, preview and undo.
- Viewer for very large files: text or hex, search, go to line, without loading the file.
- Folder tree (⌥F10) and branch view (⌃B, all files of the subfolders in one list).
- Create and verify checksum files (MD5, SHA-1, SHA-256, SHA-512).
- Copy and move can go on in the background, with pause and stop (Commands › Background Transfers).
- Files can be added to and deleted from zip archives that are open as a folder.
- Folder comparison also for folders in archives, on servers and in plugins; it shows what it is reading and
  can be stopped early.
- The SFTP dialog remembers the servers connected to.
- Customise (⌘,): shortcuts of the menu commands and the buttons of the toolbar.
- Plugins (⌘P): programs that show cloud accounts, databases or anything else as folders. Two come with the
  app: Cloud Storage (through rclone) and Databases (SQLite, PostgreSQL). See docs/PLUGINS.md.
- Archives (zip, jar, tar, tgz, 7z, rar, iso) open like folders for reading; files are viewed and copied out.
- SFTP servers in a panel (⌘K): browse, view, edit, copy both ways, move, rename, new folder, delete.
- Compare two text files side by side and merge differences in either direction (⇧F3); other files are
  compared byte by byte.
- The file comparison colours each side for what it holds, marks the changed characters inside a line, has
  copy arrows between the sides, an All / Differences filter and a strip that shows where the differences are.
- The folder comparison shows the two folders as aligned trees with an All / Differences / Same filter; a
  double click on a file compares the two versions.
- Commands › Restart as Administrator: runs McCommander as root after macOS asks for the password.
- Plugins menu: Connect Google Drive, OneDrive, Dropbox, Box, Google Photos and pCloud.
- Synchronise the folders of the two panels, with subfolders, by date and size or by content (⇧⌘S).
- Two file panels with tabs, drive bar, path line, sortable columns and status line.
- Copy, move, rename, new folder, new file, move to Trash and delete, with progress, cancel and overwrite questions.
- Marking files with Space, Shift+arrows, by mask, invert, and comparing the two folders.
- Syntax colours in the viewer for common programming languages, JSON, XML/HTML, YAML, configuration files,
  Markdown, CSS and diffs.
- Built-in text editor (F4) with the same syntax colours, save, undo and find.
- Picture viewer: window sized to the picture (at most 60% of the screen), full screen, and ← → to browse
  the pictures of the folder.
- Commands typed on the command line run in a terminal window.
- ⌘3 … ⌘8 as alternatives to F3 … F8.
- Viewer (text, hex, image), Quick Look, quick view panel, find files by name and text.
- Pack and unpack archives, command line, directory hotlist, history, drag and drop, clipboard.
