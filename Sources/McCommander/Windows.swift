import AppKit
import McCommanderCore

// MARK: - Progress sheet

final class ProgressSheet {
    let panel: NSPanel
    var onCancel: (() -> Void)?
    /// When set, the sheet has a button that lets the work go on in the background.
    var onBackground: (() -> Void)? {
        didSet { backgroundButton.isHidden = onBackground == nil }
    }
    private let backgroundButton = NSButton(title: "Background", target: nil, action: nil)
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()

    init(title: String, cancellable: Bool = true) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 130),
                        styleMask: [.titled], backing: .buffered, defer: true)
        titleLabel.stringValue = title
        titleLabel.font = NSFont.boldSystemFont(ofSize: 13)
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.font = Theme.smallFont
        countLabel.font = Theme.smallFont
        countLabel.textColor = Theme.dimmed
        bar.style = .bar
        bar.isIndeterminate = true
        bar.minValue = 0
        bar.maxValue = 1
        bar.startAnimation(nil)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancel.keyEquivalent = "\u{1b}"
        backgroundButton.target = self
        backgroundButton.action = #selector(backgroundClicked)
        backgroundButton.toolTip = "Carry on in the background. See Commands › Background Transfers."
        backgroundButton.isHidden = true
        let bottom = NSStackView(views: [countLabel, NSView(), backgroundButton, cancel])
        bottom.orientation = .horizontal
        let rows: [NSView] = [titleLabel, detailLabel, bar, bottom]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true }
        cancel.isHidden = !cancellable
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 130))
        content.pin(stack)
        panel.contentView = content
    }

    @objc private func backgroundClicked() { onBackground?() }

    @objc private func cancelClicked() {
        detailLabel.stringValue = "Stopping…"
        onCancel?()
    }

    func update(_ progress: FileOperation.Progress) {
        detailLabel.stringValue = progress.currentPath
        if progress.bytesTotal > 0 {
            bar.isIndeterminate = false
            bar.doubleValue = Double(progress.bytesDone) / Double(progress.bytesTotal)
            countLabel.stringValue = "\(Format.size(progress.bytesDone)) of \(Format.size(progress.bytesTotal))"
                + ", file \(min(progress.itemsDone + 1, progress.itemsTotal)) of \(progress.itemsTotal)"
        } else if progress.itemsTotal > 0 {
            bar.isIndeterminate = false
            bar.doubleValue = Double(progress.itemsDone) / Double(progress.itemsTotal)
            countLabel.stringValue = "\(progress.itemsDone) of \(progress.itemsTotal)"
        }
    }

    func setDetail(_ text: String) {
        detailLabel.stringValue = text
    }
}

// MARK: - Auxiliary windows

/// Keeps viewer, search and output windows alive while they are open.
enum WindowKeeper {
    private static var controllers: [NSWindowController] = []

    static func show(_ controller: NSWindowController) {
        controllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: controller.window,
                                               queue: .main) { _ in
            controllers.removeAll { $0 === controller }
        }
    }
}

/// A window that closes on Escape.
final class AuxWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(nil) }
}

func makeAuxWindow(title: String, size: NSSize) -> NSWindow {
    let window = AuxWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    window.title = title
    window.isReleasedWhenClosed = false
    window.center()
    return window
}

func makeTextView(monospaced: Bool = true) -> (NSScrollView, NSTextView) {
    let scroll = NSTextView.scrollableTextView()
    let text = scroll.documentView as! NSTextView
    text.isEditable = false
    text.isRichText = false
    text.font = monospaced ? Theme.textFont : NSFont.systemFont(ofSize: 13)
    text.textContainerInset = NSSize(width: 6, height: 6)
    text.usesFindBar = true
    text.isIncrementalSearchingEnabled = true
    return (scroll, text)
}

// MARK: - Viewer (F3)

final class ViewerWindowController: NSWindowController {
    static let textLimit = 8 * 1024 * 1024
    static let hexLimit = 512 * 1024

