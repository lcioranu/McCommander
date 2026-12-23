import AppKit
import McCommanderCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var main: MainWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        main = MainWindowController()
        NSApp.mainMenu = buildMenu()
        Shortcuts.apply()
        main.showWindow(nil)
        main.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        snapshotIfRequested()
    }

    /// Development aid: with MCCOMMANDER_SNAPSHOT=<file.png> the app draws its main window into that file and quits.
    /// MCCOMMANDER_ACTIONS=<a,b,c> performs those menu commands first (for example newTab,toggleQuickView).
    private func snapshotIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MCCOMMANDER_SNAPSHOT"] else { return }
        let actions = (environment["MCCOMMANDER_ACTIONS"] ?? "").split(separator: ",").map(String.init)
        // MCCOMMANDER_SNAPSHOT_DELAY=<seconds> waits longer, for content that loads slowly (the preview panel).
        // A timer, because it also runs while one of the actions has a dialog open.
        let wait = Double(environment["MCCOMMANDER_SNAPSHOT_DELAY"] ?? "") ?? 1.5
        let timer = Timer(timeInterval: 1 + wait, repeats: false) { _ in
            if let view = self.main.window?.contentView?.superview,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            for (index, window) in NSApp.windows.filter({ $0.isVisible && $0 !== self.main.window }).enumerated() {
                if let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".\(index).png"))
                }
            }
            FileHandle.standardError.write(Data(("windows: " + NSApp.windows.filter(\.isVisible).map(\.title)
                .joined(separator: " | ") + "\nplugins: "
                + PluginManager.all().map(\.name).joined(separator: ", ") + "\n").utf8))
            // A dialog that is still open would hold up a normal quit.
            if NSApp.modalWindow != nil { exit(0) }
            NSApp.terminate(nil)
        }
        for mode in [RunLoop.Mode.common, .modalPanel] { RunLoop.main.add(timer, forMode: mode) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            var terminalDelay = 1.5
            for action in actions {
                if action.hasPrefix("term:") {
                    // Types into the terminal of a panel; "\n" in the text is Enter. Each one waits for the one before.
                    let text = action.dropFirst(5).replacingOccurrences(of: "\\n", with: "\r")
                        .replacingOccurrences(of: "\\e", with: "\u{1B}")
                    DispatchQueue.main.asyncAfter(deadline: .now() + terminalDelay) {
                        self.main.left.sendToTerminal(text)
                        self.main.right.sendToTerminal(text)
                    }
                    terminalDelay += 6
                    continue
                }
                if action.hasPrefix("key:"), let code = UInt16(action.dropFirst(4)), let window = self.main.window,
                   let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: "",
                                                charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
                    NSApp.postEvent(event, atStart: false)
                    continue
                }
                // press:<hex> is one key by its character, for example press:F703 for the right arrow.
                if action.hasPrefix("press:"), let code = UInt32(action.dropFirst(6), radix: 16), let scalar = UnicodeScalar(code),
                   let window = self.main.window,
                   let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: String(scalar),
                                                charactersIgnoringModifiers: String(scalar), isARepeat: false, keyCode: 0) {
                    window.firstResponder?.keyDown(with: event)
                    continue
                }
                if action.hasPrefix("type:") {
                    // Runs after the posted key events, so a window they open is in front by then.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            (NSApp.keyWindow?.firstResponder as? NSTextView)?.insertText(String(action.dropFirst(5)),
                                                                                       replacementRange: NSRange(location: 0, length: 0))
                    }
                    continue
                }
                if action == "save" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        NSApp.sendAction(#selector(EditorWindowController.saveDocument(_:)), to: nil, from: nil)
                    }
                    continue
                }
                if action.hasPrefix("run:") {
                    self.main.execute(String(action.dropFirst(4)))
                    continue
                }
                if action.hasPrefix("select:") {
                    self.main.active.selectItem(named: String(action.dropFirst(7)))
                    continue
                }
                let selector = Selector(action)
                if self.main.responds(to: selector) { self.main.perform(selector) }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for window in NSApp.windows {
            if let editor = window.delegate as? EditorWindowController, window.isVisible, !editor.confirmClose() {
                return .terminateCancel
            }
            if let compare = window.delegate as? CompareWindowController, window.isVisible, !compare.confirmClose() {
                return .terminateCancel
            }
        }
        let running = TransferCenter.shared.running
        if running > 0 {
            guard Dialogs.confirm(title: "\(running) transfer(s) are still running in the background",
                                  message: "Quitting stops them. Files that are not finished are not left half-written.",
                                  okTitle: "Stop and Quit", destructive: true) else { return .terminateCancel }
            TransferCenter.shared.stopAll()
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        main?.saveState()
        SFTP.disconnectAll()
        // Temporary copies of files that were viewed from archives and servers.
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory
            .appendingPathComponent("McCommander", isDirectory: true))
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - About

    static var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "development build"
        let build = info["CFBundleVersion"] as? String ?? "–"
        let commit = info["GitCommit"] as? String ?? "unknown"
        return "\(version) (build \(build), commit \(commit))"
    }

    @objc private func showAbout() {
        let info = Bundle.main.infoDictionary ?? [:]
        let credits = NSAttributedString(
            string: "A two-panel file manager for macOS.\nCommit \(info["GitCommit"] as? String ?? "unknown")",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "McCommander",
            .applicationVersion: info["CFBundleShortVersionString"] as? String ?? "development build",
            .version: info["CFBundleVersion"] as? String ?? "",
            .credits: credits,
        ])
    }

    @objc private func showShortcuts() {
        ShortcutsWindow.show()
    }

    // MARK: - Menu

    private func functionKey(_ number: Int) -> String {
        String(UnicodeScalar(UInt32(NSF1FunctionKey + number - 1))!)
    }

    private func buildMenu() -> NSMenu {
        let bar = NSMenu()

        func menu(_ title: String, _ build: (NSMenu) -> Void) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            build(submenu)
            item.submenu = submenu
            bar.addItem(item)
        }
        /// An item that acts on the panels.
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = []) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = main
        }
        /// An item that goes to whatever has the keyboard focus (text fields, the file list).
        func standard(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String,
                      _ modifiers: NSEvent.ModifierFlags = .command) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = modifiers
        }

        menu("McCommander") { m in
            m.addItem(withTitle: "About McCommander", action: #selector(showAbout), keyEquivalent: "").target = self
            add(m, "Customise Toolbar and Shortcuts…", #selector(MainWindowController.customise), ",", .command)
            m.addItem(.separator())
            standard(m, "Hide McCommander", #selector(NSApplication.hide(_:)), "h")
            standard(m, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            m.addItem(.separator())
            standard(m, "Quit McCommander", #selector(NSApplication.terminate(_:)), "q")
        }
        menu("Files") { m in
            add(m, "View", #selector(MainWindowController.viewFile), functionKey(3))
            add(m, "Edit", #selector(MainWindowController.editFile), functionKey(4))
            add(m, "Edit in Default App", #selector(MainWindowController.editExternally))
            add(m, "New Text File…", #selector(MainWindowController.newFile), functionKey(4), .shift)
            standard(m, "Save", #selector(EditorWindowController.saveDocument(_:)), "s")
            m.addItem(.separator())
            add(m, "Copy…", #selector(MainWindowController.copyFiles), functionKey(5))
            add(m, "Copy Within This Folder…", #selector(MainWindowController.copyInPlace), functionKey(5), .shift)
            add(m, "Move…", #selector(MainWindowController.moveFiles), functionKey(6))
            add(m, "Rename…", #selector(MainWindowController.renameFile), functionKey(6), .shift)
            add(m, "Multi-Rename…", #selector(MainWindowController.multiRename), "m", .control)
            add(m, "New Folder…", #selector(MainWindowController.newFolder), functionKey(7))
            add(m, "Move to Trash", #selector(MainWindowController.deleteFiles), functionKey(8))
            add(m, "Delete at Once…", #selector(MainWindowController.deletePermanently), functionKey(8), .shift)
            m.addItem(.separator())
            add(m, "Pack…", #selector(MainWindowController.packFiles), functionKey(5), .option)
            add(m, "Unpack…", #selector(MainWindowController.unpackFiles), functionKey(9), .option)
            m.addItem(.separator())
            add(m, "Compare by Content…", #selector(MainWindowController.compareFiles), functionKey(3), .shift)
            add(m, "Create Checksum File…", #selector(MainWindowController.createChecksums))
            add(m, "Verify Checksum File", #selector(MainWindowController.verifyChecksums))
            m.addItem(.separator())
            add(m, "Properties", #selector(MainWindowController.showProperties), "\r", .option)
            add(m, "Quick Look", #selector(MainWindowController.toggleQuickLook), "y", .command)
            add(m, "Copy Path", #selector(MainWindowController.copyPath), "c", [.command, .shift])
            add(m, "Reveal in Finder", #selector(MainWindowController.revealInFinder), "r", [.command, .shift])
        }
        menu("Edit") { m in
            standard(m, "Undo", Selector(("undo:")), "z")
            standard(m, "Redo", Selector(("redo:")), "z", [.command, .shift])
            m.addItem(.separator())
            standard(m, "Cut", #selector(NSText.cut(_:)), "x")
            standard(m, "Copy", #selector(NSText.copy(_:)), "c")
            standard(m, "Paste", #selector(NSText.paste(_:)), "v")
            standard(m, "Select All", #selector(NSResponder.selectAll(_:)), "a")
            m.addItem(.separator())
            let find = m.addItem(withTitle: "Find in Text…", action: #selector(NSTextView.performFindPanelAction(_:)),
                                 keyEquivalent: "f")
            find.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        }
        menu("Mark") { m in
            add(m, "Mark Group…  (Num +)", #selector(MainWindowController.selectGroup), "=", .command)
            add(m, "Unmark Group…  (Num −)", #selector(MainWindowController.unselectGroup), "-", .command)
            add(m, "Mark and Move Down  (Insert)", #selector(MainWindowController.markAndMoveDown))
            add(m, "Mark All", #selector(MainWindowController.markAll))
            add(m, "Unmark All", #selector(MainWindowController.unmarkAll), "a", [.command, .shift])
            add(m, "Invert Marks  (Num *)", #selector(MainWindowController.invertMarks), "a", [.command, .option])
            add(m, "Mark Files With the Same Extension  (⌥Num +)", #selector(MainWindowController.markSameExtension))
            add(m, "Unmark Files With the Same Extension  (⌥Num −)", #selector(MainWindowController.unmarkSameExtension))
            m.addItem(.separator())
            add(m, "Compare Folders", #selector(MainWindowController.compareFolders), functionKey(2), .shift)
        }
        menu("Commands") { m in
            add(m, "Find Files…", #selector(MainWindowController.findFiles), functionKey(7), .option)
            add(m, "Directory Hotlist", #selector(MainWindowController.showHotlist), "d", .command)
            add(m, "Synchronise Folders…", #selector(MainWindowController.synchroniseFolders), "s", [.command, .shift])
            add(m, "Folder Tree", #selector(MainWindowController.showFolderTree), functionKey(10), .option)
            add(m, "Branch View (All Files of the Subfolders)", #selector(MainWindowController.toggleBranchView), "b", .control)
            add(m, "Background Transfers", #selector(MainWindowController.showTransfers))
            m.addItem(.separator())
            add(m, "Connect to Server…", #selector(MainWindowController.connectToServer), "k", .command)
            add(m, "Disconnect from Servers", #selector(MainWindowController.disconnectServers))
            add(m, "Plugins…", #selector(MainWindowController.showPlugins), "p", .command)
            m.addItem(.separator())
            add(m, "Restart as Administrator…", #selector(MainWindowController.restartAsAdministrator))
            m.addItem(.separator())
            add(m, "Back  (⌥←)", #selector(MainWindowController.goBack), "[", .command)
            add(m, "Forward  (⌥→)", #selector(MainWindowController.goForward), "]", .command)
            add(m, "Edit Path", #selector(MainWindowController.editPath), "l", .command)
            m.addItem(.separator())
            add(m, "Swap Panels", #selector(MainWindowController.swapPanels), "u", .command)
            add(m, "Other Panel Shows the Same Folder", #selector(MainWindowController.targetEqualsSource), "=", [.command, .option])
            m.addItem(.separator())
            add(m, "Open Terminal Here", #selector(MainWindowController.openTerminal), "t", [.command, .shift])
            add(m, "Terminal in the Other Panel", #selector(MainWindowController.toggleTerminalPanel), "t", .control)
            add(m, "Detach Terminal to a Window", #selector(MainWindowController.detachTerminal), "t", [.control, .shift])
        }
        menu("Show") { m in
            add(m, "Full View", #selector(MainWindowController.viewFull), "1", [.command, .option])
            add(m, "Brief View", #selector(MainWindowController.viewBrief), "2", [.command, .option])
            add(m, "Thumbnails", #selector(MainWindowController.viewThumbnails), "3", [.command, .option])
            add(m, "Columns of This Panel…", #selector(MainWindowController.chooseColumns))
            m.addItem(.separator())
            add(m, "Sort by Name", #selector(MainWindowController.sortByName), functionKey(3), .control)
            add(m, "Sort by Extension", #selector(MainWindowController.sortByExtension), functionKey(4), .control)
            add(m, "Sort by Date", #selector(MainWindowController.sortByDate), functionKey(5), .control)
            add(m, "Sort by Size", #selector(MainWindowController.sortBySize), functionKey(6), .control)
            add(m, "Reversed Order", #selector(MainWindowController.reverseSort))
            m.addItem(.separator())
            add(m, "Read Folder Again", #selector(MainWindowController.refresh), functionKey(2))
            let alternate = m.addItem(withTitle: "Read Folder Again", action: #selector(MainWindowController.refresh),
                                      keyEquivalent: "r")
            alternate.target = main
            alternate.isAlternate = false
            alternate.isHidden = true
            alternate.allowsKeyEquivalentWhenHidden = true
            add(m, "Hidden Files", #selector(MainWindowController.toggleHidden), ".", [.command, .shift])
            add(m, "Quick View", #selector(MainWindowController.toggleQuickView), "q", .control)
            m.addItem(.separator())
            add(m, "New Tab", #selector(MainWindowController.newTab), "t", .command)
            add(m, "Close Tab", #selector(MainWindowController.closeTab), "w", .command)
            add(m, "Next Tab", #selector(MainWindowController.nextTab), "\t", .control)
        }
        menu("Configuration") { m in
            add(m, "Colours and Fonts…", #selector(MainWindowController.customiseAppearance))
            add(m, "Typing Letters Starts Quick Search", #selector(MainWindowController.toggleQuickSearchMode))
        }
        menu("Window") { m in
            standard(m, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            standard(m, "Zoom", #selector(NSWindow.performZoom(_:)), "")
            standard(m, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
            NSApp.windowsMenu = m
        }
        menu("Help") { m in
            m.addItem(withTitle: "Keyboard Shortcuts", action: #selector(showShortcuts), keyEquivalent: "?").target = self
        }
        return bar
    }
}
