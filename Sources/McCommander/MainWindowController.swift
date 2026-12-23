import AppKit
import McCommanderCore
import Quartz
import UniformTypeIdentifiers

final class MainWindowController: NSWindowController, NSWindowDelegate, PanelDelegate, NSTextFieldDelegate,
    NSMenuItemValidation, QLPreviewPanelDataSource {

    let left = PanelViewController(side: "left")
    let right = PanelViewController(side: "right")
    private(set) var active: PanelViewController
    private var other: PanelViewController { active === left ? right : left }

    private let split = NSSplitView()
    private let promptLabel = NSTextField(labelWithString: "")
    private let commandField = NSTextField(string: "")
    private var busy = false
    private var quickView = false

    init() {
        active = Settings.activeSide == "right" ? right : left
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = Self.isAdministrator ? "McCommander — Administrator (root)" : "McCommander"
        window.minSize = NSSize(width: 720, height: 400)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        left.delegate = self
        right.delegate = self
        buildContent()
        window.center()
        window.setFrameAutosaveName("MainWindow")
        active.setActive(true)
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleFunctionKey(event) == true ? nil : event
        }
        NotificationCenter.default.addObserver(forName: Theme.changed, object: nil, queue: .main) { [weak self] _ in
            self?.commandField.font = Theme.textFont
            self?.promptLabel.font = Theme.font
        }
        DispatchQueue.main.async {
            self.split.setPosition(self.split.bounds.width / 2, ofDividerAt: 0)
            self.active.focus()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Function keys

    /// Function keys are handled here, before menus and text fields, so they work wherever the focus is.
    /// ⌘3 … ⌘8 do the same as F3 … F8, for keyboards where the function keys control brightness and volume.
    private func handleFunctionKey(_ event: NSEvent) -> Bool {
        guard let window, window.isKeyWindow, ready else { return false }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if left.terminalHasFocus || right.terminalHasFocus {
            // ⌃Tab leaves the terminal; plain function keys belong to the program that runs in it.
            if event.keyCode == 48, mods == [.control] {
                (left.showsTerminal ? right : left).focus()
                return true
            }
            if mods.isEmpty { return false }
        }
        let functionKeys: [UInt16: Int] = [120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9]
        let digitKeys: [UInt16: Int] = [20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8]
        var number = functionKeys[event.keyCode]
        var plain = mods.isEmpty
        if number == nil, mods == [.command], let digit = digitKeys[event.keyCode] {
            number = digit
            plain = true
        }
        guard let number else { return false }
        switch (number, plain ? [] : mods) {
        case (2, []): refresh()
        case (2, [.shift]): compareFolders()
        case (3, []): viewFile()
        case (3, [.shift]): compareFiles()
        case (3, [.control]): sortByName()
        case (4, []): editFile()
        case (4, [.shift]): newFile()
        case (4, [.control]): sortByExtension()
        case (5, []): copyFiles()
        case (5, [.shift]): copyInPlace()
        case (5, [.option]): packFiles()
        case (5, [.control]): sortByDate()
        case (6, []): moveFiles()
        case (6, [.shift]): renameFile()
        case (6, [.control]): sortBySize()
        case (7, []): newFolder()
        case (7, [.option]): findFiles()
        case (8, []): deleteFiles()
        case (8, [.shift]): deletePermanently()
        case (9, [.option]): unpackFiles()
        default: return false
        }
        return true
    }

    // MARK: - Layout

    private func buildContent() {
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(left.view)
        split.addArrangedSubview(right.view)
        split.setContentHuggingPriority(.defaultLow, for: .vertical)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        func line() -> NSBox {
            let box = NSBox()
            box.boxType = .separator
            return box
        }
        let stack = verticalStack([buttonBar(), line(), split, line(), commandLine(), functionBar()])
        let content = NSView()
        content.pin(stack)
        window?.contentView = content
    }

    /// Every button the toolbar can show. The user picks and orders them in Customise.
    static let toolbarCatalog: [ToolbarEntry] = {
        let all: [(String, String, Selector)] = [
            ("arrow.clockwise", "Read the folder again (F2)", #selector(refresh)),
            ("chevron.left", "Back (⌥←)", #selector(goBack)),
            ("chevron.right", "Forward (⌥→)", #selector(goForward)),
            ("doc.on.doc", "Copy (F5)", #selector(copyFiles)),
            ("arrow.right.doc.on.clipboard", "Move (F6)", #selector(moveFiles)),
            ("folder.badge.plus", "New folder (F7)", #selector(newFolder)),
            ("trash", "Move to Trash (F8)", #selector(deleteFiles)),
            ("magnifyingglass", "Find files (⌥F7)", #selector(findFiles)),
            ("archivebox", "Pack (⌥F5)", #selector(packFiles)),
            ("shippingbox", "Unpack (⌥F9)", #selector(unpackFiles)),
            ("character.cursor.ibeam", "Multi-rename: rename many files from a pattern (⌃M)", #selector(multiRename)),
            ("doc.text.magnifyingglass", "Compare two files or two folders, and merge them (⇧F3)", #selector(compareFiles)),
            ("arrow.triangle.2.circlepath", "Synchronise the two folders (⇧⌘S)", #selector(synchroniseFolders)),
            ("network", "Connect to a server: SFTP or FTP (⌘K)", #selector(connectToServer)),
            ("puzzlepiece.extension", "Plugins: databases and more (⌘P)", #selector(showPlugins)),
            ("arrow.left.arrow.right", "Swap panels (⌘U)", #selector(swapPanels)),
            ("equal.square", "Match: the other panel shows this panel's folder (⌥⌘=)", #selector(targetEqualsSource)),
            ("eye", "Show hidden files (⇧⌘.)", #selector(toggleHidden)),
            ("rectangle.righthalf.inset.filled", "Quick view (⌃Q)", #selector(toggleQuickView)),
            ("list.bullet", "Full view: a list with columns (⌥⌘1)", #selector(viewFull)),
            ("rectangle.split.3x1", "Brief view: names in several columns (⌥⌘2)", #selector(viewBrief)),
            ("square.grid.2x2", "Thumbnails (⌥⌘3)", #selector(viewThumbnails)),
            ("tablecells", "Choose the columns of the panel", #selector(chooseColumns)),
            ("paintpalette", "Colours and fonts", #selector(customiseAppearance)),
            ("star", "Directory hotlist (⌃D)", #selector(showHotlist)),
            ("terminal", "Open Terminal here", #selector(openTerminal)),
            ("terminal.fill", "Terminal in the other panel (⌃T)", #selector(toggleTerminalPanel)),
            ("macwindow.badge.plus", "Terminal in its own window: detaches the one in the panel (⌃⇧T)", #selector(detachTerminal)),
            ("list.bullet.indent", "Folder tree (⌥F10)", #selector(showFolderTree)),
            ("rectangle.stack", "Branch view: all files of the subfolders in one list (⌃B)", #selector(toggleBranchView)),
            ("number", "Create a checksum file", #selector(createChecksums)),
            ("checkmark.seal", "Verify a checksum file", #selector(verifyChecksums)),
            ("arrow.up.arrow.down.circle", "Background transfers", #selector(showTransfers)),
            ("lock.shield", "Restart as administrator", #selector(restartAsAdministrator)),
            ("slider.horizontal.3", "Customise the toolbar and the shortcuts", #selector(customise)),
        ]
        return all.map { ToolbarEntry(id: NSStringFromSelector($0.2), symbol: $0.0, tip: $0.1, action: $0.2) }
    }()

    static let toolbarDefault: [String] = [
        "refresh", "goBack", "goForward", "-", "copyFiles", "moveFiles", "newFolder", "deleteFiles", "-",
        "findFiles", "packFiles", "unpackFiles", "multiRename", "-", "compareFiles", "synchroniseFolders",
        "connectToServer", "showPlugins", "-", "swapPanels", "targetEqualsSource", "toggleHidden", "toggleQuickView",
        "showHotlist", "showFolderTree", "toggleBranchView", "openTerminal", "toggleTerminalPanel",
    ]

    private let toolbarStack = NSStackView()

    private func buttonBar() -> NSView {
        toolbarStack.orientation = .horizontal
        toolbarStack.spacing = 2
        toolbarStack.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        fillToolbar()
        return toolbarStack
    }

    /// Puts the chosen buttons into the toolbar. Called again when the user changes them.
    func fillToolbar() {
        for view in toolbarStack.arrangedSubviews {
            toolbarStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for id in Settings.toolbar ?? Self.toolbarDefault {
            guard let entry = Self.toolbarCatalog.first(where: { $0.id == id }) else {
                let gap = NSView()
                gap.widthAnchor.constraint(equalToConstant: 8).isActive = true
                toolbarStack.addArrangedSubview(gap)
                continue
            }
            let image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: entry.tip)
            let button = image.map { NSButton(image: $0, target: self, action: entry.action) }
                ?? NSButton(title: entry.tip, target: self, action: entry.action)
            button.bezelStyle = .texturedRounded
            button.isBordered = false
            button.toolTip = entry.tip
            button.refusesFirstResponder = true
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            toolbarStack.addArrangedSubview(button)
        }
        toolbarStack.addArrangedSubview(NSView())
    }

    private func commandLine() -> NSView {
        promptLabel.font = Theme.font
        promptLabel.lineBreakMode = .byTruncatingHead
        promptLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        promptLabel.setContentHuggingPriority(.required, for: .horizontal)
        commandField.font = Theme.textFont
        commandField.delegate = self
        commandField.focusRingType = .none
        commandField.placeholderString = "Command line"
        commandField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [promptLabel, commandField])
        row.orientation = .horizontal
        row.spacing = 4
        row.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        promptLabel.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.5).isActive = true
        return row
    }

    private func functionBar() -> NSView {
        let keys: [(String, Selector)] = [
            ("F3 / ⌘3 View", #selector(viewFile)), ("F4 / ⌘4 Edit", #selector(editFile)), ("F5 / ⌘5 Copy", #selector(copyFiles)),
            ("F6 / ⌘6 Move", #selector(moveFiles)), ("F7 / ⌘7 New Folder", #selector(newFolder)),
            ("F8 / ⌘8 Delete", #selector(deleteFiles)), ("⌘Q Quit", #selector(quit)),
        ]
        let buttons = keys.map { title, action -> NSButton in
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .smallSquare
            button.font = Theme.font
            button.refusesFirstResponder = true
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            return button
        }
        let bar = NSStackView(views: buttons)
        bar.orientation = .horizontal
        bar.distribution = .fillEqually
        bar.spacing = 1
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 2, right: 2)
        return bar
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Panel delegate

    func panelDidBecomeActive(_ panel: PanelViewController) {
        guard panel !== active else { return }
        if quickView { endQuickView() }
        active.setActive(false)
        active = panel
        active.setActive(true)
        Settings.activeSide = panel.side
        updatePrompt()
        reloadQuickLook()
    }

    func panelDidChangeDirectory(_ panel: PanelViewController) {
        updatePrompt()
    }

    func panelCursorDidChange(_ panel: PanelViewController) {
        guard panel === active else { return }
        if quickView { updateQuickView() }
        reloadQuickLook()
    }

    func panelRequestsSwitch(_ panel: PanelViewController) {
        other.focus()
    }

    func panel(_ panel: PanelViewController, typed text: String) {
        commandField.stringValue += text
        focusCommandLine()
    }

    func panelPressedEscape(_ panel: PanelViewController) {
        commandField.stringValue = ""
    }

    func panelInsertNameIntoCommandLine(_ panel: PanelViewController) {
        guard let item = panel.cursorItem, !item.isParent else { return }
        let name = item.name.contains(" ") ? "\"\(item.name)\"" : item.name
        commandField.stringValue += name + " "
        focusCommandLine()
    }

    func panel(_ panel: PanelViewController, droppedURLs urls: [URL], move: Bool) {
        guard ready else { return }
        let target = panel.currentURL
        let sources = urls.filter { $0.deletingLastPathComponent().standardizedFileURL.path != target.path }
        guard !sources.isEmpty else { return NSSound.beep() }
        let verb = move ? "Move" : "Copy"
        let what = sources.count == 1 ? "“\(sources[0].lastPathComponent)”" : "\(sources.count) items"
        guard Dialogs.confirm(title: "\(verb) \(what) here?", message: target.path, okTitle: verb) else { return }
        let items = sources.compactMap { DirectoryLister.item(atPath: $0.path) }
        send(move ? .move : .copy, items: items, from: .local(sources[0].deletingLastPathComponent()), to: target,
             intoFolder: true)
    }

    func panel(_ panel: PanelViewController, openVirtual item: FileItem) {
        withLocalCopy(of: item, in: panel) { NSWorkspace.shared.open($0) }
    }

    func panel(_ panel: PanelViewController, openInOtherPanel url: URL) {
        (panel === left ? right : left).navigate(to: url)
    }

    func panelRequestsMaskDialog(_ panel: PanelViewController, select: Bool) {
        guard ready else { return }
        let title = select ? "Mark files that match:" : "Unmark files that match:"
        guard let mask = Dialogs.prompt(title: title, message: "For example *.txt;*.md, or * | *.bak to leave some out.",
                                        value: "*.*", okTitle: select ? "Mark" : "Unmark") else { return }
        panel.mark(matching: mask, select: select)
    }

    func panelRequestsHotlist(_ panel: PanelViewController) {
        showHotlist()
    }

    func panelRequestsMatch(_ panel: PanelViewController) {
        panel.navigate(to: (panel === left ? right : left).currentURL)
        panel.focus()
    }

    func panelRequestsDelete(_ panel: PanelViewController) {
        deleteFiles()
    }

    func panelContextMenu(_ panel: PanelViewController) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if let item = panel.cursorItem, !item.isParent {
            add("Open", #selector(openItem))
            add("View", #selector(viewFile))
            add("Edit", #selector(editFile))
            add("Quick Look", #selector(toggleQuickLook))
            menu.addItem(.separator())
            add("Copy…", #selector(copyFiles))
            add("Move…", #selector(moveFiles))
            add("Rename…", #selector(renameFile))
            add("Move to Trash", #selector(deleteFiles))
            menu.addItem(.separator())
            add("Pack…", #selector(packFiles))
            if Archiver.isArchive(item.url) { add("Unpack…", #selector(unpackFiles)) }
            menu.addItem(.separator())
            add("Compare by Content…", #selector(compareFiles))
            add("Copy Path", #selector(copyPath))
            add("Reveal in Finder", #selector(revealInFinder))
            add("Properties", #selector(showProperties))
            menu.addItem(.separator())
        }
        add("New Folder…", #selector(newFolder))
        add("New Text File…", #selector(newFile))
        add("Open Terminal Here", #selector(openTerminal))
        return menu
    }

    // MARK: - Command line

    private func updatePrompt() {
        promptLabel.stringValue = active.currentURL.path + ">"
    }

    private func focusCommandLine() {
        window?.makeFirstResponder(commandField)
        let length = (commandField.stringValue as NSString).length
        commandField.currentEditor()?.selectedRange = NSRange(location: length, length: 0)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let line = commandField.stringValue
            commandField.stringValue = ""
            active.focus()
            execute(line)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            commandField.stringValue = ""
            active.focus()
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            active.focus()
            return true
        case #selector(NSResponder.moveUp(_:)):
            active.focus()
            active.selectRow(active.tableView.selectedRow - 1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            active.focus()
            active.selectRow(active.tableView.selectedRow + 1)
            return true
        default:
            return false
        }
    }

    func execute(_ line: String) {
        let command = line.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty else { return }
        if command == "cd" {
            active.goHome()
        } else if command.hasPrefix("cd ") {
            var path = String(command.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if path.count >= 2, let first = path.first, first == "\"" || first == "'", path.last == first {
                path = String(path.dropFirst().dropLast())
            }
            active.navigate(to: expandPath(path, relativeTo: active.currentURL))
        } else {
            runInTerminal(command, directory: active.workingDirectory)
        }
    }

    /// Runs a command in a new window of the terminal app, in `directory`, and leaves a shell open afterwards.
    ///
    /// The command goes into a short `.command` script that the terminal app opens. This needs no permission to
    /// control other apps, and it uses whichever app is set to open `.command` files (Terminal unless changed).
    // MARK: Administrator

    /// True when the app runs as root, after "Restart as Administrator".
    static var isAdministrator: Bool { geteuid() == 0 }

    /// Starts the app again as root, after macOS has asked for an administrator's password, and quits this one.
    @objc func restartAsAdministrator() {
        guard !Self.isAdministrator else {
            return Dialogs.info("McCommander already runs as administrator", "Quit and open it again to go back to your own account.")
        }
        guard let executable = Bundle.main.executablePath else { return }
        guard Dialogs.confirm(
            title: "Restart McCommander as administrator?",
            message: "macOS asks for an administrator's password. McCommander then runs as root: it can read, change "
                + "and delete every file on this Mac, system files included, and so can the commands and plugins you "
                + "start from it.\n\nIt uses root's own settings, so your hotlist and SSH keys are "
                + "not there. Quit it when you are done.",
            okTitle: "Restart", destructive: true) else { return }
        func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var command = "HOME=/var/root"
        for panel in [left, right] {
            let path = panel.currentURL.path
            let local = !Location.isRemote(path)
            command += " MCCOMMANDER_START_\(panel.side.uppercased())=" + quote(local ? path : "/")
        }
        command += " " + quote(executable) + " > /dev/null 2>&1 &"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // The command is passed as an argument, so nothing in it is read as AppleScript.
        process.arguments = ["-e", "on run argv", "-e",
                             "do shell script (item 1 of argv) with prompt \"McCommander wants to run as administrator.\" with administrator privileges",
                             "-e", "end run", "--", command]
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { finished in
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                if finished.terminationStatus == 0 {
                    NSApp.terminate(nil)
                } else if !message.contains("-128") {   // -128: the password dialog was cancelled
                    Dialogs.error("McCommander could not be started as administrator", message)
                }
            }
        }
        do { try process.run() } catch { Dialogs.error("McCommander could not be started as administrator", error.localizedDescription) }
    }

    private func runInTerminal(_ command: String, directory: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("McCommander", isDirectory: true)
        let script = folder.appendingPathComponent("run-\(UUID().uuidString).command")
        let quotedDirectory = "'" + directory.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let text = """
            #!/bin/zsh -l
            rm -f -- "$0"
            cd -- \(quotedDirectory) || exit 1
            \(command)
            exec "${SHELL:-/bin/zsh}" -l

            """
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            return Dialogs.error("Cannot start the command", error.localizedDescription)
        }
        if !NSWorkspace.shared.open(script) {
            try? FileManager.default.removeItem(at: script)
            Dialogs.error("Cannot open a terminal window", "No app is set to open “.command” files.")
        }
    }

    // MARK: - Running operations

    /// False while an operation runs or a dialog is open.
    private var ready: Bool {
        !busy && window?.attachedSheet == nil && NSApp.modalWindow == nil
    }

    /// Runs `work` on a background queue. The sheet appears only when the work takes longer than a moment.
    private func perform<T>(_ sheet: ProgressSheet, work: @escaping () -> T, done: @escaping (T) -> Void) {
        guard let window else { return }
        busy = true
        var finished = false
        var shown = false
        var detached = false
        if sheet.onBackground != nil {
            let register = sheet.onBackground
            // The work goes on; the window is free again for other commands.
            sheet.onBackground = {
                guard !finished, !detached else { return }
                detached = true
                if shown { window.endSheet(sheet.panel) }
                self.busy = false
                register?()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard !finished, !detached else { return }
            shown = true
            window.beginSheet(sheet.panel)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = work()
            DispatchQueue.main.async {
                finished = true
                if !detached {
                    if shown { window.endSheet(sheet.panel) }
                    self.busy = false
                }
                done(result)
                self.left.reload()
                self.right.reload()
                if window.firstResponder === window { self.active.focus() }
            }
        }
    }

    private func run(_ operation: FileOperation, title: String, background: Bool = false,
                     then: ((FileOperation.Outcome) -> Void)? = nil) {
        let sheet = ProgressSheet(title: title)
        sheet.onCancel = { operation.cancel() }
        var job: TransferCenter.Job?
        if background {
            sheet.onBackground = {
                let new = TransferCenter.Job(title: title, operation: operation)
                job = new
                TransferCenter.shared.add(new)
            }
        }
        operation.onProgress = { progress in
            DispatchQueue.main.async {
                sheet.update(progress)
                if let job { TransferCenter.shared.update(job, progress) }
            }
        }
        operation.onConflict = { source, target in
            DispatchQueue.main.sync { Dialogs.conflict(source: source, target: target) }
        }
        perform(sheet, work: { operation.run() }, done: { outcome in
            if let job { TransferCenter.shared.finish(job, outcome) } else { self.active.setMarks([]) }
            self.report(outcome.failures)
            then?(outcome)
        })
    }

    private func runTool(title: String, detail: String, clearMarks: Bool = true, work: @escaping () throws -> Void,
                         then: (() -> Void)? = nil) {
        let sheet = ProgressSheet(title: title, cancellable: false)
        sheet.setDetail(detail)
        perform(sheet, work: { Result { try work() } }, done: { result in
            if case .failure(let error) = result {
                Dialogs.error("\(title) did not finish", error.localizedDescription)
            } else {
                if clearMarks { self.active.setMarks([]) }
                then?()
            }
        })
    }

    // MARK: - Archives and servers

    private static func newStage() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("McCommander/stage-\(UUID().uuidString)", isDirectory: true)
    }

    /// Brings entries of an archive or server folder into `stage`. Blocks, so call it off the main thread.
    private static func fetch(_ items: [FileItem], from location: Location, to stage: URL) throws -> [URL] {
        let names = items.map(\.name)
        switch location {
        case .local(let url):
            return names.map { url.appendingPathComponent($0) }
        case .archive(let file, let inner):
            return try ArchiveIndex.load(file).extract(names.map { inner.isEmpty ? $0 : inner + "/" + $0 },
                                                       from: file, to: stage)
        case .remote(let host, let path):
            return try host.download(items.map { (SFTP.join(path, $0.name), $0.isDirectory && !$0.isSymlink) }, to: stage)
        }
    }

    /// True when the panel shows a folder on this Mac. Otherwise says why the command does not apply.
    private func requireLocal(_ panel: PanelViewController, _ what: String) -> Bool {
        switch panel.location {
        case .local:
            return true
        case .archive:
            Dialogs.info("\(what) is not possible inside an archive",
                         "Copy files out with F5, change them, and copy them back in. F8 deletes entries.")
        case .remote:
            Dialogs.info("\(what) is not possible here", "This command works only in folders on this Mac.")
        }
        return false
    }

    /// Hands `then` a file on disk: the file itself, or a temporary copy taken from the archive or the server.
    private func withLocalCopy(of item: FileItem, in panel: PanelViewController, then: @escaping (URL) -> Void) {
        let location = panel.location
        if location.isLocal { return then(item.url) }
        guard ready else { return }
        let stage = Self.newStage()
        var fetched: [URL] = []
        runTool(title: "Getting “\(item.name)”", detail: item.url.path, clearMarks: false, work: {
            fetched = try Self.fetch([item], from: location, to: stage)
        }, then: {
            if let url = fetched.first { then(url) }
        })
    }

    /// The same for an item that is not in a panel. `then` also learns whether the file is a temporary copy.
    private func withLocalCopy(of item: FileItem, then: @escaping (URL, Bool) -> Void) {
        let location = Location.resolve(directory: item.url.deletingLastPathComponent())
        if location.isLocal { return then(item.url, false) }
        let stage = Self.newStage()
        var fetched: [URL] = []
        runTool(title: "Getting “\(item.name)”", detail: item.url.path, clearMarks: false, work: {
            fetched = try Self.fetch([item], from: location, to: stage)
        }, then: {
            if let url = fetched.first { then(url, true) }
        })
    }

    /// Opens the viewer that suits the size of the file.
    static func showViewer(_ url: URL) {
        let size = DirectoryLister.item(atPath: url.path)?.size ?? 0
        let picture = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
        // A file too large to load whole is shown by the viewer that reads only what is on screen.
        if size > Int64(ViewerWindowController.textLimit), !picture, let large = try? LargeViewerWindowController(url: url) {
            return WindowKeeper.show(large)
        }
        WindowKeeper.show(ViewerWindowController(url: url))
    }

    // MARK: - Tools

    @objc func multiRename() {
        guard ready, requireLocal(active, "Renaming many files") else { return }
        let items = active.operationItems()
        guard !items.isEmpty else { return NSSound.beep() }
        WindowKeeper.show(MultiRenameWindowController(items: items) { [weak self] in
            self?.active.setMarks([])
            self?.refresh()
        })
    }

    @objc func showFolderTree() {
        guard ready else { return }
        active.toggleTree()
    }

    @objc func toggleBranchView() {
        guard ready else { return }
        if !active.isBranchView, !requireLocal(active, "Branch view") { return }
        active.toggleBranchView()
    }

    @objc func showTransfers() { TransferCenter.shared.showWindow(nil) }

    @objc func customise() {
        openCustomise(page: "shortcuts")
    }

    @objc func customiseAppearance() { openCustomise(page: "appearance") }

    private func openCustomise(page: String) {
        WindowKeeper.show(CustomiseWindowController(catalog: Self.toolbarCatalog, defaultLayout: Self.toolbarDefault, page: page) { [weak self] in
            self?.fillToolbar()
        })
    }

    @objc func viewFull() { active.setViewMode(.full) }
    @objc func viewBrief() { active.setViewMode(.brief) }
    @objc func viewThumbnails() { active.setViewMode(.thumbnails) }

    @objc func chooseColumns() {
        guard ready else { return }
        active.setViewMode(.full)
        active.showColumnMenu()
    }

    private func algorithmPopup(selected: Checksum.Algorithm = .sha256) -> NSPopUpButton {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: Checksum.Algorithm.allCases.map(\.title))
        popup.selectItem(at: Checksum.Algorithm.allCases.firstIndex(of: selected) ?? 0)
        return popup
    }

    @objc func createChecksums() {
        guard ready, requireLocal(active, "Making checksums") else { return }
        let items = active.operationItems()
        guard !items.isEmpty else { return NSSound.beep() }
        let popup = algorithmPopup()
        guard let answer = Dialogs.prompt(
            title: "Create a checksum file for \(describe(items)):",
            message: "Give the name without extension. The extension follows from the kind of checksum. "
                + "Folders are included with everything in them.",
            value: items.count == 1 ? items[0].name : "checksums", okTitle: "Create", extra: popup) else { return }
        let algorithm = Checksum.Algorithm.allCases[max(popup.indexOfSelectedItem, 0)]
        let name = answer.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { return Dialogs.error("“\(answer)” cannot be used as a file name") }
        let panel = active
        let target = panel.currentURL.appendingPathComponent(name + "." + algorithm.rawValue)
        if FileManager.default.fileExists(atPath: target.path),
           !Dialogs.confirm(title: "“\(target.lastPathComponent)” already exists", message: "It is replaced.",
                            okTitle: "Replace", destructive: true) { return }
        var failed: [String] = []
        runTool(title: "Making \(algorithm.title) checksums", detail: describe(items), work: {
            var lines: [Checksum.Line] = []
            for file in Checksum.files(of: items) where file.url.path != target.path {
                if let hash = try? Checksum.hash(of: file.url, with: algorithm) {
                    lines.append(Checksum.Line(hash: hash, path: file.path))
                } else {
                    failed.append(file.path)
                }
            }
            try Data(Checksum.text(lines).utf8).write(to: target, options: .atomic)
        }, then: {
            panel.navigate(to: panel.currentURL, select: target.lastPathComponent)
            if !failed.isEmpty {
                Dialogs.error("\(failed.count) file(s) could not be read and are not in the checksum file",
                              failed.prefix(12).joined(separator: "\n"))
            }
        })
    }

    @objc func verifyChecksums() {
        guard ready, requireLocal(active, "Verifying checksums") else { return }
        guard let item = active.cursorItem, !item.isParent, !item.isDirectory else {
            return Dialogs.info("Put the cursor on a checksum file", "For example a file that ends in .sha256, .sha1, .md5 or .sha512.")
        }
        var algorithm = Checksum.Algorithm(fileName: item.name)
        if algorithm == nil {
            let popup = algorithmPopup()
            let alert = NSAlert()
            alert.messageText = "Which kind of checksum does “\(item.name)” hold?"
            alert.informativeText = "The name does not say."
            alert.accessoryView = popup
            popup.sizeToFit()
            alert.addButton(withTitle: "Verify")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            algorithm = Checksum.Algorithm.allCases[max(popup.indexOfSelectedItem, 0)]
        }
        guard let algorithm else { return }
        var results: [(line: Checksum.Line, verdict: Checksum.Verdict)] = []
        runTool(title: "Verifying \(algorithm.title) checksums", detail: item.name, clearMarks: false, work: {
            results = try Checksum.verify(item.url, algorithm: algorithm)
        }, then: {
            let bad = results.filter { $0.verdict == .different }
            let missing = results.filter { $0.verdict == .missing }
            if results.isEmpty {
                return Dialogs.info("“\(item.name)” holds no checksums", "The lines of a checksum file read: checksum, two spaces, file name.")
            }
            if bad.isEmpty && missing.isEmpty {
                return Dialogs.info("All \(results.count) file(s) are intact", "Every \(algorithm.title) checksum in “\(item.name)” matches.")
            }
            var text = "\(results.count) files checked: \(results.count - bad.count - missing.count) intact, "
                + "\(bad.count) changed, \(missing.count) missing or unreadable.\n\n"
            text += bad.map { "CHANGED   " + $0.line.path + "\n" }.joined()
            text += missing.map { "MISSING   " + $0.line.path + "\n" }.joined()
            WindowKeeper.show(ReportWindowController(title: item.name + " — Verify", text: text))
        })
    }

    /// Copies or moves `items` of the folder `from` to `target`, whatever kind of place each side is.
    private func send(_ kind: FileOperation.Kind, items: [FileItem], from: Location, to target: URL, intoFolder: Bool,
                      then: (() -> Void)? = nil) {
        let verb = kind == .copy ? "Copying" : "Moving"
        let what = describe(items)
        let names = items.map(\.name)
        let to = Location.resolve(directory: intoFolder ? target : target.deletingLastPathComponent())
        switch (from, to) {
        case (.local, .archive(let file, let inner)) where Archiver.isWritable(file) && intoFolder:
            let sources = items.map(\.url)
            runTool(title: "Adding \(what) to \(file.lastPathComponent)", detail: target.path, work: {
                try Archiver.add(sources, to: file, inner: inner)
            }, then: {
                guard kind == .move else { then?(); return }
                self.run(FileOperation(kind: .delete, sources: sources), title: "Removing the packed files") { _ in then?() }
            })

        case (_, .archive):
            Dialogs.info("Files cannot be added to this archive here",
                         "Files on this Mac can be copied into zip, jar, tar, tgz, tar.bz2, tar.xz, 7z and cpio archives. "
                             + "Others, such as rar and iso, can only be read.")

        case (.local, .local):
            let operation = FileOperation(kind: kind, sources: items.map(\.url), destination: target,
                                          destinationIsDirectory: intoFolder)
            run(operation, title: "\(verb) \(what)", background: true) { _ in then?() }

        case (.archive, .local) where kind == .move:
            Dialogs.info("Files cannot be moved out of an archive", "Copy them out with F5, then delete them in the archive with F8.")

        case (.archive, .local), (.remote, .local):
            // The files come into a temporary folder first, then move to the target with the usual overwrite questions.
            let stage = Self.newStage()
            var staged: [URL] = []
            runTool(title: "Getting \(what)", detail: target.path, clearMarks: false, work: {
                staged = try Self.fetch(items, from: from, to: stage)
            }, then: {
                let operation = FileOperation(kind: .move, sources: staged, destination: target,
                                              destinationIsDirectory: intoFolder)
                self.run(operation, title: "\(verb) \(what)") { outcome in
                    // A file that was skipped is still in the temporary folder, and stays on the server.
                    var arrived: [(path: String, isDirectory: Bool)] = []
                    if kind == .move, case .remote(_, let path) = from, !outcome.cancelled {
                        for (item, copy) in zip(items, staged) where !FileManager.default.fileExists(atPath: copy.path) {
                            arrived.append((SFTP.join(path, item.name), item.isDirectory && !item.isSymlink))
                        }
                    }
                    try? FileManager.default.removeItem(at: stage)
                    if case .remote(let host, _) = from, !arrived.isEmpty {
                        self.runTool(title: "Removing \(what) from \(host.label)", detail: "", work: {
                            try host.delete(arrived)
                        }, then: then)
                    } else {
                        then?()
                    }
                }
            })

        case (.local, .remote(let host, let path)):
            if !intoFolder && items[0].isDirectory {
                return Dialogs.info("Give a folder on the server", "End the target with / to upload the folder into it.")
            }
            let sources = items.map(\.url)
            let newNames = intoFolder ? names : [target.lastPathComponent]
            var existing = Set<String>()
            runTool(title: "Checking \(host.label)", detail: path, clearMarks: false, work: {
                existing = Set(try host.list(path, showHidden: true).map(\.name))
            }, then: {
                let clash = newNames.filter(existing.contains)
                if !clash.isEmpty {
                    let list = clash.prefix(8).joined(separator: "\n") + (clash.count > 8 ? "\n…" : "")
                    guard Dialogs.confirm(title: "\(clash.count) item(s) already exist on the server",
                                          message: list + "\n\nFiles with the same name are replaced. A server has no trash.",
                                          okTitle: "Replace", destructive: true) else { return }
                }
                self.runTool(title: "Uploading \(what) to \(host.label)", detail: path, work: {
                    if intoFolder {
                        try host.upload(sources, to: path)
                    } else {
                        try host.upload(sources[0], as: SFTP.join(path, newNames[0]))
                    }
                }, then: {
                    guard kind == .move else { then?(); return }
                    self.run(FileOperation(kind: .delete, sources: sources), title: "Removing the uploaded files") { _ in then?() }
                })
            })

        case (.remote(let host, let path), .remote(let otherHost, let otherPath)) where kind == .move && host == otherHost:
            if !intoFolder && items.count != 1 { return NSSound.beep() }
            runTool(title: "\(verb) \(what)", detail: otherPath, work: {
                for name in names {
                    try host.rename(SFTP.join(path, name),
                                    to: SFTP.join(otherPath, intoFolder ? name : target.lastPathComponent))
                }
            }, then: then)

        default:
            Dialogs.info("This copy needs a stop on this Mac",
                         "Copy the files to a folder on this Mac first, then from there to the server.")
        }
    }

    private func uploadEdited(_ file: URL, to host: RemoteStore, path: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try host.upload(file, as: path) }
            DispatchQueue.main.async {
                if case .failure(let error) = result {
                    Dialogs.error("“\(file.lastPathComponent)” was not sent back to \(host.label)",
                                  error.localizedDescription + "\n\nThe editor still has your text. Save again to retry.")
                } else {
                    self.refresh()
                }
            }
        }
    }

    @objc func connectToServer() {
        guard ready else { return }
        let alert = NSAlert()
        alert.messageText = "Connect to a server:"
        alert.informativeText = "Write user@host or user@host:port, or a host name from ~/.ssh/config. "
            + "Add a folder to start there: user@host/var/www. Servers you connected to before are in the list.\n\n"
            + "SFTP uses your SSH keys and the SSH agent as in the terminal. FTPS is FTP with encryption; plain FTP sends "
            + "the password and the files unencrypted, and without a user name it signs in as a guest. "
            + "Passwords are asked for when they are needed and are not stored."
        let kinds = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 84, height: 26))
        kinds.addItems(withTitles: ["SFTP", "FTPS", "FTP"])
        kinds.setAccessibilityLabel("Kind of server")
        let schemes = ["sftp://", "ftps://", "ftp://"]
        kinds.selectItem(at: schemes.firstIndex { Settings.lastServer.hasPrefix($0) } ?? 0)
        let combo = NSComboBox(frame: NSRect(x: 90, y: 0, width: 370, height: 26))
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 26))
        box.addSubview(kinds)
        box.addSubview(combo)
        combo.addItems(withObjectValues: Settings.servers)
        // The kind of the last server is shown in the list, so it is not repeated in the address.
        combo.stringValue = schemes.first { Settings.lastServer.hasPrefix($0) }
            .map { String(Settings.lastServer.dropFirst($0.count)) } ?? Settings.lastServer
        combo.completes = true
        alert.accessoryView = box
        alert.window.initialFirstResponder = combo
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Forget This Server")
        let choice = alert.runModal()
        let answer = combo.stringValue
        if choice == .alertThirdButtonReturn {
            var address = answer.trimmingCharacters(in: .whitespaces)
            let kind = schemes[max(kinds.indexOfSelectedItem, 0)]
            // SFTP servers are saved without a kind.
            if !schemes.contains(where: address.hasPrefix), kind != "sftp://" { address = kind + address }
            Settings.servers.removeAll { $0 == address }
            if Settings.lastServer == address { Settings.lastServer = Settings.servers.first ?? "" }
            return
        }
        guard choice == .alertFirstButtonReturn else { return }
        var text = answer.trimmingCharacters(in: .whitespaces)
        // A kind written in the address counts more than the one chosen in the list.
        var scheme = schemes[max(kinds.indexOfSelectedItem, 0)]
        if let written = schemes.first(where: { text.lowercased().hasPrefix($0) }) {
            scheme = written
            text.removeFirst(written.count)
        }
        let parts = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let store: RemoteStore? = parts.first.flatMap { first in
            scheme == "sftp://" ? RemoteHost(spec: String(first)).map(RemoteStore.sftp)
                : FTPHost(spec: String(first), secure: scheme == "ftps://").map(RemoteStore.ftp)
        }
        guard let store else {
            return Dialogs.error("“\(answer)” is not a server address", "Write it as user@host or user@host:port.")
        }
        if scheme != "sftp://" { text = scheme + text }
        Settings.lastServer = text
        var folder = parts.count > 1 ? "/" + parts[1] : ""
        let panel = active
        runTool(title: "Connecting to \(store.label)", detail: "Waiting for the server…", clearMarks: false, work: {
            var home = "/"
            switch store {
            case .sftp(let host):
                try SFTP.connect(host)
                if folder.isEmpty { home = try SFTP.home(host) }
            case .ftp(let host):
                home = try FTP.connect(host)
            case .plugin:
                break
            }
            if folder.isEmpty { folder = home }
        }, then: {
            Settings.servers = [text] + Settings.servers.filter { $0 != text }
            panel.navigate(to: store.url(folder))
        })
    }

    @objc func disconnectServers() {
        guard ready else { return }
        for panel in [left, right] {
            if case .remote = panel.location { panel.goHome() }
        }
        runTool(title: "Disconnecting", detail: "", clearMarks: false, work: {
            SFTP.disconnectAll()
            FTP.disconnectAll()
        })
    }

    // MARK: - Plugins

    @objc func showPlugins() {
        guard ready else { return }
        let menu = NSMenu()
        let plugins = PluginManager.all()
        func add(_ title: String, _ action: Selector, _ plugin: Plugin? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = plugin?.id
            item.toolTip = plugin?.summary
        }
        if plugins.isEmpty { menu.addItem(withTitle: "No plugins are installed", action: nil, keyEquivalent: "") }
        for plugin in plugins { add("Open \(plugin.name)", #selector(pluginPicked(_:)), plugin) }
        // One entry per service a plugin can connect to, for example "Connect Google Drive…".
        for plugin in plugins where !plugin.connections.isEmpty {
            menu.addItem(.separator())
            for (index, connection) in plugin.connections.enumerated() {
                add("Connect \(connection.title)…", #selector(pluginConnect(_:)), plugin)
                menu.items.last?.tag = index
            }
        }
        menu.addItem(.separator())
        for plugin in plugins where plugin.setup != nil {
            add("\(plugin.name): Other Services and Accounts…", #selector(pluginSetup(_:)), plugin)
        }
        for plugin in plugins where plugin.settings != nil {
            add("Settings of \(plugin.name)…", #selector(pluginSettings(_:)), plugin)
        }
        menu.addItem(.separator())
        add("Open Plugins Folder", #selector(openPluginsFolder))
        active.popUp(menu)
    }

    private func plugin(_ sender: NSMenuItem) -> Plugin? {
        (sender.representedObject as? String).flatMap(PluginManager.find)
    }

    @objc private func pluginPicked(_ sender: NSMenuItem) {
        if let plugin = plugin(sender) { active.navigate(to: plugin.url("/")) }
    }

    /// Asks for a short name and runs the plugin's command that adds the account, in a terminal window.
    /// The sign-in itself happens in the browser, which the command opens.
    @objc private func pluginConnect(_ sender: NSMenuItem) {
        guard let plugin = plugin(sender), plugin.connections.indices.contains(sender.tag) else { return }
        let connection = plugin.connections[sender.tag]
        let suggestion = connection.title.lowercased().filter { $0.isLetter || $0.isNumber }
        guard let answer = Dialogs.prompt(
            title: "Connect \(connection.title)",
            message: "Give this account a short name. It becomes a folder under \(plugin.name).\n\n"
                + "A terminal window opens and your browser asks you to sign in. When the terminal says it is done, "
                + "open Plugins › Open \(plugin.name).",
            value: suggestion, okTitle: "Connect") else { return }
        let name = answer.trimmingCharacters(in: .whitespaces)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !name.isEmpty, !name.hasPrefix("-"), name.unicodeScalars.allSatisfy(allowed.contains) else {
            return Dialogs.error("“\(answer)” cannot be used as a name", "Use letters, digits, - and _ only.")
        }
        let command = connection.command.replacingOccurrences(of: "{name}", with: name)
        runInTerminal(command + " && echo && echo 'Connected. In McCommander open Plugins, then \(plugin.name.replacingOccurrences(of: "'", with: "")).'",
                      directory: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Runs the plugin's own set-up command in a terminal window, for example to sign in to an account.
    @objc private func pluginSetup(_ sender: NSMenuItem) {
        guard let plugin = plugin(sender), let command = plugin.setup else { return }
        runInTerminal(command, directory: FileManager.default.homeDirectoryForCurrentUser)
    }

    @objc private func pluginSettings(_ sender: NSMenuItem) {
        guard let plugin = plugin(sender), let file = plugin.settings else { return }
        if !FileManager.default.fileExists(atPath: file.path) {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try plugin.settingsTemplate.write(to: file, atomically: true, encoding: .utf8)
            } catch {
                return Dialogs.error("Cannot create the settings file", error.localizedDescription)
            }
        }
        edit(file)
    }

    @objc private func openPluginsFolder() {
        let folder = Settings.userPluginsFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        active.navigate(to: folder)
    }

    // MARK: - Compare and synchronise

    /// Compares two files or two folders, and always compares something:
    /// 1. two marked items of the active panel;
    /// 2. the item under the cursor (or the single marked one) against the other panel's marked item, its item
    ///    with the same name, or the item under its cursor when that is the same kind;
    /// 3. otherwise the folders of the two panels as a whole.
    @objc func compareFiles() {
        guard ready else { return }
        typealias Pick = (item: FileItem, panel: PanelViewController)
        func marked(_ panel: PanelViewController) -> [FileItem] { panel.items.filter { panel.marked.contains($0.name) } }
        let mine = marked(active)
        var pair: (Pick, Pick)?
        if mine.count == 2 {
            pair = ((mine[0], active), (mine[1], active))
        } else if let first = mine.count == 1 ? mine[0] : active.cursorItem, !first.isParent {
            func fits(_ item: FileItem) -> Bool {
                !item.isParent && item.url != first.url && item.isBrowsable == first.isBrowsable
            }
            let theirs = marked(other)
            let chosen = theirs.count == 1 && fits(theirs[0]) ? theirs[0] : nil
            let twin = other.items.first { $0.name == first.name && fits($0) }
            let cursor = other.cursorItem.flatMap { fits($0) ? $0 : nil }
            if let second = chosen ?? twin ?? cursor {
                pair = active === left ? ((first, active), (second, other)) : ((second, other), (first, active))
            }
        }
        guard let (a, b) = pair, a.item.isBrowsable == b.item.isBrowsable else { return synchroniseFolders() }
        if a.item.isBrowsable {
            return showFolderComparison(a.item.url, b.item.url)
        }
        // A file in an archive, on a server or in a plugin is compared as a temporary copy.
        withLocalCopy(of: a.item, in: a.panel) { leftFile in
            self.withLocalCopy(of: b.item, in: b.panel) { rightFile in
                self.showComparison(leftFile, rightFile, labels: [a.item.url.path, b.item.url.path],
                                    readOnly: [!a.panel.location.isLocal, !b.panel.location.isLocal])
            }
        }
    }

    private func showComparison(_ first: URL, _ second: URL, labels: [String], readOnly: [Bool]) {
        if EditorWindowController.canEdit(first) && EditorWindowController.canEdit(second) {
            return WindowKeeper.show(CompareWindowController(left: first, right: second, labels: labels, readOnly: readOnly))
        }
        // Not text, or too large to show line by line: compare the bytes.
        var answer: Result<Int64?, Error> = .success(nil)
        runTool(title: "Comparing", detail: first.lastPathComponent, clearMarks: false, work: {
            answer = Result { try FileCompare.firstDifference(first, second) }
        }, then: {
            let names = labels.joined(separator: "\n")
            switch answer {
            case .success(nil): Dialogs.info("The two files are the same", names)
            case .success(let position?):
                Dialogs.info("The two files differ", names + "\n\nThe first difference is at byte \(position.formatted()).")
            case .failure(let error): Dialogs.error("Cannot compare the files", error.localizedDescription)
            }
        })
    }

    @objc func synchroniseFolders() {
        guard ready else { return }
        if left.currentURL == right.currentURL {
            return Dialogs.info("Both panels show the same folder", "Open a different folder in one of the panels.")
        }
        showFolderComparison(left.currentURL, right.currentURL)
    }

    private func showFolderComparison(_ first: URL, _ second: URL) {
        let controller = SyncWindowController(left: first, right: second) { [weak self] in self?.refresh() }
        // A double click on a file there opens the file comparison.
        controller.compareFiles = { [weak self] a, b in
            guard let self else { return }
            self.withLocalCopy(of: a) { leftFile, leftCopy in
                self.withLocalCopy(of: b) { rightFile, rightCopy in
                    self.showComparison(leftFile, rightFile, labels: [a.url.path, b.url.path], readOnly: [leftCopy, rightCopy])
                }
            }
        }
        controller.viewFile = { [weak self] item in
            self?.withLocalCopy(of: item) { file, _ in Self.showViewer(file) }
        }
        WindowKeeper.show(controller)
    }

    /// False when files on the disk of `url` cannot be moved to the Trash.
    private static func hasTrash(for url: URL) -> Bool {
        (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)) != nil
    }

    private func report(_ failures: [FileOperation.Failure]) {
        guard !failures.isEmpty else { return }
        var lines = failures.prefix(5).map { "\($0.path)\n    \($0.message)" }
        if failures.count > 5 { lines.append("… and \(failures.count - 5) more") }
        Dialogs.error(failures.count == 1 ? "One item was not processed" : "\(failures.count) items were not processed",
                      lines.joined(separator: "\n"))
    }

    private func describe(_ items: [FileItem]) -> String {
        items.count == 1 ? "“\(items[0].name)”" : "\(items.count) items"
    }

    // MARK: - File commands

    @objc func openItem() { active.openCursor() }

    @objc func viewFile() {
        guard ready else { return }
        guard let item = active.cursorItem, !item.isParent else { return NSSound.beep() }
        if item.isBrowsable {
            active.openCursor()
        } else {
            withLocalCopy(of: item, in: active) { Self.showViewer($0) }
        }
    }

    @objc func editFile() {
        guard ready else { return }
        guard let item = active.cursorItem, !item.isBrowsable, !item.isParent else { return NSSound.beep() }
        switch active.location {
        case .local:
            edit(item.url)
        case .archive:
            Dialogs.info("A file inside an archive cannot be edited in place",
                         "Copy it out with F5, edit it, and copy it back in. F3 shows it.")
        case .remote(let host, let path):
            // The file is edited as a temporary copy; every save sends it back to the server.
            let remotePath = SFTP.join(path, item.name)
            withLocalCopy(of: item, in: active) { url in
                guard EditorWindowController.canEdit(url) else {
                    return Dialogs.info("“\(item.name)” is not a text file, or is too large to edit here",
                                        "Copy it to this Mac with F5 to open it in another app.")
                }
                let editor = EditorWindowController(url: url)
                editor.window?.title = "\(item.name) on \(host.label) — Editor"
                editor.onSaved = { self.uploadEdited(url, to: host, path: remotePath) }
                WindowKeeper.show(editor)
            }
        }
    }

    /// Opens the built-in editor, or the default external editor for files that are too large or not text.
    private func edit(_ url: URL) {
        if EditorWindowController.canEdit(url) {
            WindowKeeper.show(EditorWindowController(url: url))
        } else {
            openInTextEditor(url)
        }
    }

    @objc func editExternally() {
        guard ready, let item = active.cursorItem, !item.isBrowsable, !item.isParent else { return NSSound.beep() }
        guard requireLocal(active, "Editing in another app") else { return }
        openInTextEditor(item.url)
    }

    private func openInTextEditor(_ url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-t", url.path]
        try? process.run()
    }

    @objc func newFile() {
        guard ready, requireLocal(active, "Creating a file"),
              let name = Dialogs.prompt(title: "New text file:", value: "", okTitle: "Create"),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let url = expandPath(name, relativeTo: active.currentURL)
        if !FileManager.default.fileExists(atPath: url.path),
           !FileManager.default.createFile(atPath: url.path, contents: nil) {
            return Dialogs.error("Cannot create “\(url.lastPathComponent)”", url.deletingLastPathComponent().path)
        }
        active.navigate(to: url.deletingLastPathComponent(), select: url.lastPathComponent)
        edit(url)
    }

    @objc func copyFiles() { transfer(.copy, sameFolder: false) }
    @objc func moveFiles() { transfer(.move, sameFolder: false) }
    @objc func copyInPlace() { transfer(.copy, sameFolder: true) }

    private func transfer(_ kind: FileOperation.Kind, sameFolder: Bool) {
        guard ready else { return }
        if sameFolder && !requireLocal(active, "Copying within the folder") { return }
        let items = sameFolder ? active.cursorItem.map { $0.isParent ? [] : [$0] } ?? [] : active.operationItems()
        guard !items.isEmpty else { return NSSound.beep() }
        let verb = kind == .copy ? "Copy" : "Move"
        var suggestion = items[0].name
        if !sameFolder {
            let path = other.currentURL.path
            suggestion = path.hasSuffix("/") ? path : path + "/"
        }
        guard let answer = Dialogs.prompt(title: "\(verb) \(describe(items)) to:", value: suggestion, okTitle: verb,
                                          selectBaseName: sameFolder),
              !answer.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let target = expandPath(answer, relativeTo: active.currentURL)
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir)
        let intoFolder = answer.hasSuffix("/") || (exists && isDir.boolValue) || items.count > 1
        let source = active
        send(kind, items: items, from: active.location, to: target, intoFolder: intoFolder) {
            if sameFolder { source.selectItem(named: target.lastPathComponent) }
        }
    }

    @objc func renameFile() {
        guard ready, let item = active.cursorItem, !item.isParent else { return NSSound.beep() }
        if case .archive = active.location { _ = requireLocal(active, "Renaming"); return }
        if active.isBranchView {
            return Dialogs.info("Leave the branch view to rename one file", "Or rename many at once with Multi-Rename (⌃M).")
        }
        guard let name = Dialogs.prompt(title: "Rename “\(item.name)” to:", value: item.name, okTitle: "Rename",
                                        selectBaseName: !item.isBrowsable),
              name != item.name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if case .remote(let host, let path) = active.location {
            guard !name.contains("/") else { return Dialogs.error("A name cannot contain “/”") }
            let panel = active
            return runTool(title: "Renaming “\(item.name)”", detail: host.label, work: {
                try host.rename(SFTP.join(path, item.name), to: SFTP.join(path, name))
            }, then: {
                panel.navigate(to: panel.currentURL, select: name)
            })
        }
        do {
            let renamed = try FileOperation.rename(item.url, to: name)
            active.navigate(to: active.currentURL, select: renamed.lastPathComponent)
        } catch {
            Dialogs.error("Cannot rename “\(item.name)”", error.localizedDescription)
        }
    }

    @objc func newFolder() {
        guard ready, let name = Dialogs.prompt(title: "New folder:", message: "Use a/b/c to create several levels.",
                                               value: "", okTitle: "Create"),
              !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        switch active.location {
        case .local:
            break
        case .archive:
            _ = requireLocal(active, "Creating a folder")
            return
        case .remote(let host, let path):
            let parts = name.split(separator: "/").map(String.init)
            let panel = active
            return runTool(title: "Creating “\(name)”", detail: host.label, work: {
                var folder = path
                for part in parts {
                    folder = SFTP.join(folder, part)
                    try host.makeFolder(folder)
                }
            }, then: {
                panel.navigate(to: panel.currentURL, select: parts.first)
            })
        }
        let url = expandPath(name, relativeTo: active.currentURL)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let relative = url.path.dropFirst(active.currentURL.path.count).split(separator: "/").first.map(String.init)
            active.navigate(to: active.currentURL, select: url.path.hasPrefix(active.currentURL.path) ? relative : nil)
        } catch {
            Dialogs.error("Cannot create the folder", error.localizedDescription)
        }
    }

    @objc func deleteFiles() { delete(permanently: false) }
    @objc func deletePermanently() { delete(permanently: true) }

    private func delete(permanently: Bool) {
        guard ready else { return }
        let items = active.operationItems()
        guard !items.isEmpty else { return NSSound.beep() }
        let names = items.prefix(8).map(\.name).joined(separator: "\n") + (items.count > 8 ? "\n…" : "")
        switch active.location {
        case .local:
            break
        case .archive(let file, let inner):
            guard Archiver.isWritable(file) else {
                return Dialogs.info("Files cannot be deleted from this archive",
                                    "This works in zip, jar, tar, tgz, tar.bz2, tar.xz, 7z and cpio. Others, such as rar and iso, can only be read.")
            }
            guard Dialogs.confirm(title: "Delete \(describe(items)) from \(file.lastPathComponent) for good?",
                                  message: names + "\n\nAn archive has no trash. This cannot be undone.",
                                  okTitle: "Delete", destructive: true) else { return }
            let targets = items.map { (path: inner.isEmpty ? $0.name : inner + "/" + $0.name, isDirectory: $0.isDirectory) }
            return runTool(title: "Deleting \(describe(items))", detail: file.path, work: {
                try Archiver.remove(targets, from: file)
            })
        case .remote(let host, let path):
            guard Dialogs.confirm(title: "Delete \(describe(items)) from \(host.label) for good?",
                                  message: names + "\n\nA server has no trash. This cannot be undone.",
                                  okTitle: "Delete", destructive: true) else { return }
            let targets = items.map { (path: SFTP.join(path, $0.name), isDirectory: $0.isDirectory && !$0.isSymlink) }
            return runTool(title: "Deleting \(describe(items))", detail: host.label, work: {
                try host.delete(targets)
            })
        }
        // A disk without a Trash (many external and network disks): say so before, not once per file after.
        let disk = try? items[0].url.resourceValues(forKeys: [.volumeNameKey, .volumeIsReadOnlyKey])
        let volume = disk?.volumeName ?? "This disk"
        if disk?.volumeIsReadOnly == true {
            return Dialogs.info("“\(volume)” can only be read",
                                "Nothing can be deleted or changed on it. A disk in Windows (NTFS) format is read-only on a Mac unless extra software is installed.")
        }
        if !permanently, !Self.hasTrash(for: items[0].url) {
            guard Dialogs.confirm(title: "“\(volume)” has no Trash. Delete \(describe(items)) for good?",
                                  message: names + "\n\nThe files cannot go to the Trash, so they would be deleted at once. This cannot be undone.",
                                  okTitle: "Delete", destructive: true) else { return }
            let operation = FileOperation(kind: .delete, sources: items.map(\.url))
            return run(operation, title: "Deleting \(describe(items))")
        }
        let confirmed = permanently
            ? Dialogs.confirm(title: "Delete \(describe(items)) for good?",
                              message: names + "\n\nThis cannot be undone.", okTitle: "Delete", destructive: true)
            : Dialogs.confirm(title: "Move \(describe(items)) to the Trash?", message: names, okTitle: "Move to Trash")
        guard confirmed else { return }
        let operation = FileOperation(kind: permanently ? .delete : .trash, sources: items.map(\.url))
        run(operation, title: "Deleting \(describe(items))")
    }

    @objc func packFiles() {
        guard ready, requireLocal(active, "Packing") else { return }
        let items = active.operationItems()
        guard !items.isEmpty else { return NSSound.beep() }
        let base = items.count == 1 ? items[0].baseName : active.currentURL.lastPathComponent
        let folder = other.location.isLocal ? other.currentURL : active.currentURL
        let suggestion = folder.appendingPathComponent(base + ".zip").path
        guard let answer = Dialogs.prompt(title: "Pack \(describe(items)) into the archive:",
                                          message: "The type follows the extension: .zip, .tar.gz, .tgz, .tar.bz2, .tar.xz, .tar, .7z",
                                          value: suggestion, okTitle: "Pack") else { return }
        let archive = expandPath(answer, relativeTo: active.currentURL)
        guard Location.resolve(directory: archive.deletingLastPathComponent()).isLocal else {
            return Dialogs.info("The archive has to be made in a folder on this Mac")
        }
        if FileManager.default.fileExists(atPath: archive.path),
           !Dialogs.confirm(title: "“\(archive.lastPathComponent)” already exists",
                            message: "The files are added to it, or it is replaced, depending on the archive type.",
                            okTitle: "Continue") { return }
        let directory = active.currentURL
        let names = items.map(\.name)
        let target = other
        runTool(title: "Packing \(describe(items))", detail: archive.path, work: {
            try Archiver.pack(names: names, in: directory, to: archive)
        }, then: {
            if archive.deletingLastPathComponent().path == target.currentURL.path {
                target.navigate(to: target.currentURL, select: archive.lastPathComponent)
            }
        })
    }

    @objc func unpackFiles() {
        guard ready, requireLocal(active, "Unpacking") else { return }
        let archives = active.operationItems().filter { !$0.isDirectory }
        guard !archives.isEmpty else { return NSSound.beep() }
        let separate = NSButton(checkboxWithTitle: "Unpack each archive into a folder with its name", target: nil, action: nil)
        separate.state = .on
        let path = (other.location.isLocal ? other.currentURL : active.currentURL).path
        guard let answer = Dialogs.prompt(title: "Unpack \(describe(archives)) to:",
                                          value: path.hasSuffix("/") ? path : path + "/", okTitle: "Unpack",
                                          extra: separate) else { return }
        let destination = expandPath(answer, relativeTo: active.currentURL)
        guard Location.resolve(directory: destination).isLocal else {
            return Dialogs.info("Archives are unpacked into a folder on this Mac")
        }
        let intoFolders = separate.state == .on
        let urls = archives.map(\.url)
        let target = other
        runTool(title: "Unpacking \(describe(archives))", detail: destination.path, work: {
            for url in urls {
                var name = url.deletingPathExtension().lastPathComponent
                if name.lowercased().hasSuffix(".tar") { name = String(name.dropLast(4)) }
                try Archiver.unpack(url, to: intoFolders ? destination.appendingPathComponent(name) : destination)
            }
        }, then: {
            if destination.path == target.currentURL.path { target.reload() }
        })
    }

    @objc func findFiles() {
        guard ready, requireLocal(active, "Finding files") else { return }
        let controller = SearchWindowController(root: active.currentURL)
        controller.onGoTo = { [weak self] url in
            guard let self else { return }
            self.window?.makeKeyAndOrderFront(nil)
            self.active.navigate(to: url.deletingLastPathComponent(), select: url.lastPathComponent)
            self.active.focus()
        }
        WindowKeeper.show(controller)
    }

    @objc func showProperties() {
        guard ready, requireLocal(active, "Showing properties") else { return }
        let items = active.operationItems()
        guard !items.isEmpty else { return NSSound.beep() }
        let sheet = ProgressSheet(title: "Measuring \(describe(items))", cancellable: false)
        perform(sheet, work: { () -> (Int64, Int) in
            var bytes: Int64 = 0, files = 0
            for item in items {
                let result = FileOperation.measure(item.url)
                bytes += result.bytes
                files += result.files
            }
            return (bytes, files)
        }, done: { bytes, files in
            var lines = ["Size: \(Format.size(bytes)) (\(bytes.formatted()) bytes) in \(files) file(s)"]
            if items.count == 1, let item = items.first {
                let attributes = try? FileManager.default.attributesOfItem(atPath: item.url.path)
                lines.insert("Location: \(item.url.deletingLastPathComponent().path)", at: 0)
                lines.append("Modified: \(Format.date(item.modified))")
                if let created = attributes?[.creationDate] as? Date { lines.append("Created: \(Format.date(created))") }
                lines.append("Permissions: \(item.attributes)")
                if let owner = attributes?[.ownerAccountName] as? String, let group = attributes?[.groupOwnerAccountName] as? String {
                    lines.append("Owner: \(owner), group \(group)")
                }
                if item.isSymlink, let link = try? FileManager.default.destinationOfSymbolicLink(atPath: item.url.path) {
                    lines.append("Link to: \(link)")
                }
            }
            Dialogs.info(items.count == 1 ? items[0].name : "\(items.count) items", lines.joined(separator: "\n"))
        })
    }

    @objc func copyPath() {
        let paths = active.operationItems().map(\.url.path)
        guard !paths.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    @objc func revealInFinder() {
        guard active.location.isLocal else { return NSSound.beep() }
        let urls = active.operationItems().map(\.url)
        NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [active.currentURL] : urls)
    }

    /// Shows a terminal in the panel opposite the active one, in the active panel's folder, or closes it.
    @objc func toggleTerminalPanel() {
        if left.showsTerminal || right.showsTerminal {
            left.closeTerminal()
            right.closeTerminal()
            active.focus()
            return
        }
        guard ready else { return }
        if quickView { endQuickView() }
        let panel = other
        panel.onTerminalEnded = { [weak self] in self?.active.focus() }
        panel.openTerminal(in: active.workingDirectory)
    }

    /// Moves the terminal of a panel into a window of its own, with the shell still running.
    /// Without a terminal in a panel it opens a new terminal window in the active panel's folder.
    @objc func detachTerminal() {
        let made = left.detachTerminal() ?? right.detachTerminal() ?? PanelViewController.makeTerminal(in: active.workingDirectory)
        let controller = TerminalWindowController(terminal: made.view, watcher: made.watcher)
        WindowKeeper.show(controller)
        controller.window?.makeFirstResponder(made.view)
    }

    @objc func openTerminal() {
        if case .remote(let host, _) = active.location {
            // On a server the terminal opens a shell there. The address holds only letters, digits and . - _ @
            if case .sftp(let server) = host {
                let port = server.port.map { "-p \($0) " } ?? ""
                return runInTerminal("ssh \(port)\(server.target)", directory: active.workingDirectory)
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", "Terminal", active.workingDirectory.path]
        try? process.run()
    }

    // MARK: - Mark commands

    @objc func selectGroup() { panelRequestsMaskDialog(active, select: true) }
    @objc func unselectGroup() { panelRequestsMaskDialog(active, select: false) }
    @objc func markAll() { active.markAll(true) }
    @objc func unmarkAll() { active.markAll(false) }
    @objc func invertMarks() { active.invertMarks() }
    @objc func markAndMoveDown() { active.markAndMove(1) }
    @objc func markSameExtension() { active.markSameExtension(true) }
    @objc func unmarkSameExtension() { active.markSameExtension(false) }

    @objc func compareFolders() {
        let diff = DirectoryCompare.differences(left: left.items, right: right.items)
        left.setMarks(diff.left)
        right.setMarks(diff.right)
        if diff.left.isEmpty && diff.right.isEmpty {
            Dialogs.info("The two folders hold the same files", "Compared by name, size and date. Subfolders are not compared.")
        }
    }

    // MARK: - Navigation and view commands

    @objc func refresh() {
        left.reload()
        right.reload()
    }

    @objc func goBack() { active.goBack() }
    @objc func goForward() { active.goForward() }
    @objc func editPath() { active.beginPathEdit() }

    @objc func swapPanels() {
        let a = left.currentURL, b = right.currentURL
        left.navigate(to: b)
        right.navigate(to: a)
    }

    @objc func targetEqualsSource() {
        other.navigate(to: active.currentURL)
    }

    @objc func toggleHidden() {
        Settings.showHidden.toggle()
        refresh()
    }

    @objc func toggleQuickSearchMode() {
        Settings.quickSearchLetters.toggle()
    }

    @objc func sortByName() { active.setSort(.name) }
    @objc func sortByExtension() { active.setSort(.ext) }
    @objc func sortByDate() { active.setSort(.date) }
    @objc func sortBySize() { active.setSort(.size) }
    @objc func reverseSort() { active.reverseSort() }

    @objc func newTab() { active.newTab() }
    @objc func nextTab() { active.nextTab() }

    @objc func closeTab() {
        if let key = NSApp.keyWindow, key !== window {
            key.performClose(nil)
        } else {
            active.closeTab()
        }
    }

    @objc func showHotlist() {
        guard ready else { return }
        let menu = NSMenu()
        let current = active.currentURL.path
        for path in Settings.hotlist {
            let item = menu.addItem(withTitle: path, action: #selector(hotlistPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            item.state = path == current ? .on : .off
        }
        if !Settings.hotlist.isEmpty { menu.addItem(.separator()) }
        if Settings.hotlist.contains(current) {
            menu.addItem(withTitle: "Remove This Folder", action: #selector(hotlistRemove), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "Add This Folder", action: #selector(hotlistAdd), keyEquivalent: "").target = self
        }
        active.popUp(menu)
    }

    @objc private func hotlistPicked(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String {
            active.navigate(to: URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    @objc private func hotlistAdd() {
        Settings.hotlist = (Settings.hotlist + [active.currentURL.path]).sorted()
    }

    @objc private func hotlistRemove() {
        Settings.hotlist.removeAll { $0 == active.currentURL.path }
    }

    // MARK: - Quick view and Quick Look

    @objc func toggleQuickView() {
        if quickView {
            endQuickView()
        } else {
            quickView = true
            updateQuickView()
        }
    }

    private func updateQuickView() {
        let item = active.location.isLocal ? active.cursorItem : nil
        other.setPreview(item.flatMap { $0.isParent ? nil : $0.url }, enabled: true)
    }

    private func endQuickView() {
        quickView = false
        left.endPreview()
        right.endPreview()
    }

    @objc func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func reloadQuickLook() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.reloadData()
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        active.location.isLocal ? active.operationItems().count : 0
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let items = active.operationItems()
        return items.indices.contains(index) ? items[index].url as NSURL : nil
    }

    // MARK: - Menu state

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleHidden):
            menuItem.state = Settings.showHidden ? .on : .off
        case #selector(toggleQuickSearchMode):
            menuItem.state = Settings.quickSearchLetters ? .on : .off
        case #selector(toggleQuickView):
            menuItem.state = quickView ? .on : .off
        case #selector(viewFull): menuItem.state = active.viewMode == .full ? .on : .off
        case #selector(viewBrief): menuItem.state = active.viewMode == .brief ? .on : .off
        case #selector(viewThumbnails): menuItem.state = active.viewMode == .thumbnails ? .on : .off
        case #selector(toggleTerminalPanel):
            menuItem.state = left.showsTerminal || right.showsTerminal ? .on : .off
        case #selector(sortByName): menuItem.state = active.sort.key == .name ? .on : .off
        case #selector(sortByExtension): menuItem.state = active.sort.key == .ext ? .on : .off
        case #selector(sortByDate): menuItem.state = active.sort.key == .date ? .on : .off
        case #selector(sortBySize): menuItem.state = active.sort.key == .size ? .on : .off
        case #selector(reverseSort): menuItem.state = active.sort.ascending ? .off : .on
        case #selector(closeTab):
            return true
        default:
            break
        }
        // Panel commands apply only while the main window is in front and idle.
        return ready && (window?.isKeyWindow ?? false)
    }

    // MARK: - Window

    func saveState() {
        left.saveState()
        right.saveState()
    }

    func windowWillClose(_ notification: Notification) {
        saveState()
    }
}