    private var url: URL
    /// The pictures in the same folder, for the left and right arrows.
    private var pictures: [URL] = []
    private var sizedForPicture = false
    private let previousButton = NSButton(title: "‹", target: nil, action: nil)
    private let nextButton = NSButton(title: "›", target: nil, action: nil)
    private let counterLabel = NSTextField(labelWithString: "")
    private let fullScreenButton = NSButton(title: "Full Screen", target: nil, action: nil)
    private let modes = NSSegmentedControl(labels: ["Text", "Hex", "Image", "Preview"], trackingMode: .selectOne, target: nil, action: nil)
    private let note = NSTextField(labelWithString: "")
    private let textScroll: NSScrollView
    private let textView: NSTextView
    private let imageView = NSImageView()
    /// A Markdown file as a formatted page, or a draw.io diagram as the drawing.
    private let pageView = PageView(frame: .zero)
    private var pageKind: String?
    private var data = Data()
    private var fileSize: Int64 = 0
    private let colorBox = NSButton(checkboxWithTitle: "Syntax colours", target: nil, action: nil)
    private var language: SyntaxLanguage?
    private var highlightPass = 0
    /// Larger texts are shown without colours, to keep the viewer quick.
    static let highlightLimit = 3 * 1024 * 1024

    init(url: URL) {
        self.url = url
        (textScroll, textView) = makeTextView()
        let window = makeAuxWindow(title: url.lastPathComponent + " — Viewer", size: NSSize(width: 860, height: 620))
        super.init(window: window)

        modes.target = self
        modes.action = #selector(modeChanged)
        note.font = Theme.smallFont
        note.textColor = Theme.dimmed
        colorBox.target = self
        colorBox.action = #selector(modeChanged)
        colorBox.state = UserDefaults.standard.object(forKey: "viewerColors") as? Bool == false ? .off : .on
        for (button, action, tip) in [(previousButton, #selector(previousPicture), "Previous picture (←)"),
                                      (nextButton, #selector(nextPicture), "Next picture (→ or Space)"),
                                      (fullScreenButton, #selector(toggleFullScreen), "Full screen (F)")] {
            button.target = self
            button.action = action
            button.toolTip = tip
            button.bezelStyle = .rounded
            button.refusesFirstResponder = true
        }
        previousButton.font = NSFont.systemFont(ofSize: 16)
        nextButton.font = NSFont.systemFont(ofSize: 16)
        counterLabel.font = Theme.smallFont
        counterLabel.textColor = Theme.dimmed
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.minSize = NSSize(width: 420, height: 300)
        let top = NSStackView(views: [modes, note, NSView(), previousButton, counterLabel, nextButton, fullScreenButton,
                                      colorBox])
        top.orientation = .horizontal
        top.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        imageView.imageScaling = .scaleProportionallyDown
        // Without this the picture's own size pushes the window as large as the picture.
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            imageView.setContentCompressionResistancePriority(.init(1), for: axis)
            imageView.setContentHuggingPriority(.init(1), for: axis)
        }
        let body = NSView()
        body.pin(textScroll)
        body.pin(imageView)
        body.pin(pageView)
        body.setContentHuggingPriority(.defaultLow, for: .vertical)
        let content = NSView()
        for view in [top, body] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 36),
            body.topAnchor.constraint(equalTo: top.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.setContentSize(NSSize(width: 860, height: 620))
        window.center()
        load()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func load() {
        window?.title = url.lastPathComponent + " — Viewer"
        language = nil
        data = Data()
        fileSize = DirectoryLister.item(atPath: url.path)?.size ?? 0
        if let handle = try? FileHandle(forReadingFrom: url) {
            data = (try? handle.read(upToCount: Self.textLimit)) ?? Data()
            try? handle.close()
        }
        let image = NSImage(contentsOf: url)
        modes.setEnabled(image != nil, forSegment: 2)
        imageView.image = image
        let looksBinary = data.prefix(4096).contains(0)
        if !looksBinary {
            let firstLine = String(decoding: data.prefix(200), as: UTF8.self).components(separatedBy: .newlines).first ?? ""
            language = SyntaxLanguage.detect(fileName: url.lastPathComponent, firstLine: firstLine)
        }
        pageKind = looksBinary ? nil : PageView.kind(of: url)
        modes.setEnabled(pageKind != nil, forSegment: 3)
        if pageKind != nil { pageView.show(url) }
        modes.selectedSegment = image != nil ? 2 : (looksBinary ? 1 : (pageKind != nil ? 3 : 0))
        if let image {
            if pictures.isEmpty { pictures = Self.pictures(in: url.deletingLastPathComponent()) }
            if !sizedForPicture {
                sizedForPicture = true
                fitWindow(to: image)
            }
        }
        modeChanged()
    }

    // MARK: Pictures

    private static let pictureExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "bmp", "webp", "ico", "icns", "svg", "avif",
    ]

    private static func pictures(in folder: URL) -> [URL] {
        let items = (try? DirectoryLister.list(folder, showHidden: Settings.showHidden)) ?? []
        return DirectoryLister.sort(items.filter { !$0.isDirectory && pictureExtensions.contains($0.ext.lowercased()) },
                                    by: SortSpec()).map(\.url)
    }

    /// Gives the window the size of the picture, but at most 60% of the screen and never tiny.
    private func fitWindow(to image: NSImage) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let limit = NSSize(width: screen.width * 0.6, height: screen.height * 0.6 - 36)
        var size = image.size
        let scale = min(1, limit.width / max(size.width, 1), limit.height / max(size.height, 1))
        size = NSSize(width: max(size.width * scale, 560), height: max(size.height * scale, 320) + 36)
        window.setContentSize(size)
        window.center()
    }

    private func step(_ delta: Int) {
        guard modes.selectedSegment == 2, pictures.count > 1 else { return }
        let current = pictures.firstIndex { $0.path == url.path } ?? 0
        url = pictures[(current + delta + pictures.count) % pictures.count]
        load()
    }

    @objc private func previousPicture() { step(-1) }
    @objc private func nextPicture() { step(1) }
    @objc private func toggleFullScreen() { window?.toggleFullScreen(nil) }

    override func keyDown(with event: NSEvent) {
        guard modes.selectedSegment == 2 else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 123, 126: step(-1)        // left, up
        case 124, 125, 49: step(1)     // right, down, space
        case 3: toggleFullScreen()     // F
        default: super.keyDown(with: event)
        }
    }

