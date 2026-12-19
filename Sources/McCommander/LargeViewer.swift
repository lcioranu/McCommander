import AppKit
import McCommanderCore

/// Shows a file of any size as text or as a hex dump. Only the lines on screen are read from the disk.
final class LargeViewerWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private let file: LargeFile
    private let table = FileTableView()
    private let modes = NSSegmentedControl(labels: ["Text", "Hex"], trackingMode: .selectOne, target: nil, action: nil)
    private let searchField = NSSearchField()
    private let caseBox = NSButton(checkboxWithTitle: "Match case", target: nil, action: nil)
    private let goField = NSTextField(string: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private var closed = false
    private var searching = false
    /// Where the last hit was, so "next" carries on after it.
    private var lastHit = -1

    private var hex: Bool { modes.selectedSegment == 1 }

    init(url: URL) throws {
        file = try LargeFile(url: url)
        let window = makeAuxWindow(title: url.lastPathComponent + " — Viewer", size: NSSize(width: 1000, height: 700))
        super.init(window: window)
        window.delegate = self
        build()
        let looksBinary = file.data.prefix(4096).contains(0)
        modes.selectedSegment = looksBinary ? 1 : 0
        table.reloadData()
        updateStatus()
        if !looksBinary { indexLines() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        modes.target = self
        modes.action = #selector(modeChanged)
        searchField.placeholderString = "Find text"
        searchField.target = self
        searchField.action = #selector(findNext)
        searchField.sendsSearchStringImmediately = false
        searchField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        goField.placeholderString = "Line"
        goField.target = self
        goField.action = #selector(goTo)
        goField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let next = NSButton(title: "Find Next", target: self, action: #selector(findNext))
        next.bezelStyle = .rounded
        let go = NSButton(title: "Go", target: self, action: #selector(goTo))
        go.bezelStyle = .rounded
        let bar = NSStackView(views: [modes, searchField, caseBox, next, NSView(), goField, go])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)

        for (id, width) in [("number", 90), ("text", 880)] as [(String, CGFloat)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.width = width
            if id == "number" { column.maxWidth = width; column.minWidth = width } else { column.resizingMask = .autoresizingMask }
            table.addTableColumn(column)
        }
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 17
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        statusLabel.font = Theme.smallFont
        statusLabel.textColor = Theme.dimmed
        let bottom = NSStackView(views: [statusLabel, NSView()])
        bottom.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 6, right: 8)
        let content = NSView()
        content.pin(verticalStack([bar, scroll, bottom]))
        window?.contentView = content
        window?.initialFirstResponder = table
    }

    private func indexLines() {
        let file = self.file
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var last = Date.distantPast
            file.indexLines(progress: { part in
                guard Date().timeIntervalSince(last) > 0.15 else { return }
                last = Date()
                DispatchQueue.main.async { self?.statusLabel.stringValue = "Counting lines… \(Int(part * 100))%" }
            }, isCancelled: { self?.closed ?? true })
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                self.table.reloadData()
                self.updateStatus()
            }
        }
    }

    private func updateStatus(_ note: String = "") {
        let lines = file.indexed ? "\(file.lineCount.formatted()) lines" : "lines not counted yet"
        statusLabel.stringValue = "\(Format.size(Int64(file.size)))  ·  " + (hex ? "\(file.hexRowCount.formatted()) rows" : lines)
            + (note.isEmpty ? "" : "  ·  " + note)
        goField.placeholderString = hex ? "Offset (hex)" : "Line"
    }

    @objc private func modeChanged() {
        if !hex && !file.indexed { indexLines() }
        lastHit = -1
        table.reloadData()
        updateStatus()
    }

    private func show(offset: Int) {
        let row = hex ? offset / 16 : file.line(containing: offset)
        guard row < table.numberOfRows else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(min(row + 10, table.numberOfRows - 1))
        table.scrollRowToVisible(max(row - 5, 0))
    }

    @objc private func goTo() {
        let text = goField.stringValue.trimmingCharacters(in: .whitespaces)
        if hex {
            guard let offset = Int(text.replacingOccurrences(of: "0x", with: ""), radix: 16), offset < file.size else { return NSSound.beep() }
            show(offset: offset)
        } else {
            guard let line = Int(text), line >= 1, line <= table.numberOfRows else { return NSSound.beep() }
            table.selectRowIndexes(IndexSet(integer: line - 1), byExtendingSelection: false)
            table.scrollRowToVisible(min(line + 9, table.numberOfRows - 1))
            table.scrollRowToVisible(max(line - 6, 0))
        }
        window?.makeFirstResponder(table)
    }

    @objc private func findNext() {
        let needle = Array(searchField.stringValue.utf8)
        guard !needle.isEmpty, !searching else { return }
        var from = lastHit + 1
        if lastHit < 0, table.selectedRow > 0 {
            from = hex ? table.selectedRow * 16 : file.offset(ofLine: table.selectedRow)
        }
        searching = true
        updateStatus("Searching…")
        let file = self.file
        let caseSensitive = caseBox.state == .on
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let hit = file.find(needle, from: max(from, 0), caseSensitive: caseSensitive, isCancelled: { self?.closed ?? true })
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                self.searching = false
                if let hit {
                    self.lastHit = hit
                    self.show(offset: hit)
                    self.updateStatus("Found at byte \(hit.formatted())")
                } else {
                    self.lastHit = -1
                    NSSound.beep()
                    self.updateStatus("Not found from here to the end. Find Next starts again from the top.")
                    self.table.deselectAll(nil)
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) { closed = true }

    func numberOfRows(in tableView: NSTableView) -> Int {
        hex ? file.hexRowCount : (file.indexed ? file.lineCount : min(file.size > 0 ? 1 : 0, 1))
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier else { return nil }
        let number = id.rawValue == "number"
        let cell = FillCellView.make(tableView, id, font: font, alignment: number ? .right : .left)
        if number {
            cell.textField?.stringValue = hex ? "" : String(row + 1)
            cell.textField?.textColor = Theme.dimmed
        } else {
            cell.textField?.stringValue = hex ? file.hexRow(row) : file.line(row).replacingOccurrences(of: "\t", with: "    ")
            cell.textField?.textColor = Theme.text
        }
        return cell
    }
}
