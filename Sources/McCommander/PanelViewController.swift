import AppKit
import McCommanderCore
import Quartz
import SwiftTerm

protocol PanelDelegate: AnyObject {
    func panelDidBecomeActive(_ panel: PanelViewController)
    func panelDidChangeDirectory(_ panel: PanelViewController)
    func panelCursorDidChange(_ panel: PanelViewController)
    func panelRequestsSwitch(_ panel: PanelViewController)
    func panel(_ panel: PanelViewController, typed text: String)
    func panelPressedEscape(_ panel: PanelViewController)
    func panelInsertNameIntoCommandLine(_ panel: PanelViewController)
    func panel(_ panel: PanelViewController, droppedURLs urls: [URL], move: Bool)
    func panel(_ panel: PanelViewController, openInOtherPanel url: URL)
    func panelContextMenu(_ panel: PanelViewController) -> NSMenu?
    func panelRequestsMaskDialog(_ panel: PanelViewController, select: Bool)
    func panelRequestsHotlist(_ panel: PanelViewController)
    func panelRequestsDelete(_ panel: PanelViewController)
    /// The "=" button: this panel should show the folder of the other panel.
    func panelRequestsMatch(_ panel: PanelViewController)
    /// Enter on a file that is inside an archive or on a server.
    func panel(_ panel: PanelViewController, openVirtual item: FileItem)
}

final class TabState {
    var url: URL
    var sort = SortSpec()
    var back: [URL] = []
    var forward: [URL] = []
    /// Branch view: the list shows the files of all subfolders, not the folders.
    var branch = false

    init(url: URL) { self.url = url }
}

