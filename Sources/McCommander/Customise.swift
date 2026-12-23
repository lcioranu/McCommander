import AppKit
import McCommanderCore

/// One button the toolbar can show.
struct ToolbarEntry {
    let id: String
    let symbol: String
    let tip: String
    let action: Selector
}

// MARK: - Keyboard shortcuts of the menu commands

enum Shortcuts {
    struct Key: Equatable {
        var key: String
        var mods: NSEvent.ModifierFlags

        static func == (a: Key, b: Key) -> Bool { a.key == b.key && a.mods.rawValue == b.mods.rawValue }
    }

    struct Command {
        let id: String
        let menu: String
        let item: NSMenuItem
    }

    private static let relevant: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    /// The shortcuts the app starts with, by command.
    private static var original: [String: Key] = [:]

    private static var overrides: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "shortcuts") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "shortcuts") }
    }

    /// Every command of the menu bar, in menu order.
    static func commands() -> [Command] {
        var found: [Command] = []
        var seen: [String: Int] = [:]
        for top in NSApp.mainMenu?.items ?? [] {
            for item in top.submenu?.items ?? [] where !item.isSeparatorItem && item.action != nil && !item.hasSubmenu {
                var id = NSStringFromSelector(item.action!)
                seen[id, default: 0] += 1
                if seen[id]! > 1 { id += "#\(seen[id]!)" }
                found.append(Command(id: id, menu: top.submenu?.title ?? "", item: item))
            }
        }
        return found
    }

    static func key(of item: NSMenuItem) -> Key {
        Key(key: item.keyEquivalent, mods: item.keyEquivalentModifierMask.intersection(relevant))
    }

    /// Call once after the menu is built: remembers the standard shortcuts and puts the user's own in place.
    static func apply() {
        let saved = overrides
        for command in commands() {
            if original[command.id] == nil { original[command.id] = key(of: command.item) }
            guard let text = saved[command.id], let bar = text.firstIndex(of: "|"), let mask = UInt(text[..<bar]) else { continue }
            command.item.keyEquivalent = String(text[text.index(after: bar)...])
            command.item.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: mask)
        }
    }

    /// Gives a command a shortcut (`nil` for none). Another command that had it loses it.
    static func set(_ command: Command, to key: Key?) {
        var saved = overrides
        func store(_ command: Command, _ key: Key?) {
            command.item.keyEquivalent = key?.key ?? ""
            command.item.keyEquivalentModifierMask = key?.mods ?? []
            let now = self.key(of: command.item)
            saved[command.id] = now == original[command.id] ? nil : "\(now.mods.rawValue)|\(now.key)"
        }
        if let key, !key.key.isEmpty {
            for other in commands() where other.id != command.id && same(self.key(of: other.item), key) { store(other, nil) }
        }
        store(command, key)
        overrides = saved
    }

    static func reset(_ command: Command) {
        set(command, to: original[command.id])
    }

    static func resetAll() {
        overrides = [:]
        for command in commands() {
            guard let key = original[command.id] else { continue }
            command.item.keyEquivalent = key.key
            command.item.keyEquivalentModifierMask = key.mods
        }
    }

    static func isChanged(_ command: Command) -> Bool { overrides[command.id] != nil }

    // MARK: Overlaps

    /// The same key written one way: ⌘+ and ⇧⌘= are one press, and so are ⌘A with a capital and ⇧⌘a.
    /// The pairs are those of the US keyboard.
    static func canonical(_ key: Key) -> Key {
        let shifted = Array("~!@#$%^&*()_+{}|:\"<>?"), plain = Array("`1234567890-=[]\\;',./")
        guard let character = key.key.first else { return key }
        if let index = shifted.firstIndex(of: character) {
            return Key(key: String(plain[index]), mods: key.mods.union(.shift))
        }
        if character.isLetter, character.isUppercase {
            return Key(key: key.key.lowercased(), mods: key.mods.union(.shift))
        }
        return key
    }

    static func same(_ a: Key, _ b: Key) -> Bool {
        !a.key.isEmpty && canonical(a) == canonical(b)
    }

    /// The other commands that have this shortcut. Two entries of one command, such as F5 and ⌘5, do not count.
    static func commands(sharing key: Key, with command: Command, in all: [Command]) -> [Command] {
        all.filter { $0.id != command.id && $0.item.action != command.item.action && same(self.key(of: $0.item), key) }
    }

    /// What the file list or macOS does with a key that is not in the menus, or nil when the key is free.
    /// A menu shortcut is tried first, so giving such a key to a command takes it away from the file list.
    static func fixedUse(of key: Key) -> String? {
        let key = canonical(key)
        guard let scalar = key.key.unicodeScalars.first else { return nil }
        let code = Int(scalar.value), mods = key.mods
        let up = NSUpArrowFunctionKey, down = NSDownArrowFunctionKey, left = NSLeftArrowFunctionKey, right = NSRightArrowFunctionKey
        let moves = [up, down, left, right, NSHomeFunctionKey, NSEndFunctionKey, NSPageUpFunctionKey, NSPageDownFunctionKey]
        switch (code, mods) {
        case (13, [.command]), (13, [.control]), (3, [.command]), (3, [.control]):
            return "the file list uses it to put the file name in the command line"
        case (127, [.command]), (8, [.command]): return "the file list uses it to delete"
        case (up, [.command]): return "the file list uses it to go to the parent folder"
        case (down, [.command]): return "the file list uses it to open the folder under the cursor"
        case (down, [.option]): return "the file list uses it to show the folders visited"
        case (left, [.option]), (right, [.option]): return "the file list uses it to go back and forward"
        case (left, [.control]), (right, [.control]): return "the file list uses it to open the folder in the other panel"
        case (NSPageUpFunctionKey, [.control]): return "the file list uses it to go to the parent folder"
        case (NSPageDownFunctionKey, [.control]): return "the file list uses it to open the folder under the cursor"
        case (32, [.command]), (32, [.command, .option]), (32, [.control]): return "macOS uses it for Spotlight or the input language"
        case (96, [.command]): return "macOS uses it to go to the next window"
        case (51, [.command, .shift]), (52, [.command, .shift]), (53, [.command, .shift]): return "macOS uses it for screenshots"
        case (up, [.control]), (down, [.control]): return "macOS uses it for Mission Control"
        default: break
        }
        if moves.contains(code), mods == [.shift] { return "the file list uses it to mark files" }
        if key.key == "\\", mods == [.control] { return "the file list uses it to go to the top folder" }
        if key.key == "d", mods == [.control] { return "the file list uses it for the directory hotlist" }
        if mods.subtracting(.shift) == [.control, .option], code >= 32, code < 0xF700 {
            return "the file list uses ⌃⌥ with a letter for quick search"
        }
        return nil
    }

    /// Why a command's shortcut overlaps something else, or nil when it does not.
    static func overlap(of command: Command, in all: [Command]) -> String? {
        let key = self.key(of: command.item)
        guard !key.key.isEmpty else { return nil }
        let others = commands(sharing: key, with: command, in: all)
        if !others.isEmpty {
            return "\(describe(key)) is also the shortcut of " + others.map { "“\(title(of: $0))”" }.joined(separator: " and ")
        }
        return fixedUse(of: key).map { "\(describe(key)): \($0)" }
    }

    /// The name of a command without the key hint some titles end with, such as "(Num +)".
    static func title(of command: Command) -> String {
        let title = command.item.title
        guard let hint = title.range(of: "  (") else { return title }
        return String(title[..<hint.lowerBound])
    }

    static func describe(_ key: Key) -> String {
        guard let scalar = key.key.unicodeScalars.first else { return "" }
        var text = ""
        if key.mods.contains(.control) { text += "⌃" }
        if key.mods.contains(.option) { text += "⌥" }
        if key.mods.contains(.shift) { text += "⇧" }
        if key.mods.contains(.command) { text += "⌘" }
        let value = Int(scalar.value)
        switch value {
        case NSF1FunctionKey...NSF35FunctionKey: text += "F\(value - NSF1FunctionKey + 1)"
        case 13, 3: text += "↩"
        case 9: text += "⇥"
        case 32: text += "Space"
        case 27: text += "Esc"
        case 8, 127: text += "⌫"
        case NSUpArrowFunctionKey: text += "↑"
        case NSDownArrowFunctionKey: text += "↓"
        case NSLeftArrowFunctionKey: text += "←"
        case NSRightArrowFunctionKey: text += "→"
        case NSHomeFunctionKey: text += "Home"
        case NSEndFunctionKey: text += "End"
        case NSPageUpFunctionKey: text += "Page Up"
        case NSPageDownFunctionKey: text += "Page Down"
        case NSDeleteFunctionKey: text += "⌦"
        default: text += key.key.uppercased()
        }
        return text
    }

    /// The shortcut a key press stands for, or nil when it cannot be one (a plain letter, for example).
    static func key(from event: NSEvent) -> Key? {
        guard let characters = event.charactersIgnoringModifiers?.lowercased(), let scalar = characters.unicodeScalars.first else { return nil }
        let mods = event.modifierFlags.intersection(relevant)
        let isFunctionKey = (NSF1FunctionKey...NSF35FunctionKey).contains(Int(scalar.value))
        guard isFunctionKey || !mods.subtracting(.shift).isEmpty else { return nil }
        return Key(key: String(Character(scalar)), mods: mods)
    }
}