    @objc private func modeChanged() {
        let mode = modes.selectedSegment
        imageView.isHidden = mode != 2
        pageView.isHidden = mode != 3
        textScroll.isHidden = mode >= 2
        var notes = [Format.size(fileSize)]
        switch mode {
        case 0:
            let text = String(data: data, encoding: .utf8) ?? (String(data: data, encoding: .isoLatin1) ?? "")
            highlightPass += 1
            textView.string = text
            textView.textColor = Theme.text
            if fileSize > Int64(data.count) { notes.append("showing the first \(Format.size(Int64(data.count)))") }
            if let language {
                notes.append(language.name)
                UserDefaults.standard.set(colorBox.state == .on, forKey: "viewerColors")
                if colorBox.state == .on {
                    if data.count <= Self.highlightLimit {
                        highlight(text, language)
                    } else {
                        notes.append("too large for colours")
                    }
                }
            }
        case 1:
            let shown = data.prefix(Self.hexLimit)
            highlightPass += 1
            textView.string = Self.hexDump(shown)
            textView.textColor = Theme.text
            if fileSize > Int64(shown.count) { notes.append("showing the first \(Format.size(Int64(shown.count)))") }
        case 2:
            if let size = imageView.image?.representations.first {
                notes.append("\(size.pixelsWide) × \(size.pixelsHigh) pixels")
            }
        default:
            notes.append(pageKind ?? "")
            if pageView.isCutOff { notes.append("showing the first \(Format.size(Int64(PageView.limit)))") }
        }
        note.stringValue = notes.joined(separator: " — ")
        let browsing = mode == 2 && pictures.count > 1
        previousButton.isHidden = !browsing
        nextButton.isHidden = !browsing
        counterLabel.isHidden = !browsing
        fullScreenButton.isHidden = mode != 2
        if browsing, let index = pictures.firstIndex(where: { $0.path == url.path }) {
            counterLabel.stringValue = "\(index + 1) of \(pictures.count)"
        }
        colorBox.isHidden = mode != 0 || language == nil
        window?.makeFirstResponder(mode == 2 ? nil : (mode == 3 ? pageView.keyView : textView))
    }

