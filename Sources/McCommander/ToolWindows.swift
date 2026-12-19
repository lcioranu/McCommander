import AppKit
import SwiftTerm
import McCommanderCore

private func plainCell(_ table: NSTableView, _ id: String, _ text: String, color: NSColor = Theme.text,
                       font: NSFont = Theme.font) -> NSTableCellView {
    let cell = FillCellView.make(table, NSUserInterfaceItemIdentifier(id), font: font)
    cell.textField?.lineBreakMode = .byTruncatingMiddle
    cell.textField?.stringValue = text
    cell.textField?.textColor = color
    return cell
}

private func barButton(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.bezelStyle = .rounded
    return button
}

private func tableInScroll(_ table: NSTableView, columns: [(String, String, CGFloat)]) -> NSScrollView {
    for (id, title, width) in columns {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
        column.title = title
        column.width = width
        column.minWidth = 40
        table.addTableColumn(column)
    }
    table.style = .plain
    table.rowHeight = Theme.rowHeight
    table.usesAlternatingRowBackgroundColors = true
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.borderType = .noBorder
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    return scroll
}

// MARK: - A window that shows a report

final class ReportWindowController: NSWindowController {
    init(title: String, text: String) {
        let window = makeAuxWindow(title: title, size: NSSize(width: 760, height: 480))
        super.init(window: window)
        let (scroll, view) = makeTextView()
        view.string = text
        let content = NSView()
        content.pin(scroll)
        window.contentView = content
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: - Multi-rename

/// Renames the marked files from a pattern, with a preview of every new name.
final class MultiRenameWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private var items: [FileItem]
    private var changes: [MultiRename.Change] = []
    private var lastDone: [(from: URL, to: URL)] = []
    private let onDone: () -> Void

    private let nameField = NSTextField(string: "[N]")
    private let extField = NSTextField(string: "[E]")
    private let searchField = NSTextField(string: "")
    private let replaceField = NSTextField(string: "")
    private let regexBox = NSButton(checkboxWithTitle: "Regular expression", target: nil, action: nil)
    private let caseBox = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private let casePopup = NSPopUpButton()
    private let startField = NSTextField(string: "1")
    private let stepField = NSTextField(string: "1")
    private let digitsField = NSTextField(string: "1")
    private let table = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var renameButton: NSButton!
    private var undoButton: NSButton!

    init(items: [FileItem], onDone: @escaping () -> Void) {
        self.items = items
        self.onDone = onDone
        let window = makeAuxWindow(title: "Multi-Rename", size: NSSize(width: 900, height: 600))
        super.init(window: window)
        build()
        preview()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            return label
        }
        for field in [nameField, extField, searchField, replaceField, startField, stepField, digitsField] {
            field.delegate = self
            field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        }
        for field in [startField, stepField, digitsField] { field.widthAnchor.constraint(equalToConstant: 48).isActive = true }
        for box in [regexBox, caseBox] {
            box.target = self
            box.action = #selector(optionChanged)
        }
        casePopup.addItems(withTitles: ["Letters as they are", "all lower case", "ALL UPPER CASE", "First letter upper case"])
        casePopup.target = self
        casePopup.action = #selector(optionChanged)

        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.spacing = 8
            return stack
        }
        let grid = NSGridView(views: [
            [label("Name:"), nameField, label("Extension:"), extField],
            [label("Search for:"), searchField, label("Replace with:"), replaceField],
            [label("Counter:"), row([wholeLabel("start"), startField, wholeLabel("step"), stepField, wholeLabel("digits"), digitsField]),
             label("Letters:"), row([casePopup, regexBox, caseBox])],
        ])
        grid.columnSpacing = 8
        grid.rowSpacing = 6
        grid.column(at: 1).width = 320
        let hint = NSTextField(wrappingLabelWithString:
            "[N] old name   [N1-5] characters 1 to 5 of it   [E] old extension   [C] counter   "
            + "[Y] [M] [D] [h] [m] [s] date and time of the file.   Example:  Holiday-[C]  or  [Y]-[M]-[D] [N]")
        hint.font = Theme.smallFont
        hint.textColor = Theme.dimmed
        let top = NSStackView(views: [grid, hint])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 8
        top.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12)

        let scroll = tableInScroll(table, columns: [("old", "Old name", 330), ("new", "New name", 330), ("note", "", 200)])
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = false

        renameButton = barButton("Rename", self, #selector(rename))
        renameButton.keyEquivalent = "\r"
        undoButton = barButton("Undo Last Rename", self, #selector(undoRename))
        undoButton.isEnabled = false
        statusLabel.font = Theme.smallFont
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bottom = NSStackView(views: [statusLabel, NSView(), undoButton, barButton("Close", self, #selector(closeWindow)), renameButton])
        bottom.orientation = .horizontal
        bottom.spacing = 10
        bottom.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)

        let content = NSView()
        content.pin(verticalStack([top, scroll, bottom]))
        window?.contentView = content
        window?.initialFirstResponder = nameField
    }

    private var rule: MultiRename.Rule {
        var rule = MultiRename.Rule()
        rule.name = nameField.stringValue
        rule.ext = extField.stringValue
        rule.search = searchField.stringValue
        rule.replace = replaceField.stringValue
        rule.regex = regexBox.state == .on
        rule.caseSensitive = caseBox.state == .on
        rule.letterCase = MultiRename.LetterCase(rawValue: casePopup.indexOfSelectedItem) ?? .unchanged
        rule.counterStart = Int(startField.stringValue) ?? 1
        rule.counterStep = Int(stepField.stringValue) ?? 1
        rule.counterDigits = min(max(Int(digitsField.stringValue) ?? 1, 1), 12)
        return rule
    }

    private func preview() {
        changes = MultiRename.plan(items, rule: rule)
        table.reloadData()
        let changing = changes.filter { $0.changes && $0.problem == nil }.count
        let problems = changes.filter { $0.problem != nil }.count
        statusLabel.stringValue = "\(items.count) item(s): \(changing) get a new name"
            + (problems > 0 ? ", \(problems) cannot be renamed" : "")
        statusLabel.textColor = problems > 0 ? .systemRed : Theme.text
        renameButton.isEnabled = changing > 0 && problems == 0
    }

    func controlTextDidChange(_ obj: Notification) { preview() }
    @objc private func optionChanged() { preview() }
    @objc private func closeWindow() { window?.performClose(nil) }

    @objc private func rename() {
        let result = MultiRename.apply(changes)
        lastDone = result.done
        undoButton.isEnabled = !lastDone.isEmpty
        finish(result.failures, renamed: result.done.map { ($0.from, $0.to) })
    }

    @objc private func undoRename() {
        let failures = MultiRename.undo(lastDone)
        let back = lastDone.map { ($0.to, $0.from) }
        lastDone = []
        undoButton.isEnabled = false
        finish(failures, renamed: back)
    }

    /// Carries on with the files under their new names, so a second pass can follow.
    private func finish(_ failures: [(name: String, message: String)], renamed: [(URL, URL)]) {
        let moved = Dictionary(renamed.map { ($0.0.path, $0.1) }, uniquingKeysWith: { first, _ in first })
        let failed = Set(failures.map(\.name))
        items = items.map { item in
            guard let now = moved[item.url.path], !failed.contains(item.name) else { return item }
            return DirectoryLister.item(atPath: now.path) ?? item
        }
        onDone()
        preview()
        if !failures.isEmpty {
            Dialogs.error("\(failures.count) file(s) were not renamed",
                          failures.prefix(12).map { "\($0.name): \($0.message)" }.joined(separator: "\n"))
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { changes.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, changes.indices.contains(row) else { return nil }
        let change = changes[row]
        switch id {
        case "old": return plainCell(tableView, id, change.oldName)
        case "new": return plainCell(tableView, id, change.newName,
                                     color: change.problem != nil ? .systemRed : (change.changes ? .systemBlue : Theme.dimmed))
        default: return plainCell(tableView, id, change.problem ?? "", color: .systemRed)
        }
    }
}

/// A label that is never cut short to make room for the field next to it.
private func wholeLabel(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    return label
}

// MARK: - Folder tree

/// The folder tree shown inside a panel, left of the file list. Moving in it shows that folder in the list.
final class FolderTreeView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class Node {
        let url: URL
        let name: String
        private var loaded: [Node]?
        init(url: URL, name: String) {
            self.url = url
            self.name = name
        }

        var children: [Node] {
            if let loaded { return loaded }
            let items = (try? DirectoryLister.list(url, showHidden: Settings.showHidden)) ?? []
            let folders = items.filter { $0.isBrowsable }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { Node(url: $0.url, name: $0.name) }
            loaded = folders
            return folders
        }

        /// Reads the folder again and keeps the nodes of the folders that are still there.
        func refresh() {
            guard let old = loaded else { return }
            loaded = nil
            let known = Dictionary(old.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            let fresh = children.map { known[$0.name] ?? $0 }
            let names = Set(fresh.map(\.name))
            // Hidden folders that were added to show the way stay while they exist.
            let kept = old.filter { !names.contains($0.name) && FileManager.default.fileExists(atPath: $0.url.path) }
            loaded = (fresh + kept).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        /// Adds a folder the list leaves out (a hidden one), so the tree can show the way to it.
        func add(_ name: String) -> Node? {
            let child = url.appendingPathComponent(name, isDirectory: true)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: child.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
            let node = Node(url: child, name: name)
            var list = children
            let at = list.firstIndex { $0.name.localizedStandardCompare(name) == .orderedDescending } ?? list.count
            list.insert(node, at: at)
            loaded = list
            return node
        }
    }

    private let outline = KeyOutlineView()
    private let root = Node(url: URL(fileURLWithPath: "/"), name: "/")
    private var syncing = false
    private var pending: DispatchWorkItem?

    /// The folder the cursor moved to.
    var onPick: ((URL) -> Void)?
    /// Enter, Tab or Escape: back to the file list.
    var onLeave: (() -> Void)?
    var onFocus: (() -> Void)? {
        get { outline.onFocus }
        set { outline.onFocus = newValue }
    }

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.width = 600
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .plain
        outline.rowHeight = Theme.rowHeight
        outline.indentationPerLevel = 12
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .noColumnAutoresizing
        outline.dataSource = self
        outline.delegate = self
        outline.keyHandler = { [weak self] event in
            guard [36, 76, 48, 53].contains(event.keyCode) else { return false }
            self?.pickNow()
            self?.onLeave?()
            return true
        }
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        pin(scroll)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func focusTree() { window?.makeFirstResponder(outline) }

    var hasFocus: Bool { window?.firstResponder === outline }

    private var selectedURL: URL? { (outline.item(atRow: outline.selectedRow) as? Node)?.url }

    /// Opens the tree down to `url` and puts the cursor there, without telling the panel.
    func reveal(_ url: URL) {
        let target = url.standardizedFileURL
        if selectedURL == target { return }
        syncing = true
        defer { syncing = false }
        var node = root
        for part in target.pathComponents.dropFirst() {
            var next = node.children.first { $0.name == part }
            if next == nil {
                node.refresh()
                next = node.children.first { $0.name == part } ?? node.add(part)
                outline.reloadItem(node === root ? nil : node, reloadChildren: true)
            }
            outline.expandItem(node === root ? nil : node)
            guard let next else { break }
            node = next
        }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        let visible = outline.rows(in: outline.visibleRect)
        if !visible.contains(row) {
            outline.scrollRowToVisible(min(row + 8, outline.numberOfRows - 1))
            outline.scrollRowToVisible(max(row - 4, 0))
        }
    }

    private func pickNow() {
        pending?.cancel()
        pending = nil
        if let url = selectedURL { onPick?(url) }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !syncing else { return }
        // A short wait, so that holding an arrow key does not read every folder on the way.
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pickNow() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        (notification.userInfo?["NSObject"] as? Node)?.refresh()
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? Node) ?? root).children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Node) ?? root).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { true }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let cell = FillCellView.make(outlineView, NSUserInterfaceItemIdentifier("name"), font: Theme.font, icon: true)
        cell.textField?.stringValue = node.name
        cell.imageView?.image = NSWorkspace.shared.icon(for: .folder)
        return cell
    }
}

// MARK: - Background transfers

/// Copies and moves that run in the background, with pause and stop.
final class TransferCenter: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = TransferCenter()

    final class Job {
        let title: String
        let operation: FileOperation
        var progress = FileOperation.Progress()
        var finished = false
        var result = ""
        init(title: String, operation: FileOperation) {
            self.title = title
            self.operation = operation
        }
    }

    private(set) var jobs: [Job] = []
    private let table = NSTableView()
    private var pauseButton: NSButton!
    private var stopButton: NSButton!

    var running: Int { jobs.filter { !$0.finished }.count }

    private init() {
        let window = makeAuxWindow(title: "Background Transfers", size: NSSize(width: 760, height: 320))
        super.init(window: window)
        let scroll = tableInScroll(table, columns: [("title", "Transfer", 250), ("state", "Progress", 200), ("file", "File", 290)])
        table.dataSource = self
        table.delegate = self
        pauseButton = barButton("Pause", self, #selector(togglePause))
        stopButton = barButton("Stop", self, #selector(stop))
        let bottom = NSStackView(views: [pauseButton, stopButton, NSView(), barButton("Clear Finished", self, #selector(clearFinished))])
        bottom.orientation = .horizontal
        bottom.spacing = 10
        bottom.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)
        let content = NSView()
        content.pin(verticalStack([scroll, bottom]))
        window.contentView = content
        updateButtons()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func add(_ job: Job) {
        jobs.append(job)
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: jobs.count - 1), byExtendingSelection: false)
        updateButtons()
        showWindow(nil)
    }

    func update(_ job: Job, _ progress: FileOperation.Progress) {
        job.progress = progress
        refresh(job)
    }

    func finish(_ job: Job, _ outcome: FileOperation.Outcome) {
        job.finished = true
        job.result = outcome.cancelled ? "Stopped" : (outcome.failures.isEmpty ? "Done" : "Done, \(outcome.failures.count) not copied")
        refresh(job)
        updateButtons()
    }

    private func refresh(_ job: Job) {
        guard let row = jobs.firstIndex(where: { $0 === job }) else { return }
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<3))
    }

    private var selected: Job? { jobs.indices.contains(table.selectedRow) ? jobs[table.selectedRow] : nil }

    private func updateButtons() {
        let job = selected
        let active = job != nil && job?.finished == false
        pauseButton.isEnabled = active
        stopButton.isEnabled = active
        pauseButton.title = job?.operation.isPaused == true ? "Resume" : "Pause"
    }

    @objc private func togglePause() {
        guard let job = selected, !job.finished else { return }
        job.operation.isPaused.toggle()
        refresh(job)
        updateButtons()
    }

    @objc private func stop() {
        guard let job = selected, !job.finished else { return }
        job.operation.cancel()
    }

    @objc private func clearFinished() {
        jobs.removeAll(where: \.finished)
        table.reloadData()
        updateButtons()
    }

    func stopAll() {
        for job in jobs where !job.finished { job.operation.cancel() }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { jobs.count }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, jobs.indices.contains(row) else { return nil }
        let job = jobs[row]
        switch id {
        case "title": return plainCell(tableView, id, job.title)
        case "state":
            var text = job.result
            if !job.finished {
                let p = job.progress
                let percent = p.bytesTotal > 0 ? Int(Double(p.bytesDone) / Double(p.bytesTotal) * 100) : 0
                text = (job.operation.isPaused ? "Paused at " : "") + "\(percent)%  \(Format.size(p.bytesDone)) of \(Format.size(p.bytesTotal))"
            }
            return plainCell(tableView, id, text, color: job.finished ? Theme.dimmed : Theme.text)
        default: return plainCell(tableView, id, job.finished ? "" : (job.progress.currentPath as NSString).lastPathComponent)
        }
    }
}

// MARK: - Terminal window

/// A terminal in a window of its own: one detached from a panel, or a new one.
final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    private let terminal: LocalProcessTerminalView
    private let watcher: TerminalWatcher
    private var ended = false

    init(terminal: LocalProcessTerminalView, watcher: TerminalWatcher) {
        self.terminal = terminal
        self.watcher = watcher
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 540),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Terminal"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        terminal.translatesAutoresizingMaskIntoConstraints = true
        terminal.frame = window.contentView?.bounds ?? .zero
        terminal.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(terminal)
        window.initialFirstResponder = terminal
        watcher.ended = { [weak self] in
            self?.ended = true
            self?.window?.close()
        }
        watcher.titleChanged = { [weak self] title in
            self?.window?.title = title.isEmpty ? "Terminal" : title + " — Terminal"
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        watcher.ended = {}
        if !ended { terminal.terminate() }
    }
}