// MARK: - Customise window

/// Lets the user change the shortcuts of the menu commands, the buttons of the toolbar, and the colours and fonts.
final class CustomiseWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private var commands = Shortcuts.commands()
    private let shortcutTable = NSTableView()
    private let shortcutHint = NSTextField(labelWithString: "")
    private var monitor: Any?

    private struct Row {
        var entry: ToolbarEntry?   // nil is a gap between groups of buttons
        var on: Bool
    }
    private var rows: [Row] = []
    private let catalog: [ToolbarEntry]
    private let defaultLayout: [String]
    private let toolbarTable = NSTableView()
    private let onToolbarChange: () -> Void

    init(catalog: [ToolbarEntry], defaultLayout: [String], page: String = "shortcuts",
         onToolbarChange: @escaping () -> Void) {
        self.catalog = catalog
        self.defaultLayout = defaultLayout
        self.onToolbarChange = onToolbarChange
        let window = makeAuxWindow(title: "Customise", size: NSSize(width: 720, height: 600))
        super.init(window: window)
        window.delegate = self
        loadRows(Settings.toolbar ?? defaultLayout)
        let tabs = NSTabView()
        let first = NSTabViewItem(identifier: "shortcuts")
        first.label = "Keyboard Shortcuts"
        first.view = shortcutsPane()
        let second = NSTabViewItem(identifier: "toolbar")
        second.label = "Toolbar"
        second.view = toolbarPane()
        tabs.addTabViewItem(first)
        tabs.addTabViewItem(second)
        let third = NSTabViewItem(identifier: "appearance")
        third.label = "Colours and Fonts"
        third.view = AppearancePane()
        tabs.addTabViewItem(third)
        tabs.selectTabViewItem(withIdentifier: page)
        let content = NSView()
        content.pin(tabs, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
        window.contentView = content
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    private func pane(_ table: NSTableView, columns: [(String, String, CGFloat)], bottom: [NSView]) -> NSView {
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.style = .plain
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let bar = NSStackView(views: bottom)
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 0, right: 0)
        let view = NSView()
        view.pin(verticalStack([scroll, bar]), insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        return view
    }

    // MARK: Shortcuts

    private func shortcutsPane() -> NSView {
        shortcutHint.font = Theme.smallFont
        shortcutHint.textColor = Theme.dimmed
        shortcutHint.lineBreakMode = .byTruncatingTail
        shortcutHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        shortcutHint.stringValue = "Choose a command, then Change."
        DispatchQueue.main.async { [weak self] in self?.showOverlaps() }
        shortcutTable.doubleAction = #selector(recordShortcut)
        shortcutTable.target = self
        return pane(shortcutTable, columns: [("menu", "Menu", 110), ("command", "Command", 330), ("shortcut", "Shortcut", 150)],
                    bottom: [button("Change…", #selector(recordShortcut)), button("Remove", #selector(removeShortcut)),
                             button("Standard", #selector(resetShortcut)), shortcutHint, NSView(),
                             button("All Standard", #selector(resetAllShortcuts))])
    }

    private var selectedCommand: Shortcuts.Command? {
        commands.indices.contains(shortcutTable.selectedRow) ? commands[shortcutTable.selectedRow] : nil
    }

    private func stopRecording(_ hint: String = "Choose a command, then Change.") {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shortcutHint.stringValue = hint
        shortcutHint.textColor = Theme.dimmed
        shortcutTable.reloadData(forRowIndexes: IndexSet(integersIn: 0..<commands.count), columnIndexes: IndexSet(integer: 2))
    }

    @objc private func recordShortcut() {
        guard let command = selectedCommand, monitor == nil else { return }
        shortcutHint.stringValue = "Press the new shortcut for “\(command.item.title)”. Esc cancels."
        shortcutHint.textColor = .systemBlue
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.keyCode == 53 {
                self.stopRecording()
            } else if let key = Shortcuts.key(from: event) {
                self.stopRecording()
                // After the key press has been dealt with, so the question does not open inside the event.
                DispatchQueue.main.async { self.assign(key, to: command) }
            } else {
                NSSound.beep()
                self.shortcutHint.stringValue = "Use ⌘, ⌃ or ⌥ with a key, or a function key. Esc cancels."
            }
            return nil
        }
    }

    /// Gives a command the shortcut that was pressed, after asking when something else already uses it.
    private func assign(_ key: Shortcuts.Key, to command: Shortcuts.Command) {
        let name = Shortcuts.title(of: command), shown = Shortcuts.describe(key)
        let others = Shortcuts.commands(sharing: key, with: command, in: commands)
        if !others.isEmpty {
            let list = others.map { "“\(Shortcuts.title(of: $0))” (\($0.menu))" }.joined(separator: " and ")
            guard Dialogs.confirm(title: "\(shown) is already the shortcut of \(list)",
                                  message: "Give it to “\(name)”? \(others.count == 1 ? "The other command" : "The other commands") will have no shortcut.",
                                  okTitle: "Reassign") else { return stopRecording("\(shown) was left as it is.") }
        } else if let use = Shortcuts.fixedUse(of: key) {
            guard Dialogs.confirm(title: "\(shown) is already in use",
                                  message: "At present \(use). With “\(name)” on this key, that may stop working.",
                                  okTitle: "Use Anyway") else { return stopRecording("\(shown) was left as it is.") }
        }
        Shortcuts.set(command, to: key)
        stopRecording("“\(name)” is now \(shown).")
        showOverlaps()
    }

    /// Says in the hint line what the chosen command overlaps, or how many overlaps there are in all.
    private func showOverlaps() {
        guard monitor == nil else { return }
        if let command = selectedCommand, let overlap = Shortcuts.overlap(of: command, in: commands) {
            shortcutHint.stringValue = "⚠ " + overlap + "."
            shortcutHint.textColor = .systemRed
            return
        }
        let count = commands.filter { Shortcuts.overlap(of: $0, in: commands) != nil }.count
        guard count > 0, shortcutHint.textColor != .systemRed, shortcutHint.stringValue.hasPrefix("Choose") else {
            if shortcutHint.textColor == .systemRed { stopRecording() }
            return
        }
        shortcutHint.stringValue = "Choose a command, then Change. ⚠ marks \(count) overlapping shortcut\(count == 1 ? "" : "s")."
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard notification.object as? NSTableView === shortcutTable else { return }
        if shortcutHint.textColor == .systemRed { stopRecording() }
        showOverlaps()
    }

    @objc private func removeShortcut() {
        guard let command = selectedCommand else { return }
        Shortcuts.set(command, to: nil)
        stopRecording()
        showOverlaps()
    }

    @objc private func resetShortcut() {
        guard let command = selectedCommand else { return }
        Shortcuts.reset(command)
        stopRecording()
        showOverlaps()
    }

    @objc private func resetAllShortcuts() {
        Shortcuts.resetAll()
        stopRecording()
        showOverlaps()
    }

    func windowWillClose(_ notification: Notification) { stopRecording() }

    // MARK: Toolbar

    private func loadRows(_ layout: [String]) {
        rows = layout.map { id in Row(entry: catalog.first { $0.id == id }, on: true) }.filter { $0.entry != nil || true }
        rows = rows.enumerated().compactMap { index, row in
            layout[index] == "-" || row.entry != nil ? row : nil
        }
        let used = Set(layout)
        rows += catalog.filter { !used.contains($0.id) }.map { Row(entry: $0, on: false) }
    }

    private func toolbarPane() -> NSView {
        pane(toolbarTable, columns: [("on", "Show", 50), ("button", "Button", 560)],
             bottom: [button("Move Up", #selector(moveRowUp)), button("Move Down", #selector(moveRowDown)),
                      button("Add Gap", #selector(addGap)), button("Remove Gap", #selector(removeGap)), NSView(),
                      button("Standard", #selector(resetToolbar))])
    }

    private func saveToolbar() {
        Settings.toolbar = rows.filter(\.on).map { $0.entry?.id ?? "-" }
        onToolbarChange()
    }

    private func move(_ delta: Int) {
        let row = toolbarTable.selectedRow
        guard rows.indices.contains(row), rows.indices.contains(row + delta) else { return }
        rows.swapAt(row, row + delta)
        toolbarTable.reloadData()
        toolbarTable.selectRowIndexes(IndexSet(integer: row + delta), byExtendingSelection: false)
        saveToolbar()
    }

    @objc private func moveRowUp() { move(-1) }
    @objc private func moveRowDown() { move(1) }

    @objc private func addGap() {
        let row = max(toolbarTable.selectedRow, 0)
        rows.insert(Row(entry: nil, on: true), at: min(row + 1, rows.count))
        toolbarTable.reloadData()
        saveToolbar()
    }

    @objc private func removeGap() {
        let row = toolbarTable.selectedRow
        guard rows.indices.contains(row), rows[row].entry == nil else { return NSSound.beep() }
        rows.remove(at: row)
        toolbarTable.reloadData()
        saveToolbar()
    }

    @objc private func resetToolbar() {
        Settings.toolbar = nil
        loadRows(defaultLayout)
        toolbarTable.reloadData()
        onToolbarChange()
    }

    @objc private func toggled(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag) else { return }
        rows[sender.tag].on = sender.state == .on
        saveToolbar()
    }

    // MARK: Tables

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === shortcutTable ? commands.count : rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }
        if tableView === shortcutTable {
            let command = commands[row]
            let cell = FillCellView.make(tableView, id, font: Theme.font)
            switch id.rawValue {
            case "menu":
                cell.textField?.stringValue = command.menu
                cell.textField?.textColor = Theme.dimmed
            case "command":
                cell.textField?.stringValue = command.item.title
                cell.textField?.textColor = Theme.text
            default:
                let overlap = Shortcuts.overlap(of: command, in: commands)
                cell.textField?.stringValue = Shortcuts.describe(Shortcuts.key(of: command.item)) + (overlap == nil ? "" : "  ⚠")
                cell.textField?.textColor = overlap != nil ? .systemRed : Shortcuts.isChanged(command) ? .systemBlue : Theme.text
                cell.toolTip = overlap
            }
            return cell
        }
        let entry = rows[row]
        if id.rawValue == "on" {
            let box = tableView.makeView(withIdentifier: id, owner: nil) as? NSButton
                ?? NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
            box.identifier = id
            box.tag = row
            box.state = entry.on ? .on : .off
            return box
        }
        let cell = FillCellView.make(tableView, id, font: Theme.font, icon: true)
        cell.textField?.stringValue = entry.entry?.tip ?? "— gap —"
        cell.textField?.textColor = entry.entry == nil ? Theme.dimmed : Theme.text
        cell.imageView?.image = entry.entry.flatMap { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) }
        return cell
    }
}