    /// Finds the tokens in the background and colours the text when they are ready.
    private func highlight(_ text: String, _ language: SyntaxLanguage) {
        highlightPass += 1
        let pass = highlightPass
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tokens = SyntaxHighlighter.tokens(text, language: language)
            DispatchQueue.main.async {
                guard let self, pass == self.highlightPass, let storage = self.textView.textStorage else { return }
                let length = storage.length
                let bold = NSFontManager.shared.convert(Theme.textFont, toHaveTrait: .boldFontMask)
                storage.beginEditing()
                for token in tokens where token.range.location + token.range.length <= length {
                    storage.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: token.range)
                    if token.kind == .heading { storage.addAttribute(.font, value: bold, range: token.range) }
                }
                storage.endEditing()
            }
        }
    }

    static func hexDump(_ data: Data) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var out = [UInt8]()
        out.reserveCapacity(data.count / 16 * 78 + 80)
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            for shift in stride(from: 28, through: 0, by: -4) { out.append(digits[(offset >> shift) & 0xF]) }
            out.append(contentsOf: [58, 32])
            let line = bytes[offset..<min(offset + 16, bytes.count)]
            for (index, byte) in line.enumerated() {
                out.append(digits[Int(byte >> 4)])
                out.append(digits[Int(byte & 0xF)])
                out.append(32)
                if index == 7 { out.append(32) }
            }
            let missing = 16 - line.count
            if missing > 0 { out.append(contentsOf: [UInt8](repeating: 32, count: missing * 3 + (line.count <= 8 ? 1 : 0))) }
            out.append(32)
            for byte in line { out.append(byte >= 32 && byte < 127 ? byte : 46) }
            out.append(10)
            offset += 16
        }
        return String(decoding: out, as: UTF8.self)
    }
}

// MARK: - Search (⌥F7)