/// One of the two file panels: drive bar, tabs, path line, file list and status line.
final class PanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
    NSMenuDelegate {
    weak var delegate: PanelDelegate?
    let side: String

    private(set) var tabs: [TabState]
    private(set) var tabIndex: Int
    private var tab: TabState { tabs[tabIndex] }
    var currentURL: URL { tab.url }
    /// Whether the panel shows a folder on disk, inside an archive or on a server.
    private(set) var location: Location = .local(URL(fileURLWithPath: "/"))
    /// A real folder to run commands in: the folder itself, the folder of the archive, or the home folder.
    var workingDirectory: URL {
        switch location {
        case .local: return tab.url
        case .archive(let file, _): return file.deletingLastPathComponent()
        case .remote: return FileManager.default.homeDirectoryForCurrentUser
        }
    }
    var sort: SortSpec { tab.sort }
    var isBranchView: Bool { tab.branch }

    /// Switches between the folder as it is and one list of all files below it.
    func toggleBranchView() {
        tab.branch.toggle()
        show(tab.url)
    }

    /// The most files a branch view lists. More would make the list slow without being useful.
    static let branchLimit = 200_000

    private static func branchList(_ root: URL, hidden: Bool) -> [FileItem] {
        var found: [FileItem] = []
        var waiting: [(URL, String)] = [(root, "")]
        while let (folder, prefix) = waiting.popLast(), found.count < branchLimit {
            guard let list = try? DirectoryLister.list(folder, showHidden: hidden) else { continue }
            for item in list {
                if item.isBrowsable && !item.isSymlink {
                    waiting.append((item.url, prefix + item.name + "/"))
                } else if prefix.isEmpty {
                    found.append(item)
                } else {
                    found.append(FileItem(url: item.url, name: prefix + item.name, isDirectory: item.isDirectory,
                                          isSymlink: item.isSymlink, isPackage: item.isPackage, isHidden: item.isHidden,
                                          size: item.size, modified: item.modified, mode: item.mode))
                }
            }
        }
        return found
    }

    private(set) var items: [FileItem] = []
    private(set) var marked = Set<String>()
    private var folderSizes: [String: Int64] = [:]
    private var isActive = false
    private var generation = 0
    private var watcher: DirectoryWatcher?
    private var quickSearch = ""
    private var volumes: [URL] = []
    private var cloudFolders: [CloudFolder] = []

    /// The file list. It also holds the cursor (the selected row) while the brief or thumbnail view is shown.
    let tableView = FileTableView()
    private let grid = FileGridView()
    private(set) var viewMode: ViewMode
    /// The view that shows the files now.
    private var fileView: NSView { viewMode == .full ? tableView : grid }
    /// Values of the columns that are read per file, by file name.
    private var extras: [String: [String: PanelColumn.Value]] = [:]
    private let extrasQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let scrollView = NSScrollView()
    private let driveStack = NSStackView()
    private let freeLabel = NSTextField(labelWithString: "")
    private let tabControl = NSSegmentedControl()
    private let header = ColorView()
    private let pathField = PathField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var previewView: QLPreviewView?
    private var previewBacking: NSView?
    private var pagePreview: PageView?
    private var codePreview: CodePreviewView?
    /// The file shown in the preview, while this panel shows one. Its path is the link in the path line.
    private var previewURL: URL?
    private var terminal: LocalProcessTerminalView?
    private var terminalWatcher: TerminalWatcher?
    var showsTerminal: Bool { terminal != nil }
    var terminalHasFocus: Bool {
        guard let terminal, let responder = view.window?.firstResponder as? NSView else { return false }
        return responder === terminal || responder.isDescendant(of: terminal)
    }
    /// Called when the shell in the terminal ends by itself (exit, ⌃D).
    var onTerminalEnded: (() -> Void)?
    private let split = NSSplitView()
    private var treeView: FolderTreeView?
    var showsTree: Bool { treeView != nil }

    init(side: String) {
        self.side = side
        let saved = Settings.tabs(side)
        var states = saved.paths.map { TabState(url: URL(fileURLWithPath: $0, isDirectory: true)) }
        if states.isEmpty { states = [TabState(url: FileManager.default.homeDirectoryForCurrentUser)] }
        tabs = states
        tabIndex = min(max(saved.index, 0), states.count - 1)
        viewMode = Settings.viewMode(side)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - View

    override func loadView() {
        // Drive bar
        driveStack.orientation = .horizontal
        driveStack.spacing = 2
        // In a narrow panel the free-space text gives way before the buttons do.
        driveStack.setClippingResistancePriority(.init(400), for: .horizontal)
        freeLabel.font = Theme.smallFont
        freeLabel.textColor = Theme.dimmed
        freeLabel.lineBreakMode = .byTruncatingTail
        freeLabel.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        let driveRow = NSStackView(views: [driveStack, NSView(), freeLabel])
        driveRow.orientation = .horizontal
        driveRow.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 6)
        driveRow.heightAnchor.constraint(equalToConstant: 24).isActive = true

        // Tabs
        tabControl.segmentStyle = .texturedSquare
        tabControl.trackingMode = .selectOne
        tabControl.controlSize = .small
        tabControl.font = Theme.smallFont
        tabControl.target = self
        tabControl.action = #selector(tabClicked)
        let tabRow = NSStackView(views: [tabControl, NSView()])
        tabRow.orientation = .horizontal
        tabRow.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 2, right: 4)

        // Path line
        pathField.font = NSFont.boldSystemFont(ofSize: 12)
        pathField.lineBreakMode = .byTruncatingHead
        pathField.delegate = self
        pathField.focusRingType = .none
        pathField.onClick = { [weak self] in
            guard let self else { return }
            // While a file is previewed the path line is a link to that file.
            if let file = self.previewURL { NSWorkspace.shared.open(file) } else { self.beginPathEdit() }
        }
        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathField.setContentHuggingPriority(.init(1), for: .horizontal)
        let hot = smallButton("★", tooltip: "Directory hotlist (⌃D)", target: self, action: #selector(hotlistClicked))
        let history = smallButton("▾", tooltip: "History (⌥↓)", target: self, action: #selector(historyClicked))
        let headerRow = NSStackView(views: [pathField, hot, history])
        headerRow.orientation = .horizontal
        headerRow.spacing = 2
        headerRow.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 4)
        header.pin(headerRow)
        header.heightAnchor.constraint(equalToConstant: 22).isActive = true

        // File list
        buildColumns()
        let columnMenu = NSMenu()
        columnMenu.delegate = self
        tableView.headerView?.menu = columnMenu
        tableView.style = .plain
        tableView.rowHeight = Theme.rowHeight
        tableView.intercellSpacing = NSSize(width: 6, height: 0)
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = false
        tableView.allowsTypeSelect = false
        tableView.allowsColumnReordering = true
        tableView.backgroundColor = Theme.background
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.focusRingType = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        tableView.keyHandler = { [weak self] in self?.handleKey($0) ?? false }
        tableView.onFocus = { [weak self] in
            guard let self else { return }
            self.delegate?.panelDidBecomeActive(self)
        }
        tableView.onPaintMark = { [weak self] in self?.paintMark(row: $0, on: $1) }
        tableView.onMarkRange = { [weak self] in self?.markRange(to: $0, includingTarget: true) }
        tableView.isRowMarked = { [weak self] in
            guard let self, self.items.indices.contains($0) else { return false }
            return self.marked.contains(self.items[$0].name)
        }
        tableView.contextMenuProvider = { [weak self] in
            guard let self else { return nil }
            return self.delegate?.panelContextMenu(self)
        }
        tableView.onSelectAll = { [weak self] in self?.markAll(true) }
        tableView.onCopy = { [weak self] in self?.copyToPasteboard() }
        tableView.onPaste = { [weak self] in self?.pasteFromPasteboard() }

        grid.keyHandler = tableView.keyHandler
        grid.onFocus = tableView.onFocus
        grid.onPaintMark = tableView.onPaintMark
        grid.onMarkRange = tableView.onMarkRange
        grid.contextMenuProvider = tableView.contextMenuProvider
        grid.onSelectAll = tableView.onSelectAll
        grid.onCopy = tableView.onCopy
        grid.onPaste = tableView.onPaste
        grid.onSelect = { [weak self] in self?.selectRow($0) }
        grid.onOpen = { [weak self] in self?.openCursor() }
        grid.isMarked = { [weak self] in self?.marked.contains($0.name) ?? false }
        grid.dragItem = { [weak self] in self?.dragURL($0) }
        grid.dropOperation = { [weak self] in self?.dropOperation($0) ?? [] }
        grid.onDrop = { [weak self] in self?.acceptDrop($0) ?? false }
        grid.registerForDraggedTypes([.fileURL])
        grid.setAccessibilityLabel("Files")
        grid.mode = viewMode

        scrollView.documentView = fileView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = viewMode != .thumbnails
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        // Status line
        statusLabel.font = Theme.smallFont
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let statusRow = NSView()
        statusRow.pin(statusLabel, insets: NSEdgeInsets(top: 3, left: 6, bottom: 3, right: 6))

        // The file list, with room for the folder tree on its left.
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(scrollView)
        split.setContentHuggingPriority(.defaultLow, for: .vertical)
        split.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let stack = verticalStack([driveRow, tabRow, header, split, statusRow])
        view = stack
        tabRowView = tabRow
    }

    private var tabRowView: NSView?

    override func viewDidLoad() {
        super.viewDidLoad()
        rebuildDriveBar()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
        // A cloud account added or removed in its own app shows when you come back to McCommander.
        NotificationCenter.default.addObserver(self, selector: #selector(volumesChanged),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: Theme.changed, object: nil)
        applyActiveStyle()
        updateTabs()
        show(tab.url)
        if UserDefaults.standard.bool(forKey: "tree." + side) { setTree(true, focus: false) }
    }

    // MARK: - View modes, columns, colours

    /// Shows the files as a list with columns, as short columns of names, or as thumbnails.
    func setViewMode(_ mode: ViewMode) {
        guard mode != viewMode else { return }
        let hadFocus = view.window?.firstResponder === fileView
        viewMode = mode
        Settings.setViewMode(side, mode)
        if mode != .full { grid.mode = mode }
        scrollView.hasHorizontalScroller = mode != .thumbnails
        scrollView.documentView = fileView
        filesChanged()
        if hadFocus { view.window?.makeFirstResponder(fileView) }
        selectRow(tableView.selectedRow)
    }

    /// Shows `items` again in whichever view is in use.
    private func filesChanged() {
        tableView.reloadData()
        grid.items = viewMode == .full ? [] : items
    }

    @objc private func themeChanged() {
        let row = tableView.selectedRow
        tableView.rowHeight = Theme.rowHeight
        tableView.backgroundColor = Theme.background
        filesChanged()
        grid.themeChanged()
        selectRow(row)
        applyActiveStyle()
        updateHeader()
        updateStatus()
        terminal?.font = Theme.textFont
    }

    private var showsExtColumn = true

    private func buildColumns() {
        let ids = ["name"] + Settings.columns(side).filter { PanelColumn.find($0) != nil }
        showsExtColumn = ids.contains("ext")
        let widths = Settings.columnWidths(side)
        for old in tableView.tableColumns { tableView.removeTableColumn(old) }
        for id in ids {
            let known = PanelColumn.find(id)
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = known?.title ?? "Name"
            column.minWidth = id == "name" ? 80 : 30
            column.width = widths[id].map { CGFloat($0) } ?? known?.width ?? 240
            column.resizingMask = id == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            if SortKey(rawValue: id) != nil {
                column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: id == "name" || id == "ext")
            }
            tableView.addTableColumn(column)
        }
    }

    private func saveColumnWidths() {
        var widths = Settings.columnWidths(side)
        for column in tableView.tableColumns where column.identifier.rawValue != "name" {
            widths[column.identifier.rawValue] = Double(column.width)
        }
        Settings.setColumnWidths(side, widths)
    }

    private func setColumns(_ ids: [String]?) {
        if ids == nil { Settings.setColumnWidths(side, nil) } else { saveColumnWidths() }
        Settings.setColumns(side, ids)
        extras.removeAll()
        let row = tableView.selectedRow
        buildColumns()
        tableView.sizeLastColumnToFit()
        tableView.tile()
        filesChanged()
        selectRow(row)
    }

    /// The menu of the column titles.
    func menuNeedsUpdate(_ menu: NSMenu) { fillColumnMenu(menu) }

    private func fillColumnMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let shown = Settings.columns(side)
        for column in PanelColumn.all {
            let item = menu.addItem(withTitle: column.name, action: #selector(columnPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.id
            item.state = shown.contains(column.id) ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Standard Columns", action: #selector(standardColumns), keyEquivalent: "").target = self
    }

    func showColumnMenu() {
        let menu = NSMenu()
        fillColumnMenu(menu)
        popUp(menu)
    }

    @objc private func columnPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var ids = Settings.columns(side)
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        setColumns(ids)
    }

    @objc private func standardColumns() { setColumns(nil) }

    /// The name stays first; the others can be dragged.
    func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
        columnIndex != 0 && newColumnIndex != 0
    }

    func tableViewColumnDidMove(_ notification: Notification) {
        Settings.setColumns(side, tableView.tableColumns.map(\.identifier.rawValue).filter { $0 != "name" })
    }

    /// Reads the extra columns of one file in the background and shows them when they are there.
    private func loadExtras(_ item: FileItem) {
        let ids = tableView.tableColumns.map(\.identifier.rawValue).filter { PanelColumn.find($0)?.isExtra == true }
        extras[item.name] = [:]
        let token = generation
        extrasQueue.addOperation { [weak self] in
            let values = PanelColumn.values(ids, of: item)
            DispatchQueue.main.async {
                guard let self, token == self.generation, !values.isEmpty else { return }
                self.extras[item.name] = values
                if let row = self.items.firstIndex(where: { $0.name == item.name }) { self.refreshRow(row) }
            }
        }
    }

    // MARK: - Folder tree

    /// Shows or hides the folder tree left of the file list.
    func toggleTree() {
        setTree(!showsTree, focus: true)
        UserDefaults.standard.set(showsTree, forKey: "tree." + side)
    }

    private func setTree(_ on: Bool, focus wantsFocus: Bool) {
        if !on {
            let hadFocus = treeView?.hasFocus ?? false
            treeView?.removeFromSuperview()
            treeView = nil
            if hadFocus || wantsFocus { focus() }
            return
        }
        guard treeView == nil else { return }
        let tree = FolderTreeView()
        tree.onPick = { [weak self] url in
            guard let self, url != self.tab.url else { return }
            self.navigate(to: url)
        }
        tree.onLeave = { [weak self] in self?.focus() }
        tree.onFocus = { [weak self] in
            guard let self else { return }
            self.delegate?.panelDidBecomeActive(self)
        }
        split.insertArrangedSubview(tree, at: 0)
        treeView = tree
        split.layoutSubtreeIfNeeded()
        let saved = UserDefaults.standard.double(forKey: "treeWidth." + side)
        split.setPosition(saved > 80 ? saved : min(240, max(split.bounds.width * 0.35, 120)), ofDividerAt: 0)
        if case .local = location { tree.reveal(tab.url) }
        if wantsFocus { tree.focusTree() }
    }

    @objc private func volumesChanged() { rebuildDriveBar() }

    private func rebuildDriveBar() {
        driveStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey],
                                                        options: [.skipHiddenVolumes]) ?? []
        for (index, volume) in volumes.enumerated() {
            var name = (try? volume.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? volume.lastPathComponent
            if name.count > 16 { name = String(name.prefix(15)) + "…" }
            let button = smallButton(name, tooltip: volume.path, target: self, action: #selector(volumeClicked))
            button.tag = index
            button.image = NSImage(systemSymbolName: "externaldrive", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            driveStack.addArrangedSubview(button)
        }
        // Cloud accounts that their own app shows as a folder (Google Drive, OneDrive, iCloud Drive).
        cloudFolders = CloudFolder.all()
        for (index, folder) in cloudFolders.enumerated() {
            var name = folder.name
            if name.count > 24 { name = String(name.prefix(23)) + "…" }
            let button = smallButton(name, tooltip: folder.url.path, target: self, action: #selector(cloudFolderClicked))
            button.tag = index
            button.image = NSImage(systemSymbolName: "cloud", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            driveStack.addArrangedSubview(button)
        }
        driveStack.addArrangedSubview(smallButton("~", tooltip: "Home folder", target: self, action: #selector(goHome)))
        driveStack.addArrangedSubview(smallButton("/", tooltip: "Root folder (⌃\\)", target: self, action: #selector(goRoot)))
        driveStack.addArrangedSubview(smallButton("..", tooltip: "Parent folder (⌫)", target: self, action: #selector(goParent)))
        driveStack.addArrangedSubview(smallButton("=", tooltip: "Match the other side: show the other panel's folder here",
                                                  target: self, action: #selector(matchOtherSide)))
    }

    @objc private func matchOtherSide() { delegate?.panelRequestsMatch(self) }

    @objc private func cloudFolderClicked(_ sender: NSButton) {
        guard cloudFolders.indices.contains(sender.tag) else { return }
        navigate(to: cloudFolders[sender.tag].url)
        focus()
    }

    @objc private func volumeClicked(_ sender: NSButton) {
        guard volumes.indices.contains(sender.tag) else { return }
        navigate(to: volumes[sender.tag])
        focus()
    }

    // MARK: - Loading

    func navigate(to url: URL, select name: String? = nil) {
        show(url.standardizedFileURL, select: name)
    }

    /// Reads the current directory again and keeps cursor and marks.
    func reload() {
        show(tab.url, keep: true)
    }

    private func show(_ url: URL, select: String? = nil, keep: Bool = false, record: Bool = true) {
        generation += 1
        let token = generation
        let hidden = Settings.showHidden
        let sort = tab.sort
        if url != tab.url { tab.branch = false }
        let branch = tab.branch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let place = Location.resolve(directory: url)
            let result = Result {
                DirectoryLister.sort(branch && place.isLocal ? Self.branchList(url, hidden: hidden)
                                         : try VirtualLister.list(url, showHidden: hidden), by: sort)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation else { return }
                switch result {
                case .success(let list):
                    self.location = place
                    self.apply(list, url: url, select: select, keep: keep, record: record)
                case .failure(let error):
                    self.loadFailed(url, error: error, keep: keep)
                }
            }
        }
    }

    private func loadFailed(_ url: URL, error: Error, keep: Bool) {
        if case .remote = Location.resolve(directory: url) {
            // A server that stopped answering: say so once and go back to a folder on disk.
            let wasThere = url == tab.url && !items.isEmpty
            if !keep || wasThere { Dialogs.error("Cannot open “\(url.path)”", error.localizedDescription) }
            if keep || items.isEmpty { show(FileManager.default.homeDirectoryForCurrentUser) }
            else { delegate?.panelDidChangeDirectory(self) }
            return
        }
        if keep || items.isEmpty {
            // The directory went away, or the saved start directory no longer exists: go to the nearest one that does.
            var candidate = url.deletingLastPathComponent()
            while candidate.path != "/" && !FileManager.default.isReadableFile(atPath: candidate.path) {
                candidate = candidate.deletingLastPathComponent()
            }
            if candidate.path == url.path { return }
            show(candidate)
        } else {
            NSSound.beep()
            Dialogs.error("Cannot open “\(url.lastPathComponent)”", error.localizedDescription)
            delegate?.panelDidChangeDirectory(self)
        }
    }

    private func apply(_ list: [FileItem], url: URL, select: String?, keep: Bool, record: Bool) {
        let previous = tab.url
        let changed = previous != url
        if changed && record && !items.isEmpty {
            tab.back.append(previous)
            if tab.back.count > 50 { tab.back.removeFirst() }
            tab.forward.removeAll()
        }
        tab.url = url
        let oldCursor = cursorItem?.name
        let oldRow = tableView.selectedRow
        var all = list
        if url.path != "/" { all.insert(FileItem.parent(of: url), at: 0) }
        items = all
        if keep && !changed {
            let names = Set(all.map(\.name))
            marked.formIntersection(names)
            folderSizes = folderSizes.filter { names.contains($0.key) }
        } else {
            marked.removeAll()
            folderSizes.removeAll()
            quickSearch = ""
        }
        extrasQueue.cancelAllOperations()
        extras.removeAll()
        filesChanged()
        let wanted = select ?? (keep ? oldCursor : nil)
        var row = wanted.flatMap { name in items.firstIndex { $0.name == name } }
        if row == nil { row = keep ? min(max(oldRow, 0), items.count - 1) : 0 }
        selectRow(row ?? 0)
        updateHeader()
        updateStatus()
        updateTabs()
        syncSortIndicator()
        if case .local = location { treeView?.reveal(url) }
        if changed || watcher == nil {
            watcher = DirectoryWatcher(url: url) { [weak self] in self?.reload() }
        }
        if changed || !keep { delegate?.panelDidChangeDirectory(self) }
        delegate?.panelCursorDidChange(self)
    }

    // MARK: - Cursor and marks

    var cursorItem: FileItem? {
        let row = tableView.selectedRow
        return items.indices.contains(row) ? items[row] : nil
    }

    /// The marked items, or the item under the cursor when nothing is marked.
    func operationItems() -> [FileItem] {
        if !marked.isEmpty { return items.filter { marked.contains($0.name) } }
        if let item = cursorItem, !item.isParent { return [item] }
        return []
    }

    func selectRow(_ row: Int) {
        guard !items.isEmpty else { return }
        let clamped = min(max(row, 0), items.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: clamped), byExtendingSelection: false)
        tableView.scrollRowToVisible(clamped)
        grid.cursor = clamped
        if viewMode != .full { grid.scrollToCursor() }
    }

    func selectItem(named name: String) {
        if let row = items.firstIndex(where: { $0.name == name }) { selectRow(row) }
    }

    func toggleMark(row: Int) {
        guard items.indices.contains(row), !items[row].isParent else { return }
        let name = items[row].name
        if marked.contains(name) { marked.remove(name) } else { marked.insert(name) }
        refreshRow(row)
        updateStatus()
    }

    /// Marks or unmarks one row and puts the cursor on it: a step of a drag that marks.
    func paintMark(row: Int, on: Bool) {
        guard items.indices.contains(row) else { return }
        if !items[row].isParent, marked.contains(items[row].name) != on { toggleMark(row: row) }
        selectRow(row)
    }

    /// Marks the rows from the cursor to `row` and moves the cursor there. A click marks the row it lands on.
    /// A key leaves it for the next press, as Shift+arrow does, unless it is the first or last row.
    func markRange(to row: Int, includingTarget: Bool) {
        guard !items.isEmpty else { return }
        let target = min(max(row, 0), items.count - 1)
        let from = max(tableView.selectedRow, 0)
        let atEdge = target == 0 || target == items.count - 1
        for index in min(from, target)...max(from, target)
        where !items[index].isParent && (index != target || includingTarget || atEdge || from == target) {
            marked.insert(items[index].name)
        }
        marksChanged()
        selectRow(target)
    }

    /// Marks or unmarks the files with the same extension as the one under the cursor.
    func markSameExtension(_ on: Bool) {
        guard let item = cursorItem, !item.isParent else { return NSSound.beep() }
        let ext = item.url.pathExtension.lowercased()
        for other in items where !other.isParent && !other.isBrowsable && other.url.pathExtension.lowercased() == ext {
            if on { marked.insert(other.name) } else { marked.remove(other.name) }
        }
        marksChanged()
    }

    func markAll(_ on: Bool) {
        marked = on ? Set(items.filter { !$0.isParent }.map(\.name)) : []
        marksChanged()
    }

    func invertMarks() {
        marked = Set(items.filter { !$0.isParent && !marked.contains($0.name) }.map(\.name))
        marksChanged()
    }

    /// Marks or unmarks the files that match a mask such as `*.txt`. Folders are left alone, as in other commanders.
    func mark(matching mask: String, select: Bool) {
        let matcher = WildcardMask(mask)
        for item in items where !item.isParent && !item.isBrowsable && matcher.matches(item.name) {
            if select { marked.insert(item.name) } else { marked.remove(item.name) }
        }
        marksChanged()
    }

    func setMarks(_ names: Set<String>) {
        marked = names
        marksChanged()
    }

    private func marksChanged() {
        tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<items.count),
                             columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
        grid.needsDisplay = true
        updateStatus()
    }

    private func refreshRow(_ row: Int) {
        tableView.reloadData(forRowIndexes: IndexSet(integer: row),
                             columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
        grid.redraw(row)
    }

    private func measureFolder(row: Int) {
        guard location.isLocal, items.indices.contains(row), items[row].isDirectory, !items[row].isParent else { return }
        let item = items[row]
        let token = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let size = FileOperation.measure(item.url).bytes
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.generation else { return }
                self.folderSizes[item.name] = size
                if let now = self.items.firstIndex(where: { $0.name == item.name }) { self.refreshRow(now) }
                self.updateStatus()
            }
        }
    }

    // MARK: - Navigation

    func openCursor(enterPackages: Bool = false) {
        guard let item = cursorItem else { return }
        if item.isParent {
            goParent()
        } else if item.isBrowsable || (item.isDirectory && enterPackages) {
            navigate(to: item.url)
        } else if location.isLocal {
            // An archive opens like a folder.
            if Archiver.isBrowsable(item.url) { navigate(to: item.url) } else { NSWorkspace.shared.open(item.url) }
        } else if case .remote = location, item.isSymlink {
            // A link on a server may point to a folder; when it does not, the error says so.
            navigate(to: item.url)
        } else {
            delegate?.panel(self, openVirtual: item)
        }
    }

    @objc func goParent() {
        guard tab.url.path != "/" else { return }
        if case .remote(_, let path) = location, path == "/" { return goHome() }
        navigate(to: tab.url.deletingLastPathComponent(), select: tab.url.lastPathComponent)
    }

    @objc func goRoot() { navigate(to: URL(fileURLWithPath: "/")) }
    @objc func goHome() { navigate(to: FileManager.default.homeDirectoryForCurrentUser) }

    func goBack() {
        guard let url = tab.back.popLast() else { return NSSound.beep() }
        tab.forward.append(tab.url)
        show(url, record: false)
    }

    func goForward() {
        guard let url = tab.forward.popLast() else { return NSSound.beep() }
        tab.back.append(tab.url)
        show(url, record: false)
    }

    func setSort(_ key: SortKey, ascending: Bool? = nil) {
        let direction = ascending ?? (tab.sort.key == key ? !tab.sort.ascending : (key == .name || key == .ext))
        tab.sort = SortSpec(key: key, ascending: direction)
        resort()
    }

    func reverseSort() {
        tab.sort.ascending.toggle()
        resort()
    }

    private func resort() {
        let cursor = cursorItem?.name
        let parent = items.first(where: \.isParent)
        items = (parent.map { [$0] } ?? []) + DirectoryLister.sort(items.filter { !$0.isParent }, by: tab.sort)
        filesChanged()
        if let cursor { selectItem(named: cursor) }
        syncSortIndicator()
    }

    private func syncSortIndicator() {
        let wanted = NSSortDescriptor(key: tab.sort.key.rawValue, ascending: tab.sort.ascending)
        if tableView.sortDescriptors.first?.key != wanted.key || tableView.sortDescriptors.first?.ascending != wanted.ascending {
            tableView.sortDescriptors = [wanted]
        }
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let first = tableView.sortDescriptors.first, let raw = first.key, let key = SortKey(rawValue: raw) else { return }
        let spec = SortSpec(key: key, ascending: first.ascending)
        if spec != tab.sort {
            tab.sort = spec
            resort()
        }
    }

    // MARK: - Tabs

    func newTab() {
        tabs.insert(TabState(url: tab.url), at: tabIndex + 1)
        tabs[tabIndex + 1].sort = tab.sort
        switchTab(to: tabIndex + 1)
    }

    func closeTab() {
        guard tabs.count > 1 else { return NSSound.beep() }
        tabs.remove(at: tabIndex)
        switchTab(to: min(tabIndex, tabs.count - 1))
    }

    func nextTab() {
        guard tabs.count > 1 else { return }
        switchTab(to: (tabIndex + 1) % tabs.count)
    }

    private func switchTab(to index: Int) {
        tabIndex = index
        items = []
        watcher = nil
        updateTabs()
        show(tab.url, record: false)
    }

    @objc private func tabClicked() {
        let index = tabControl.selectedSegment
        if index >= 0, index != tabIndex { switchTab(to: index) }
        focus()
    }

    private func updateTabs() {
        tabRowView?.isHidden = tabs.count < 2
        tabControl.segmentCount = tabs.count
        for (index, state) in tabs.enumerated() {
            let name = state.url.path == "/" ? "/" : state.url.lastPathComponent
            tabControl.setLabel(name, forSegment: index)
            tabControl.setWidth(0, forSegment: index)
        }
        tabControl.selectedSegment = tabIndex
    }

    func saveState() {
        if let tree = treeView, tree.frame.width > 80 {
            UserDefaults.standard.set(Double(tree.frame.width), forKey: "treeWidth." + side)
        }
        saveColumnWidths()
        // A server or plugin folder is not saved: the next start would have to connect before it shows anything.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = tabs.map { Location.isRemote($0.url.path) ? home : $0.url.path }
        Settings.setTabs(side, paths: paths, index: tabIndex)
    }

    // MARK: - Header, status, focus

    func focus() {
        view.window?.makeFirstResponder(terminal ?? fileView)
    }

    // MARK: - Terminal

    /// Shows a terminal over the file list, with a login shell that starts in `directory`.
    func openTerminal(in directory: URL) {
        guard terminal == nil else { return focus() }
        let (term, watcher) = Self.makeTerminal(in: directory)
        watcher.ended = { [weak self] in
            guard let self, self.terminal != nil else { return }
            self.closeTerminal()
            self.onTerminalEnded?()
        }
        term.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(term, positioned: .above, relativeTo: split)
        NSLayoutConstraint.activate([
            term.leadingAnchor.constraint(equalTo: split.leadingAnchor), term.trailingAnchor.constraint(equalTo: split.trailingAnchor),
            term.topAnchor.constraint(equalTo: split.topAnchor), term.bottomAnchor.constraint(equalTo: split.bottomAnchor),
        ])
        terminal = term
        terminalWatcher = watcher
        updateHeader()
        focus()
    }

    /// Takes the running terminal out of the panel, shell and all, for a window of its own.
    func detachTerminal() -> (view: LocalProcessTerminalView, watcher: TerminalWatcher)? {
        guard let term = terminal, let watcher = terminalWatcher else { return nil }
        terminal = nil
        terminalWatcher = nil
        term.removeFromSuperview()
        updateHeader()
        return (term, watcher)
    }

    /// A terminal that is not yet in any view, with a login shell started in `directory`.
    static func makeTerminal(in directory: URL) -> (view: LocalProcessTerminalView, watcher: TerminalWatcher) {
        let term = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        term.font = Theme.textFont
        let watcher = TerminalWatcher()
        term.processDelegate = watcher
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        // The shell gets the environment of the app (SSH agent, language, PATH), and is told what terminal it is in.
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "McCommander"
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        // A leading "-" in the name makes it a login shell, so PATH and the profile are those of Terminal.
        term.startProcess(executable: shell, args: [], environment: environment.map { "\($0.key)=\($0.value)" },
                          execName: "-" + (shell as NSString).lastPathComponent, currentDirectory: directory.path)
        return (term, watcher)
    }

    /// Development aid: types `text` into the terminal, if the panel shows one.
    func sendToTerminal(_ text: String) {
        terminal?.send(txt: text)
    }

    func closeTerminal() {
        guard let term = terminal else { return }
        terminal = nil
        terminalWatcher = nil
        term.processDelegate = nil
        term.terminate()
        term.removeFromSuperview()
        updateHeader()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        applyActiveStyle()
    }

    private func applyActiveStyle() {
        header.color = isActive ? Theme.headerActive : Theme.headerInactive
        pathField.textColor = isActive ? Theme.headerText : .labelColor
        grid.panelActive = isActive
        tableView.enumerateAvailableRowViews { rowView, _ in
            (rowView as? FileRowView)?.panelActive = self.isActive
            rowView.needsDisplay = true
        }
    }

    private func updateHeader() {
        if isPreviewing {
            showPreviewPath()
        } else if !pathField.isEditable {
            pathField.toolTip = nil
            pathField.stringValue = showsTerminal ? "Terminal"
                : tab.url.path + (tab.branch ? "    ▸ all files of the subfolders" : "")
        }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey, .volumeNameKey]
        if let values = try? tab.url.resourceValues(forKeys: keys),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity {
            freeLabel.stringValue = "[\(values.volumeName ?? "")]  \(Format.size(free)) of \(Format.size(Int64(total))) free"
        } else {
            freeLabel.stringValue = ""
        }
    }

    private func updateStatus() {
        if !quickSearch.isEmpty {
            statusLabel.stringValue = "Quick search: \(quickSearch)"
            return
        }
        var totalSize: Int64 = 0, markedSize: Int64 = 0
        var files = 0, folders = 0, markedFiles = 0, markedFolders = 0
        for item in items where !item.isParent {
            let size = item.isBrowsable ? (folderSizes[item.name] ?? 0) : item.size
            let isMarked = marked.contains(item.name)
            totalSize += size
            if item.isBrowsable { folders += 1 } else { files += 1 }
            if isMarked {
                markedSize += size
                if item.isBrowsable { markedFolders += 1 } else { markedFiles += 1 }
            }
        }
        statusLabel.stringValue = "\(Format.size(markedSize)) / \(Format.size(totalSize)) in "
            + "\(markedFiles) / \(files) file(s), \(markedFolders) / \(folders) folder(s)"
        statusLabel.textColor = marked.isEmpty ? .labelColor : Theme.marked
    }

    // MARK: - Path editing

    func beginPathEdit() {
        pathField.isEditable = true
        pathField.isBezeled = false
        pathField.drawsBackground = true
        pathField.backgroundColor = .textBackgroundColor
        pathField.textColor = .labelColor
        pathField.stringValue = tab.url.path
        view.window?.makeFirstResponder(pathField)
    }

    private func endPathEdit() {
        pathField.isEditable = false
        pathField.drawsBackground = false
        pathField.stringValue = tab.url.path
        pathField.textColor = isActive ? Theme.headerText : .labelColor
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            var typed = pathField.stringValue.trimmingCharacters(in: .whitespaces)
            if let path = Location.path(forAddress: typed) { typed = path }
            let target = expandPath(typed, relativeTo: tab.url)
            endPathEdit()
            focus()
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), !isDir.boolValue,
               !Archiver.isBrowsable(target) {
                navigate(to: target.deletingLastPathComponent(), select: target.lastPathComponent)
            } else {
                navigate(to: target)
            }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endPathEdit()
            focus()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if pathField.isEditable { endPathEdit() }
    }

    @objc private func hotlistClicked() {
        focus()
        delegate?.panelRequestsHotlist(self)
    }

    @objc private func historyClicked() {
        focus()
        showHistoryMenu()
    }

    func showHistoryMenu() {
        let menu = NSMenu()
        let recent = (tab.back.reversed() + tab.forward).reduce(into: [URL]()) { list, url in
            if !list.contains(url) && url != tab.url { list.append(url) }
        }
        if recent.isEmpty {
            menu.addItem(withTitle: "No history yet", action: nil, keyEquivalent: "")
        }
        for url in recent.prefix(25) {
            let item = menu.addItem(withTitle: url.path, action: #selector(historyPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
        }
        popUp(menu)
    }

    @objc private func historyPicked(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { navigate(to: url) }
    }

    func popUp(_ menu: NSMenu) {
        menu.popUp(positioning: nil, at: NSPoint(x: 6, y: header.bounds.maxY + 2), in: header)
    }

    // MARK: - Quick view

    /// Shows a preview of `url` in place of the file list, or the file list again when `url` is nil.
    func setPreview(_ url: URL?, enabled: Bool) {
        if !enabled {
            previewBacking?.removeFromSuperview()
            previewBacking = nil
            previewView = nil
            pagePreview = nil
            codePreview = nil
            previewURL = nil
            isPreviewing = false
            return
        }
        if previewView == nil, let preview = QLPreviewView(frame: scrollView.bounds, style: .normal) {
            // An opaque sheet under the preview: a picture with transparent parts would show the file list through.
            let backing = NSView(frame: scrollView.bounds)
            backing.wantsLayer = true
            backing.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            backing.autoresizingMask = [.width, .height]
            preview.autoresizingMask = [.width, .height]
            backing.addSubview(preview)
            scrollView.addSubview(backing, positioned: .above, relativeTo: nil)
            previewBacking = backing
            previewView = preview
        }
        previewBacking?.frame = scrollView.bounds
        previewView?.frame = previewBacking?.bounds ?? scrollView.bounds
        // A Markdown file is shown as a formatted page and a draw.io file as the drawing; Quick Look shows
        // the first as plain text and the second not at all.
        if let url, PageView.kind(of: url) != nil, let backing = previewBacking {
            if pagePreview == nil {
                let view = PageView(frame: backing.bounds)
                // A link in the page can open another file: the path line follows it.
                view.onShow = { [weak self] file in
                    guard let self, self.isPreviewing else { return }
                    self.previewURL = file
                    self.showPreviewPath()
                }
                view.autoresizingMask = [.width, .height]
                backing.addSubview(view)
                pagePreview = view
            }
            pagePreview?.frame = backing.bounds
            pagePreview?.isHidden = false
            codePreview?.isHidden = true
            previewView?.isHidden = true
            previewView?.previewItem = nil
            if pagePreview?.url != url { pagePreview?.show(url) }
        } else if let url, let backing = previewBacking, let language = CodePreviewView.language(for: url) {
            // Text with syntax colours: YAML, JSON, source code. Quick Look shows some of these as a bare icon.
            if codePreview == nil {
                let view = CodePreviewView(frame: backing.bounds)
                view.autoresizingMask = [.width, .height]
                backing.addSubview(view)
                codePreview = view
            }
            codePreview?.frame = backing.bounds
            codePreview?.isHidden = false
            pagePreview?.isHidden = true
            previewView?.isHidden = true
            previewView?.previewItem = nil
            if codePreview?.url != url { codePreview?.show(url, language: language) }
        } else {
            pagePreview?.isHidden = true
            codePreview?.isHidden = true
            previewView?.isHidden = false
            previewView?.previewItem = url.map { $0 as NSURL }
        }
        isPreviewing = true
        previewURL = url
        showPreviewPath()
    }

    private var isPreviewing = false

    /// The path of the previewed file as a link in the path line; a click opens the file.
    private func showPreviewPath() {
        guard let file = previewURL else {
            pathField.toolTip = nil
            pathField.stringValue = "Quick view"
            return
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingHead
        pathField.attributedStringValue = NSAttributedString(string: file.path, attributes: [
            .font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: isActive ? Theme.headerText : NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue, .paragraphStyle: style,
        ])
        pathField.toolTip = "Click to open \(file.lastPathComponent) in its app"
    }

    func endPreview() {
        setPreview(nil, enabled: false)
        updateHeader()
    }

    // MARK: - Pasteboard and drag and drop

    private func copyToPasteboard() {
        let urls = operationItems().map { $0.url as NSURL }
        guard location.isLocal, !urls.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls)
    }

    private func pasteFromPasteboard() {
        let urls = Self.fileURLs(NSPasteboard.general)
        guard !urls.isEmpty else { return NSSound.beep() }
        delegate?.panel(self, droppedURLs: urls, move: false)
    }

    private static func fileURLs(_ pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        dragURL(row)
    }

    private func dragURL(_ row: Int) -> NSURL? {
        guard location.isLocal, items.indices.contains(row), !items[row].isParent else { return nil }
        return items[row].url as NSURL
    }

    private func dropOperation(_ info: NSDraggingInfo) -> NSDragOperation {
        let source = info.draggingSource as AnyObject?
        if source === tableView || source === grid { return [] }
        let mask = info.draggingSourceOperationMask
        return mask.contains(.copy) ? .copy : (mask.contains(.move) ? .move : [])
    }

    private func acceptDrop(_ info: NSDraggingInfo) -> Bool {
        let urls = Self.fileURLs(info.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        let move = !info.draggingSourceOperationMask.contains(.copy)
        // The drop has to return before a dialog opens, or the drag image stays frozen on screen.
        DispatchQueue.main.async { self.delegate?.panel(self, droppedURLs: urls, move: move) }
        return true
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        let operation = self.dropOperation(info)
        if operation != [] { tableView.setDropRow(-1, dropOperation: .on) }
        return operation
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        acceptDrop(info)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let rowView = tableView.makeView(withIdentifier: id, owner: nil) as? FileRowView ?? FileRowView()
        rowView.identifier = id
        rowView.panelActive = isActive
        return rowView
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, items.indices.contains(row) else { return nil }
        let item = items[row]
        let id = column.identifier
        let cell = makeCell(id, icon: id.rawValue == "name", alignment: id.rawValue == "size" ? .right : .left)
        let text: String
        switch id.rawValue {
        case "name":
            // Without the Ext column the name has to show the extension.
            text = item.isParent ? ".." : (showsExtColumn ? item.baseName : item.name)
            cell.imageView?.image = IconCache.icon(for: item)
            cell.imageView?.alphaValue = item.isHidden ? 0.5 : 1
        case "ext":
            text = item.ext
        case "size":
            if item.isParent {
                text = ""
            } else if item.isBrowsable {
                text = folderSizes[item.name].map(Format.size) ?? "<DIR>"
            } else {
                text = Format.size(item.size)
            }
        case "date":
            text = item.isParent ? "" : Format.date(item.modified)
        case "attr":
            text = item.attributes
        case "mode":
            text = item.isParent ? "" : String(item.mode, radix: 8)
        default:
            if item.isParent {
                text = ""
            } else {
                if extras[item.name] == nil { loadExtras(item) }
                switch extras[item.name]?[id.rawValue] {
                case .text(let value): text = value
                case .date(let value): text = Format.date(value)
                case nil: text = ""
                }
            }
        }
        cell.textField?.stringValue = text
        cell.textField?.font = Theme.font
        cell.textField?.textColor = Theme.color(of: item, marked: marked.contains(item.name))
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier, icon: Bool, alignment: NSTextAlignment) -> NSTableCellView {
        if let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView { return cell }
        let cell = NSTableCellView()
        cell.identifier = id
        let label = NSTextField(labelWithString: "")
        label.font = Theme.font
        label.lineBreakMode = .byTruncatingMiddle
        label.alignment = alignment
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(label)
        cell.textField = label
        var constraints = [
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -1),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ]
        if icon {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.imageScaling = .scaleProportionallyUpOrDown
            cell.addSubview(image)
            cell.imageView = image
            constraints += [
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 4),
            ]
        } else {
            constraints.append(label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 1))
        }
        NSLayoutConstraint.activate(constraints)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        grid.cursor = tableView.selectedRow
        delegate?.panelCursorDidChange(self)
    }

    @objc private func doubleClicked() {
        if tableView.clickedRow >= 0 { openCursor() }
    }

    // MARK: - Keyboard

    private func endQuickSearch() {
        guard !quickSearch.isEmpty else { return }
        quickSearch = ""
        updateStatus()
    }

    private func quickSearchAppend(_ text: String) {
        let candidate = (quickSearch + text).lowercased()
        let start = quickSearch.isEmpty ? 0 : max(tableView.selectedRow, 0)
        let order = Array(start..<items.count) + Array(0..<start)
        if let row = order.first(where: { !items[$0].isParent && items[$0].name.lowercased().hasPrefix(candidate) }) {
            quickSearch = candidate
            selectRow(row)
            updateStatus()
        } else {
            NSSound.beep()
        }
    }

    func markAndMove(_ step: Int) {
        let row = tableView.selectedRow
        toggleMark(row: row)
        selectRow(row + step)
    }

    private func pageRows() -> Int {
        if viewMode != .full { return grid.pageCount }
        return max(Int(scrollView.contentView.bounds.height / (tableView.rowHeight + tableView.intercellSpacing.height)) - 1, 1)
    }

    /// Moves the cursor with an arrow key in the brief and thumbnail views.
    private func moveInGrid(right: Int = 0, down: Int = 0) -> Bool {
        guard viewMode != .full else { return false }
        selectRow(grid.neighbour(of: max(tableView.selectedRow, 0), right: right, down: down))
        return true
    }

    /// Returns true when the key was used.
    private func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first else { return false }
        let key = Int(scalar.value)
        let searching = !quickSearch.isEmpty

        // Keys that keep a running quick search alive.
        if searching {
            if key == 127 {
                quickSearch.removeLast()
                updateStatus()
                return true
            }
            if key == 27 {
                endQuickSearch()
                return true
            }
        }

        switch key {
        case 13, 3:  // Return, Enter
            endQuickSearch()
            if mods == [.command] || mods == [.control] {
                delegate?.panelInsertNameIntoCommandLine(self)
            } else {
                openCursor()
            }
            return true
        case 9, 25:  // Tab, Shift-Tab
            endQuickSearch()
            if mods.contains(.control) { return false }
            delegate?.panelRequestsSwitch(self)
            return true
        case 127:  // Backspace
            if mods == [.command] { delegate?.panelRequestsDelete(self) } else { goParent() }
            return true
        case 27:
            delegate?.panelPressedEscape(self)
            return true
        case 32 where !searching:  // Space
            let row = tableView.selectedRow
            toggleMark(row: row)
            if items.indices.contains(row), marked.contains(items[row].name) { measureFolder(row: row) }
            return true
        case NSUpArrowFunctionKey:
            endQuickSearch()
            if mods == [.shift] { markAndMove(-1); return true }
            if mods == [.command] { goParent(); return true }
            return mods.isEmpty && moveInGrid(down: -1)
        case NSDownArrowFunctionKey:
            endQuickSearch()
            if mods == [.shift] { markAndMove(1); return true }
            if mods == [.command] { openCursor(enterPackages: true); return true }
            if mods == [.option] { showHistoryMenu(); return true }
            return mods.isEmpty && moveInGrid(down: 1)
        case NSLeftArrowFunctionKey, NSRightArrowFunctionKey:
            endQuickSearch()
            if mods == [.option] {
                if key == NSLeftArrowFunctionKey { goBack() } else { goForward() }
                return true
            }
            if mods == [.control], let item = cursorItem {
                delegate?.panel(self, openInOtherPanel: item.isDirectory ? item.url : tab.url)
                return true
            }
            let step = key == NSLeftArrowFunctionKey ? -1 : 1
            if mods == [.shift], viewMode != .full {
                markRange(to: grid.neighbour(of: max(tableView.selectedRow, 0), right: step, down: 0), includingTarget: false)
            } else if mods.isEmpty {
                _ = moveInGrid(right: step)
            }
            return true
        case NSInsertFunctionKey, NSHelpFunctionKey:
            markAndMove(1)
            return true
        case NSHomeFunctionKey:
            endQuickSearch()
            if mods == [.shift] { markRange(to: 0, includingTarget: false) } else { selectRow(0) }
            return true
        case NSEndFunctionKey:
            endQuickSearch()
            if mods == [.shift] { markRange(to: items.count - 1, includingTarget: false) } else { selectRow(items.count - 1) }
            return true
        case NSPageUpFunctionKey:
            endQuickSearch()
            if mods == [.control] { goParent() }
            else if mods == [.shift] { markRange(to: tableView.selectedRow - pageRows(), includingTarget: false) }
            else { selectRow(tableView.selectedRow - pageRows()) }
            return true
        case NSPageDownFunctionKey:
            endQuickSearch()
            if mods == [.control] { openCursor(enterPackages: true) }
            else if mods == [.shift] { markRange(to: tableView.selectedRow + pageRows(), includingTarget: false) }
            else { selectRow(tableView.selectedRow + pageRows()) }
            return true
        default:
            break
        }

        if mods == [.control] {
            switch scalar {
            case "\\": goRoot(); return true
            case "d": delegate?.panelRequestsHotlist(self); return true
            default: return false
            }
        }

        // The grey plus, minus and star keys of the numeric keypad.
        if event.modifierFlags.contains(.numericPad), mods.subtracting(.shift) == [.option] {
            switch scalar {
            case "+": markSameExtension(true); return true
            case "-": markSameExtension(false); return true
            default: break
            }
        }
        if event.modifierFlags.contains(.numericPad), mods.subtracting(.shift) == [.control] {
            switch scalar {
            case "+": markAll(true); return true
            case "-": markAll(false); return true
            default: break
            }
        }
        if event.modifierFlags.contains(.numericPad), mods.subtracting(.shift).isEmpty {
            switch scalar {
            case "+": delegate?.panelRequestsMaskDialog(self, select: true); return true
            case "-": delegate?.panelRequestsMaskDialog(self, select: false); return true
            case "*": invertMarks(); return true
            default: break
            }
        }

        // Printable characters: quick search, or text for the command line.
        let isQuickSearchChord = mods.subtracting(.shift) == [.control, .option]
        if mods.subtracting(.shift).isEmpty || isQuickSearchChord,
           scalar.value >= 32, scalar.value < 0xF700,
           let typed = isQuickSearchChord ? event.charactersIgnoringModifiers : event.characters, !typed.isEmpty {
            if isQuickSearchChord || searching || Settings.quickSearchLetters {
                quickSearchAppend(typed)
            } else {
                delegate?.panel(self, typed: typed)
            }
            return true
        }
        return false
    }
}

/// Tells whoever shows a terminal when its shell has ended.
final class TerminalWatcher: LocalProcessTerminalViewDelegate {
    var ended: () -> Void = {}
    var titleChanged: (String) -> Void = { _ in }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        DispatchQueue.main.async { self.titleChanged(title) }
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        DispatchQueue.main.async { self.ended() }
    }
}