final class SearchWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    var onGoTo: ((URL) -> Void)?

    private let maskField = NSTextField(string: "*")
    private let rootField = NSTextField(string: "")
    private let textField = NSTextField(string: "")
    private let caseBox = NSButton(checkboxWithTitle: "Case sensitive", target: nil, action: nil)
    private let subBox = NSButton(checkboxWithTitle: "Search subfolders", target: nil, action: nil)
    private let hiddenBox = NSButton(checkboxWithTitle: "Include hidden files", target: nil, action: nil)
    private let startButton = NSButton(title: "Start Search", target: nil, action: nil)
    private let goButton = NSButton(title: "Go to File", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let table = NSTableView()
    private var results: [URL] = []
    private var search: FileSearch?
    private var lastStatus = Date.distantPast

    init(root: URL) {
        let window = makeAuxWindow(title: "Find Files", size: NSSize(width: 720, height: 520))
        super.init(window: window)
        window.delegate = self
        rootField.stringValue = root.path
        subBox.state = .on
        hiddenBox.state = Settings.showHidden ? .on : .off
        textField.placeholderString = "optional"

        func label(_ text: String) -> NSTextField {
            let l = NSTextField(labelWithString: text)
            l.alignment = .right
            return l
        }
        let grid = NSGridView(views: [
            [label("Search for:"), maskField],
            [label("Search in:"), rootField],
            [label("Containing text:"), textField],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 6
        let options = NSStackView(views: [subBox, hiddenBox, caseBox, NSView()])
        options.orientation = .horizontal
        options.spacing = 16

        startButton.target = self
        startButton.action = #selector(toggleSearch)
        startButton.keyEquivalent = "\r"
        goButton.target = self
        goButton.action = #selector(goToFile)
        goButton.isEnabled = false
        statusLabel.font = Theme.smallFont
        statusLabel.textColor = Theme.dimmed
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [statusLabel, NSView(), goButton, startButton])
        buttons.orientation = .horizontal

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        column.title = "Found files"
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.style = .plain
        table.rowHeight = Theme.rowHeight
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(goToFile)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        let stack = NSStackView(views: [grid, options, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        let content = NSView()
        content.pin(stack)
        for view in [grid, options, scroll, buttons] as [NSView] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -28).isActive = true
        }
        window.contentView = content
        window.initialFirstResponder = maskField
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggleSearch() {
        if let running = search {
            running.cancel()
            return
        }
        let root = expandPath(rootField.stringValue, relativeTo: FileManager.default.homeDirectoryForCurrentUser)
        results = []
        table.reloadData()
        goButton.isEnabled = false
        let search = FileSearch(.init(root: root, mask: maskField.stringValue, text: textField.stringValue,
                                      caseSensitive: caseBox.state == .on, recursive: subBox.state == .on,
                                      includeHidden: hiddenBox.state == .on))
        self.search = search
        startButton.title = "Stop"
        search.onFound = { [weak self] batch in
            DispatchQueue.main.async {
                guard let self, self.search === search else { return }
                self.results += batch
                self.table.noteNumberOfRowsChanged()
                self.goButton.isEnabled = true
            }
        }
        search.onDirectory = { [weak self] directory in
            DispatchQueue.main.async {
                guard let self, self.search === search, Date().timeIntervalSince(self.lastStatus) > 0.1 else { return }
                self.lastStatus = Date()
                self.statusLabel.stringValue = directory
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            search.run()
            DispatchQueue.main.async {
                guard let self, self.search === search else { return }
                self.search = nil
                self.startButton.title = "Start Search"
                self.statusLabel.stringValue = "\(self.results.count) file(s) found" + (search.isCancelled ? " (stopped)" : "")
                if !self.results.isEmpty {
                    self.window?.makeFirstResponder(self.table)
                    self.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                }
            }
        }
    }

    @objc private func goToFile() {
        let row = table.selectedRow
        guard results.indices.contains(row) else { return }
        onGoTo?(results[row])
        close()
    }

    func windowWillClose(_ notification: Notification) {
        search?.cancel()
        search = nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.font = Theme.font
            label.lineBreakMode = .byTruncatingHead
            cell.pin(label, insets: NSEdgeInsets(top: 1, left: 4, bottom: 1, right: 4))
            cell.textField = label
            return cell
        }()
        cell.textField?.stringValue = results[row].path
        return cell
    }
}

// MARK: - Keyboard help

enum ShortcutsWindow {
    static let text = """
    FILE OPERATIONS
      F3                 View file (pictures: ← → browse the folder, F full screen)
      ⇧F3                Compare the file or folder under the cursor with the one in the other panel
                         (or two marked items of one panel); differences can be merged.
                         With nothing to pair, it compares the folders of the two panels.
      F4                 Edit file (⌘S saves)   ⇧F4   New text file
      F5                 Copy                   ⇧F5   Copy within the same folder
      F6                 Move or rename         ⇧F6   Rename
      F7                 New folder
      F8  or  ⌘⌫         Move to Trash          ⇧F8   Delete at once
      ⌥F5                Pack                   ⌥F9   Unpack
      ⌥F7                Find files
      ⇧⌘S                Compare and synchronise the two folders
      ⌃M                 Multi-rename the marked files
      ⌥F10               Folder tree            ⌃B    Branch view: all files of the subfolders
      ⌃T                 Terminal in the other panel (⌃Tab goes back to the files)
      ⌃⇧T                Detach the terminal into a window of its own
      ⌘,                 Customise shortcuts and toolbar
      ⌥↩                 Properties
      ⌘C / ⌘V            Copy files to and paste them from the clipboard

    NAVIGATION
      ↩                  Open folder, archive or file    ⌘↓    Also enters packages such as .app
      ⌘K                 Connect to a server (or type sftp://, ftps:// or ftp:// user@host/folder in the path, ⌘L)
      ⌘P                 Plugins: databases, and your own
      ⌫  or  ⌘↑          Parent folder          ⌃\\    Root folder
      ⇥                  Other panel
      ⌥← / ⌥→            Back / forward         ⌥↓    History
      ⌃D                 Directory hotlist
      ⌃← / ⌃→            Open the folder under the cursor in the other panel
      ⌘T / ⌘W / ⌃⇥       New tab / close tab / next tab
      ⌘L                 Edit the path
      F2  or  ⌘R         Read the folder again
      ⌘U                 Swap panels            ⌥⌘=   Other panel shows the same folder
      = button           Above each panel: show the other panel's folder here

    MARKING FILES
      Space              Mark or unmark (and measure a folder)
      ⇧↓ / ⇧↑  or  Ins   Mark and move on       ⇧Home / ⇧End / ⇧Page   Mark up to there
      ⌘=  /  ⌘−          Mark / unmark by mask (also the grey + and − of a numeric keypad)
      ⌥⌘A                Invert marks (also the grey *)
      ⌘A / ⇧⌘A           Mark all / unmark all
      ⇧-click            Mark from the cursor to the file clicked
      ⌘-click, ⌘-drag    Mark one file, or every file the mouse passes
      Right-button drag  Mark every file the mouse passes
      ⌥ grey + / −       Mark / unmark the files with the same extension
      ⇧F2                Compare the two folders

    COMPARE WINDOW
      ⌥↓ / ⌥↑            Next / previous difference
      ⌘→ / ⌘←            Copy the difference to the right / to the left
      ⌘Z                 Take back the last copy      ⌘S    Save the changed side

    ARCHIVES AND SERVERS
      Archives (zip, tar, tgz, 7z, rar, jar, iso) open like folders: F3 views, F5 copies out.
      F5 also adds files and F8 deletes entries, except in rar and iso, which can only be read.
      On a server F3, F4, F5, F6, F7, F8 and ⇧F6 work. F4 sends the file back on every save.

    VIEW
      ⌥⌘1 / ⌥⌘2 / ⌥⌘3    Full list, brief view, thumbnails
      Right-click titles Choose the columns; drag a title to move it
      ⌃F3 … ⌃F6          Sort by name, extension, date, size
      ⇧⌘.                Show hidden files
      ⌃Q                 Quick view in the other panel
      ⌘Y                 Quick Look

    COMMAND LINE
      Type               Letters go to the command line (or to quick search: see Configuration)
      ⌃⌥ letters         Quick search in the file list
      ⌘↩                 Put the file name on the command line
      ↩                  Run the command in a terminal window, in the panel's folder (cd changes the panel)
      Esc                Clear the command line

    ⌘3 … ⌘8 do the same as F3 … F8 and need no fn key.
    The function keys need the fn key unless “Use F1, F2, etc. keys as standard
    function keys” is on in System Settings › Keyboard. Every command is also in the menus.
    """

    static func show() {
        let window = makeAuxWindow(title: "Keyboard Shortcuts", size: NSSize(width: 680, height: 640))
        let (scroll, textView) = makeTextView()
        textView.string = text
        let content = NSView()
        content.pin(scroll)
        window.contentView = content
        WindowKeeper.show(NSWindowController(window: window))
    }
}
