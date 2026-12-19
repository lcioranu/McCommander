import AppKit
import McCommanderCore

// MARK: - Shared pieces

/// The colours of a comparison, after the convention of the well-known compare tools:
/// red is different or newer, purple exists on one side only, grey is the older side.
enum DiffColors {
    static let differs = NSColor.systemRed
    static let orphan = NSColor.systemPurple
    static let older = NSColor.secondaryLabelColor
    static let changedFill = NSColor.systemRed.withAlphaComponent(0.13)
    static let changedStrong = NSColor.systemRed.withAlphaComponent(0.30)
    static let orphanFill = NSColor.systemPurple.withAlphaComponent(0.13)
    static let missingFill = NSColor.gray.withAlphaComponent(0.10)
}

/// A row whose cursor is a tinted bar with a frame, so the colours of the cells stay visible.
final class TintRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        Theme.cursorFill.withAlphaComponent(0.10).setFill()
        bounds.fill(using: .sourceOver)
    }

    /// The frame is drawn over the cells, so their colours do not hide it.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        frameLayer.removeFromSuperlayer()
        wantsLayer = true
        layer?.addSublayer(frameLayer)
    }

    private lazy var frameLayer: CALayer = {
        let layer = CALayer()
        layer.borderWidth = 1.5
        layer.zPosition = 10
        layer.isHidden = true
        return layer
    }()

    override var isSelected: Bool {
        didSet { updateFrameLayer() }
    }

    override func layout() {
        super.layout()
        updateFrameLayer()
    }

    private func updateFrameLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.frame = bounds
        frameLayer.borderColor = Theme.cursorBorder.cgColor
        frameLayer.isHidden = !isSelected
        CATransaction.commit()
    }
}

/// A cell with a background colour, an optional icon and a label that can be indented.
final class FillCellView: NSTableCellView {
    var fill: NSColor? {
        didSet { needsDisplay = true }
    }
    private(set) var indent: NSLayoutConstraint!

    override func draw(_ dirtyRect: NSRect) {
        if let fill {
            fill.setFill()
            bounds.fill(using: .sourceOver)
        }
        super.draw(dirtyRect)
    }

    static func make(_ table: NSTableView, _ id: NSUserInterfaceItemIdentifier, font: NSFont,
                     alignment: NSTextAlignment = .left, icon: Bool = false) -> FillCellView {
        if let cell = table.makeView(withIdentifier: id, owner: nil) as? FillCellView { return cell }
        let cell = FillCellView()
        cell.identifier = id
        let label = NSTextField(labelWithString: "")
        label.font = font
        label.alignment = alignment
        label.lineBreakMode = .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(label)
        cell.textField = label
        var constraints = [
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ]
        if icon {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.imageScaling = .scaleProportionallyUpOrDown
            cell.addSubview(image)
            cell.imageView = image
            cell.indent = image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2)
            constraints += [
                cell.indent, image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16), image.heightAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 4),
            ]
        } else {
            cell.indent = label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4)
            constraints.append(cell.indent)
        }
        NSLayoutConstraint.activate(constraints)
        return cell
    }
}

private func toolButton(_ title: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.bezelStyle = .rounded
    button.toolTip = tip
    button.refusesFirstResponder = true
    return button
}

private func separatorLine() -> NSBox {
    let box = NSBox()
    box.boxType = .separator
    return box
}

/// A narrow strip that shows where the differences are in the whole file. A click jumps there.
final class OverviewStrip: NSView {
    /// The differences, in rows of the comparison.
    var marks: [(start: CGFloat, end: CGFloat, color: NSColor)] = [] {
        didSet { needsDisplay = true }
    }
    var rows: CGFloat = 1
    var rowHeight: CGFloat = 17
    /// Called with the row that was clicked.
    var onClick: ((CGFloat) -> Void)?

    override var isFlipped: Bool { true }

    /// A short file is drawn at the size of its lines; a long one is squeezed into the strip.
    private var scale: CGFloat { min(rowHeight, bounds.height / max(rows, 1)) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.gray.withAlphaComponent(0.12).setFill()
        bounds.fill()
        for mark in marks {
            mark.color.setFill()
            NSRect(x: 2, y: mark.start * scale, width: bounds.width - 4, height: max((mark.end - mark.start) * scale, 2)).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard scale > 0 else { return }
        onClick?(convert(event.locationInWindow, from: nil).y / scale)
    }

    override func mouseDragged(with event: NSEvent) { mouseDown(with: event) }
}

/// The two arrows between the sides of a difference.
private final class GutterCell: NSTableCellView {
    let toLeft = NSButton()
    let toRight = NSButton()

    static func make(_ table: NSTableView, target: AnyObject, left: Selector, right: Selector) -> GutterCell {
        let id = NSUserInterfaceItemIdentifier("gutter")
        if let cell = table.makeView(withIdentifier: id, owner: nil) as? GutterCell { return cell }
        let cell = GutterCell()
        cell.identifier = id
        for (button, symbol, tip, action) in [(cell.toLeft, "arrow.left", "Copy this difference to the left (⌘←)", left),
                                              (cell.toRight, "arrow.right", "Copy this difference to the right (⌘→)", right)] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            button.imageScaling = .scaleProportionallyDown
            button.isBordered = false
            button.toolTip = tip
            button.target = target
            button.action = action
            button.refusesFirstResponder = true
            button.contentTintColor = .controlAccentColor
            button.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(button)
            button.widthAnchor.constraint(equalToConstant: 18).isActive = true
            button.heightAnchor.constraint(equalToConstant: 15).isActive = true
            button.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
        }
        cell.toLeft.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 3).isActive = true
        cell.toRight.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3).isActive = true
        return cell
    }
}

// MARK: - Compare and merge two text files

/// Shows two text files side by side. Lines that differ are coloured on the side they are on, the characters
/// that changed inside a line are marked, and a difference can be copied to the other side.
final class CompareWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private struct Side {
        let url: URL
        var content: TextLines
        var encoding: String.Encoding
        var dirty = false
        /// The path shown above the side. For a copy taken from an archive or a server it is the original path.
        var label = ""
        /// A temporary copy: differences cannot be copied into it, and it is not saved.
        var readOnly = false
    }

    private var sides: [Side]
    private var result = TextDiff.compare(left: [], right: [])
    /// The rows of `result` that are on screen: all of them, or only the differences.
    private var visible: [Int] = []
    private var undoStack: [[Side]] = []

    private let table = FileTableView()
    private let overview = OverviewStrip()
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabels = [NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]
    private let detailLabels = [NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]
    private let filter = NSSegmentedControl(labels: ["All", "Differences"], trackingMode: .selectOne, target: nil, action: nil)
    private let spacesBox = NSButton(checkboxWithTitle: "Ignore spaces", target: nil, action: nil)
    private let caseBox = NSButton(checkboxWithTitle: "Ignore case", target: nil, action: nil)
    private var toRightButton: NSButton!
    private var toLeftButton: NSButton!
    private var saveButtons: [NSButton] = []
    private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private static func read(_ url: URL) -> Side {
        let data = (try? Data(contentsOf: url)) ?? Data()
        if let text = String(data: data, encoding: .utf8) {
            return Side(url: url, content: TextLines(text), encoding: .utf8)
        }
        return Side(url: url, content: TextLines(String(data: data, encoding: .isoLatin1) ?? ""), encoding: .isoLatin1)
    }

    init(left: URL, right: URL, labels: [String]? = nil, readOnly: [Bool] = [false, false]) {
        sides = [Self.read(left), Self.read(right)]
        for index in 0..<2 {
            sides[index].label = labels?[index] ?? sides[index].url.path
            sides[index].readOnly = readOnly[index]
        }
        let window = makeAuxWindow(title: "\(left.lastPathComponent) ↔ \(right.lastPathComponent) — Compare",
                                   size: NSSize(width: 1240, height: 760))
        super.init(window: window)
        window.delegate = self
        build()
        recompute()
        if let first = result.blocks.first { select(first) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        toRightButton = toolButton("Copy to Right →", "Put the left lines of this difference on the right (⌘→)",
                                   self, #selector(copyToRight))
        toLeftButton = toolButton("← Copy to Left", "Put the right lines of this difference on the left (⌘←)",
                                  self, #selector(copyToLeft))
        saveButtons = [toolButton("Save Left", "Write the left file", self, #selector(saveLeft)),
                       toolButton("Save Right", "Write the right file", self, #selector(saveRight))]
        for box in [spacesBox, caseBox] {
            box.target = self
            box.action = #selector(optionsChanged)
            box.refusesFirstResponder = true
        }
        filter.selectedSegment = 0
        filter.target = self
        filter.action = #selector(optionsChanged)
        filter.toolTip = "Show every line, or only the lines that differ"
        statusLabel.font = Theme.smallFont
        statusLabel.textColor = Theme.dimmed
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [
            filter,
            toolButton("↑ Previous", "Previous difference (⌥↑)", self, #selector(previousDifference)),
            toolButton("↓ Next", "Next difference (⌥↓)", self, #selector(nextDifference)),
            toLeftButton, toRightButton, spacesBox, caseBox, statusLabel, NSView(), saveButtons[0], saveButtons[1],
        ])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)

        for label in pathLabels {
            label.font = NSFont.boldSystemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingHead
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let paths = NSStackView(views: pathLabels)
        paths.orientation = .horizontal
        paths.distribution = .fillEqually
        paths.spacing = 44
        paths.edgeInsets = NSEdgeInsets(top: 2, left: 64, bottom: 4, right: 8)

        for (id, width) in [("ln", 46), ("left", 500), ("gutter", 44), ("rn", 46), ("right", 500)] as [(String, CGFloat)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            let fixed = id != "left" && id != "right"
            column.width = width
            column.minWidth = fixed ? width : 100
            column.maxWidth = fixed ? width : 100_000
            column.resizingMask = fixed ? [] : .autoresizingMask
            table.addTableColumn(column)
        }
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 17
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.allowsMultipleSelection = false
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.keyHandler = { [weak self] in self?.handleKey($0) ?? false }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        overview.toolTip = "Where the differences are. Click to go there."
        overview.onClick = { [weak self] row in self?.jump(to: row) }
        overview.widthAnchor.constraint(equalToConstant: 14).isActive = true
        let middle = NSStackView(views: [overview, scroll])
        middle.orientation = .horizontal
        middle.spacing = 0
        middle.distribution = .fill
        middle.setContentHuggingPriority(.defaultLow, for: .vertical)
        middle.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        overview.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true
        scroll.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true

        for label in detailLabels {
            label.font = font
            label.lineBreakMode = .byTruncatingTail
            label.isSelectable = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let details = NSStackView(views: detailLabels)
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 2
        details.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 6, right: 8)

        let content = NSView()
        content.pin(verticalStack([bar, paths, separatorLine(), middle, separatorLine(), details]))
        window?.contentView = content
        window?.initialFirstResponder = table
    }

    // MARK: Comparing

    private func recompute() {
        let options = TextDiff.Options(ignoreWhitespace: spacesBox.state == .on, ignoreCase: caseBox.state == .on)
        result = TextDiff.compare(left: sides[0].content.lines, right: sides[1].content.lines, options: options)
        visible = filter.selectedSegment == 1 ? result.rows.indices.filter { result.rows[$0].kind != .same }
            : Array(result.rows.indices)
        table.reloadData()
        overview.rows = CGFloat(result.rows.count)
        overview.rowHeight = table.rowHeight
        overview.marks = result.blocks.map { block in
            let onlyOneSide = block.left.isEmpty || block.right.isEmpty
            return (CGFloat(block.rows.lowerBound), CGFloat(block.rows.upperBound),
                    onlyOneSide ? DiffColors.orphan : DiffColors.differs)
        }
        refreshChrome()
    }

    /// The row of `result` under the cursor.
    private var selectedDataRow: Int {
        visible.indices.contains(table.selectedRow) ? visible[table.selectedRow] : -1
    }

    /// Puts the cursor on a row of `result`, or on the nearest one that is on screen.
    private func selectDataRow(_ row: Int) {
        guard !visible.isEmpty else { return }
        let index = visible.firstIndex { $0 >= row } ?? visible.count - 1
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(min(index + 6, visible.count - 1))
        table.scrollRowToVisible(max(index - 3, 0))
    }

    private func jump(to row: CGFloat) {
        selectDataRow(min(max(Int(row), 0), max(result.rows.count - 1, 0)))
        refreshChrome()
    }

    private func text(_ row: DiffRow, _ side: Int) -> String? {
        (side == 0 ? row.left : row.right).map { sides[side].content.lines[$0].replacingOccurrences(of: "\t", with: "    ") }
    }

    /// The part of each line that differs: what is left after the shared start and the shared end.
    private static func changedRanges(_ a: String, _ b: String) -> (NSRange, NSRange) {
        let x = Array(a.utf16), y = Array(b.utf16)
        var start = 0
        while start < x.count && start < y.count && x[start] == y[start] { start += 1 }
        var end = 0
        while end < x.count - start && end < y.count - start && x[x.count - 1 - end] == y[y.count - 1 - end] { end += 1 }
        return (NSRange(location: start, length: x.count - start - end), NSRange(location: start, length: y.count - start - end))
    }

    private func attributed(_ text: String, marking range: NSRange?) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: Theme.text])
        if let range, range.length > 0, NSMaxRange(range) <= string.length {
            string.addAttributes([.foregroundColor: DiffColors.differs, .backgroundColor: DiffColors.changedStrong], range: range)
        }
        return string
    }

    private func refreshChrome() {
        for index in 0..<2 {
            pathLabels[index].stringValue = (sides[index].dirty ? "● " : "") + sides[index].label
                + (sides[index].readOnly ? "  (read-only copy)" : "")
            saveButtons[index].isEnabled = sides[index].dirty
        }
        window?.isDocumentEdited = sides.contains(where: \.dirty)
        let relaxed = spacesBox.state == .on || caseBox.state == .on
        switch result.blocks.count {
        case 0: statusLabel.stringValue = relaxed ? "No differences with these options" : "The two files are the same"
        case 1: statusLabel.stringValue = "1 difference"
        default: statusLabel.stringValue = "\(result.blocks.count) differences"
        }
        let block = currentBlock
        toRightButton.isEnabled = block != nil && !sides[1].readOnly
        toLeftButton.isEnabled = block != nil && !sides[0].readOnly
        let row = selectedDataRow
        var texts = ["", ""]
        var ranges: (NSRange?, NSRange?) = (nil, nil)
        if result.rows.indices.contains(row) {
            texts = [text(result.rows[row], 0) ?? "", text(result.rows[row], 1) ?? ""]
            if result.rows[row].kind == .changed {
                let changed = Self.changedRanges(texts[0], texts[1])
                ranges = (changed.0, changed.1)
            }
        }
        for index in 0..<2 {
            let line = NSMutableAttributedString(string: index == 0 ? "◀  " : "▶  ",
                                                 attributes: [.font: font, .foregroundColor: Theme.dimmed])
            line.append(attributed(texts[index], marking: index == 0 ? ranges.0 : ranges.1))
            detailLabels[index].attributedStringValue = line
        }
    }

    @objc private func optionsChanged() {
        let row = selectedDataRow
        recompute()
        if row >= 0 { selectDataRow(row) }
        refreshChrome()
    }

    private var currentBlock: DiffBlock? {
        let row = selectedDataRow
        return result.blocks.first { $0.rows.contains(row) }
    }

    private func select(_ block: DiffBlock) {
        selectDataRow(block.rows.lowerBound)
        refreshChrome()
    }

    @objc private func nextDifference() {
        let row = selectedDataRow
        if let block = result.blocks.first(where: { $0.rows.lowerBound > row }) { select(block) } else { NSSound.beep() }
    }

    @objc private func previousDifference() {
        let row = selectedDataRow
        if let block = result.blocks.last(where: { $0.rows.upperBound <= row }) { select(block) } else { NSSound.beep() }
    }

    // MARK: Merging

    @objc private func copyToRight() { merge(from: 0, to: 1) }
    @objc private func copyToLeft() { merge(from: 1, to: 0) }

    @objc private func gutterToRight(_ sender: NSButton) {
        selectDataRow(sender.tag)
        merge(from: 0, to: 1)
    }

    @objc private func gutterToLeft(_ sender: NSButton) {
        selectDataRow(sender.tag)
        merge(from: 1, to: 0)
    }

    private func merge(from: Int, to: Int) {
        guard let block = currentBlock, !sides[to].readOnly else { return NSSound.beep() }
        undoStack.append(sides)
        if undoStack.count > 200 { undoStack.removeFirst() }
        let source = from == 0 ? block.left : block.right
        let target = to == 0 ? block.left : block.right
        sides[to].content.lines.replaceSubrange(target, with: sides[from].content.lines[source])
        sides[to].dirty = true
        let row = block.rows.lowerBound
        recompute()
        selectDataRow(row)
        refreshChrome()
    }

    /// Reached from Edit › Undo: takes back the last copied difference.
    @objc func undo(_ sender: Any?) {
        guard let previous = undoStack.popLast() else { return NSSound.beep() }
        let row = selectedDataRow
        sides = previous
        recompute()
        selectDataRow(max(row, 0))
        refreshChrome()
    }

    // MARK: Saving

    @objc private func saveLeft() { save(0) }
    @objc private func saveRight() { save(1) }

    @discardableResult
    private func save(_ index: Int) -> Bool {
        let side = sides[index]
        guard let data = side.content.text.data(using: side.encoding) ?? side.content.text.data(using: .utf8) else { return false }
        do {
            try data.write(to: side.url, options: .atomic)
        } catch {
            Dialogs.error("Cannot save “\(side.url.lastPathComponent)”", error.localizedDescription)
            return false
        }
        sides[index].dirty = false
        refreshChrome()
        return true
    }

    /// Saves whichever side has unsaved changes. Reached from Files › Save.
    @objc func saveDocument(_ sender: Any?) {
        for index in 0..<2 where sides[index].dirty { save(index) }
    }

    /// Asks about unsaved changes. Returns false when the window has to stay open.
    func confirmClose() -> Bool {
        let changed = (0..<2).filter { sides[$0].dirty }
        guard !changed.isEmpty else { return true }
        window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Save the merged changes?"
        alert.informativeText = changed.map { sides[$0].url.path }.joined(separator: "\n")
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return changed.allSatisfy { save($0) }
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }

    // MARK: Table

    private func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first else { return false }
        switch (Int(scalar.value), mods) {
        case (NSDownArrowFunctionKey, [.option]): nextDifference()
        case (NSUpArrowFunctionKey, [.option]): previousDifference()
        case (NSRightArrowFunctionKey, [.command]): copyToRight()
        case (NSLeftArrowFunctionKey, [.command]): copyToLeft()
        default: return false
        }
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? TintRowView ?? TintRowView()
        view.identifier = id
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, visible.indices.contains(row) else { return nil }
        let dataRow = visible[row]
        let entry = result.rows[dataRow]
        let id = column.identifier
        if id.rawValue == "gutter" {
            let cell = GutterCell.make(tableView, target: self, left: #selector(gutterToLeft(_:)), right: #selector(gutterToRight(_:)))
            let first = result.blocks.contains { $0.rows.lowerBound == dataRow }
            cell.toLeft.isHidden = !first || sides[0].readOnly
            cell.toRight.isHidden = !first || sides[1].readOnly
            cell.toLeft.tag = dataRow
            cell.toRight.tag = dataRow
            return cell
        }
        let side = id.rawValue == "ln" || id.rawValue == "left" ? 0 : 1
        let isNumber = id.rawValue.hasSuffix("n")
        let cell = FillCellView.make(tableView, id, font: font, alignment: isNumber ? .right : .left)
        let line = side == 0 ? entry.left : entry.right
        // Each side is coloured for what it holds: changed text, a line only it has, or nothing.
        switch entry.kind {
        case .same: cell.fill = nil
        case .changed: cell.fill = DiffColors.changedFill
        case .leftOnly, .rightOnly: cell.fill = line == nil ? DiffColors.missingFill : DiffColors.orphanFill
        }
        if isNumber {
            cell.textField?.attributedStringValue = NSAttributedString(
                string: line.map { String($0 + 1) } ?? "", attributes: [.font: font, .foregroundColor: Theme.dimmed])
        } else {
            let mine = text(entry, side) ?? ""
            var range: NSRange?
            if entry.kind == .changed, let theirs = text(entry, 1 - side) {
                let changed = side == 0 ? Self.changedRanges(mine, theirs) : Self.changedRanges(theirs, mine)
                range = side == 0 ? changed.0 : changed.1
            }
            cell.textField?.attributedStringValue = attributed(mine, marking: range)
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { refreshChrome() }
}

// MARK: - Compare and synchronise two folders

/// An outline view that offers keys to its owner first.
final class KeyOutlineView: NSOutlineView {
    var keyHandler: ((NSEvent) -> Bool)?
    var onFocus: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus?() }
        return ok
    }
}

/// A row of the folder comparison: a folder with rows below it, or one file.
private final class SyncNode {
    let name: String
    var children: [SyncNode] = []
    /// For a file: its index in the list of compared files.
    var entry: Int?
    var leftBytes: Int64 = 0, rightBytes: Int64 = 0
    var hasLeft = false, hasRight = false
    var differs = false, orphans = false

    init(name: String) { self.name = name }
}

/// Shows two folders as two aligned trees, coloured by what differs, and copies files across.
final class SyncWindowController: NSWindowController, NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let leftRoot: URL
    private let rightRoot: URL
    private let onDone: () -> Void
    /// Opens the comparison of two files. Set by the main window.
    var compareFiles: ((FileItem, FileItem) -> Void)?
    /// Shows one file. Set by the main window.
    var viewFile: ((FileItem) -> Void)?
    /// False when a side is an archive, a server or a plugin.
    private let bothLocal: Bool
    private var stopRequested = false
    private var stopButton: NSButton!
    /// With more rows than this the folders start closed, so a very large comparison stays quick.
    private static let expandLimit = 3000

    private var all: [SyncEntry] = []
    /// The folders that hold at least one file on each side, whatever the filter shows.
    private var foldersWithFiles: [Set<String>] = [[], []]
    private var root = SyncNode(name: "")
    private var working = false
    private var cancelled = false

    private let outline = KeyOutlineView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let filter = NSSegmentedControl(labels: ["All", "Differences", "Same"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let subfoldersBox = NSButton(checkboxWithTitle: "Subfolders", target: nil, action: nil)
    private let contentBox = NSButton(checkboxWithTitle: "Compare contents", target: nil, action: nil)
    private let directionPopup = NSPopUpButton()
    private var controls: [NSControl] = []
    private var syncButton: NSButton!
    private var copyButtons: [NSButton] = []

    init(left: URL, right: URL, onDone: @escaping () -> Void) {
        leftRoot = left
        rightRoot = right
        self.onDone = onDone
        bothLocal = Location.resolve(directory: left).isLocal && Location.resolve(directory: right).isLocal
        let window = makeAuxWindow(title: "\(left.lastPathComponent) ↔ \(right.lastPathComponent) — Folder Compare",
                                   size: NSSize(width: 1280, height: 720))
        super.init(window: window)
        window.delegate = self
        build()
        compare()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        filter.selectedSegment = 1
        filter.target = self
        filter.action = #selector(filterChanged)
        filter.toolTip = "Show every file, only the files that differ, or only the files that are the same"
        subfoldersBox.state = .on
        contentBox.toolTip = "Read both files to decide whether they are the same. Slower, but does not trust the dates."
        for box in [subfoldersBox, contentBox] {
            box.target = self
            box.action = #selector(compare)
            box.refusesFirstResponder = true
        }
        if !bothLocal {
            contentBox.isEnabled = false
            contentBox.toolTip = "Contents are compared only between two folders on this Mac."
        }
        let refresh = toolButton("Refresh", "Read both folders again", self, #selector(compare))
        stopButton = toolButton("Stop", "Stop reading and show what was found so far", self, #selector(stopComparing))
        stopButton.isEnabled = false
        let expand = toolButton("Expand All", "Open every folder", self, #selector(expandAll))
        let collapse = toolButton("Collapse All", "Close every folder", self, #selector(collapseAll))
        copyButtons = [toolButton("← Copy to Left", "Copy the selected rows from the right folder to the left one", self,
                                  #selector(copySelectedToLeft)),
                       toolButton("Copy to Right →", "Copy the selected rows from the left folder to the right one", self,
                                  #selector(copySelectedToRight))]
        let bar = NSStackView(views: [filter, subfoldersBox, contentBox, refresh, stopButton, expand, collapse, NSView(),
                                      copyButtons[0], copyButtons[1]])
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)

        func pathLabel(_ url: URL) -> NSTextField {
            let label = NSTextField(labelWithString: url.path)
            label.font = NSFont.boldSystemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingHead
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return label
        }
        let paths = NSStackView(views: [pathLabel(leftRoot), pathLabel(rightRoot)])
        paths.orientation = .horizontal
        paths.distribution = .fillEqually
        paths.spacing = 40
        paths.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 4, right: 10)

        let columns: [(String, String, CGFloat)] = [
            ("lname", "Name", 300), ("lsize", "Size", 84), ("ldate", "Modified", 128), ("action", "", 40),
            ("rname", "Name", 300), ("rsize", "Size", 84), ("rdate", "Modified", 128),
        ]
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = id == "action" ? 40 : 60
            if id == "action" { column.maxWidth = 40 }
            column.resizingMask = .userResizingMask
            outline.addTableColumn(column)
            if id == "lname" { outline.outlineTableColumn = column }
        }
        outline.style = .plain
        outline.rowHeight = Theme.rowHeight
        outline.intercellSpacing = NSSize(width: 0, height: 0)
        outline.indentationPerLevel = 16
        outline.columnAutoresizingStyle = .noColumnAutoresizing
        outline.autoresizesOutlineColumn = false
        outline.allowsMultipleSelection = true
        outline.focusRingType = .none
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.doubleAction = #selector(doubleClicked)
        outline.keyHandler = { [weak self] event in
            guard event.charactersIgnoringModifiers == " " else { return false }
            self?.cycleSelected()
            return true
        }
        let scroll = NSScrollView()
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitColumns), name: NSView.frameDidChangeNotification,
                                               object: scroll.contentView)
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        statusLabel.font = Theme.smallFont
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        func legend(_ text: String, _ color: NSColor) -> NSTextField {
            let label = NSTextField(labelWithString: "● " + text)
            label.font = Theme.smallFont
            label.textColor = color
            return label
        }
        directionPopup.addItems(withTitles: ["Both ways (newer file wins)", "Left → right", "Right → left"])
        directionPopup.target = self
        directionPopup.action = #selector(directionChanged)
        directionPopup.toolTip = "Which way Synchronise copies. The arrows in the middle show the result; click one to change it."
        syncButton = toolButton("Synchronise…", "Copy every file as the arrows in the middle show", self, #selector(synchronise))
        let bottom = NSStackView(views: [statusLabel, NSView(), legend("different or newer", DiffColors.differs),
                                         legend("only on one side", DiffColors.orphan), legend("older", DiffColors.older),
                                         directionPopup, syncButton])
        bottom.orientation = .horizontal
        bottom.spacing = 12
        bottom.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

        controls = [refresh, subfoldersBox, directionPopup, filter] + (bothLocal ? [contentBox] : [])
        let content = NSView()
        content.pin(verticalStack([bar, paths, separatorLine(), scroll, separatorLine(), bottom]))
        window?.contentView = content
        window?.initialFirstResponder = outline
        DispatchQueue.main.async { self.fitColumns() }
    }

    /// The two name columns share the width that the fixed columns leave, so both sides are always in view.
    @objc private func fitColumns() {
        guard let clip = outline.enclosingScrollView?.contentView else { return }
        let fixed = outline.tableColumns.filter { !$0.identifier.rawValue.hasSuffix("name") }.reduce(CGFloat(0)) { $0 + $1.width }
        let inset = outline.numberOfColumns > 0 ? outline.rect(ofColumn: 0).minX * 2 : 0
        let each = max((clip.bounds.width - fixed - inset - 2) / 2, 120)
        for column in outline.tableColumns where column.identifier.rawValue.hasSuffix("name") && abs(column.width - each) > 0.5 {
            column.width = each
        }
        // Whatever the table adds around its columns is taken off the two names.
        let over = outline.rect(ofColumn: outline.numberOfColumns - 1).maxX - clip.bounds.width
        if over > 0.5, each - over / 2 > 120 {
            for column in outline.tableColumns where column.identifier.rawValue.hasSuffix("name") { column.width = each - over / 2 - 1 }
        }
    }

    private var direction: FolderSync.Direction {
        [.both, .toRight, .toLeft][max(directionPopup.indexOfSelectedItem, 0)]
    }

    private func setWorking(_ on: Bool, _ status: String = "") {
        working = on
        for control in controls + [syncButton!] + copyButtons { control.isEnabled = !on }
        if on {
            statusLabel.stringValue = status
        } else {
            updateStatus()
        }
    }

    @objc private func compare() {
        guard !working else { return }
        setWorking(true, "Reading the folders…")
        stopRequested = false
        stopButton.isEnabled = true
        let options = FolderSync.Options(subfolders: subfoldersBox.state == .on, byContent: bothLocal && contentBox.state == .on,
                                         showHidden: Settings.showHidden, coarseDates: !bothLocal)
        let direction = self.direction
        let left = leftRoot, right = rightRoot
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var last = Date.distantPast
            let entries = FolderSync.withActions(
                FolderSync.compare(left: left, right: right, options: options, progress: { files, folder in
                    guard Date().timeIntervalSince(last) > 0.1 else { return }
                    last = Date()
                    DispatchQueue.main.async {
                        guard let self, self.working else { return }
                        self.statusLabel.stringValue = "Reading… \(files.formatted()) files found.  \(folder)"
                    }
                }, isCancelled: { self.map { $0.cancelled || $0.stopRequested } ?? true }),
                direction: direction)
            DispatchQueue.main.async {
                guard let self else { return }
                self.all = entries
                self.stopButton.isEnabled = false
                self.rebuildTree()
                self.setWorking(false)
            }
        }
    }

    @objc private func stopComparing() {
        stopRequested = true
        stopButton.isEnabled = false
        statusLabel.stringValue = "Stopping…"
    }

    @objc private func directionChanged() {
        all = FolderSync.withActions(all, direction: direction)
        outline.reloadData()
        updateStatus()
    }

    @objc private func filterChanged() { rebuildTree() }

    // MARK: Tree

    private func rebuildTree() {
        let mode = filter.selectedSegment
        root = SyncNode(name: "")
        foldersWithFiles = [[], []]
        for entry in all {
            var path = (entry.path as NSString).deletingLastPathComponent
            while !path.isEmpty {
                if entry.left != nil { foldersWithFiles[0].insert(path) }
                if entry.right != nil { foldersWithFiles[1].insert(path) }
                path = (path as NSString).deletingLastPathComponent
            }
        }
        var shown = 0
        var folders: [String: SyncNode] = ["": root]
        func folder(_ path: String) -> SyncNode {
            if let known = folders[path] { return known }
            let node = SyncNode(name: (path as NSString).lastPathComponent)
            node.hasLeft = foldersWithFiles[0].contains(path)
            node.hasRight = foldersWithFiles[1].contains(path)
            folder((path as NSString).deletingLastPathComponent).children.append(node)
            folders[path] = node
            return node
        }
        for (index, entry) in all.enumerated() {
            let same = entry.state == .equal
            if (mode == 1 && same) || (mode == 2 && !same) { continue }
            let leaf = SyncNode(name: (entry.path as NSString).lastPathComponent)
            leaf.entry = index
            shown += 1
            folder((entry.path as NSString).deletingLastPathComponent).children.append(leaf)
        }
        summarise(root)
        outline.reloadData()
        if shown <= Self.expandLimit { outline.expandItem(nil, expandChildren: true) }
        updateStatus()
    }

    /// Adds up sizes and what differs below a folder, and puts folders before files.
    private func summarise(_ node: SyncNode) {
        if let index = node.entry {
            let entry = all[index]
            node.leftBytes = entry.left?.size ?? 0
            node.rightBytes = entry.right?.size ?? 0
            node.hasLeft = entry.left != nil
            node.hasRight = entry.right != nil
            node.orphans = entry.state == .leftOnly || entry.state == .rightOnly
            node.differs = entry.state != .equal && !node.orphans
            return
        }
        node.children.sort { a, b in
            if (a.entry == nil) != (b.entry == nil) { return a.entry == nil }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        for child in node.children {
            summarise(child)
            node.leftBytes += child.leftBytes
            node.rightBytes += child.rightBytes
            node.differs = node.differs || child.differs
            node.orphans = node.orphans || child.orphans
        }
    }

    private func entries(below node: SyncNode) -> [Int] {
        if let index = node.entry { return [index] }
        return node.children.flatMap { entries(below: $0) }
    }

    private func selectedEntries() -> [Int] {
        var found = Set<Int>()
        for row in outline.selectedRowIndexes {
            if let node = outline.item(atRow: row) as? SyncNode { found.formUnion(entries(below: node)) }
        }
        return found.sorted()
    }

    @objc private func expandAll() { outline.expandItem(nil, expandChildren: true) }
    @objc private func collapseAll() { outline.collapseItem(nil, collapseChildren: true) }

    private func updateStatus() {
        guard !working else { return }
        let toRight = all.filter { $0.action == .copyToRight }.count
        let toLeft = all.filter { $0.action == .copyToLeft }.count
        let equal = all.filter { $0.state == .equal }.count
        let orphans = all.filter { $0.state == .leftOnly || $0.state == .rightOnly }.count
        statusLabel.stringValue = all.isEmpty ? "Both folders are empty"
            : (stopRequested ? "Stopped early, the list is not complete.  " : "") + "\(all.count) files: \(equal) same, \(all.count - equal - orphans) different, \(orphans) on one side only."
                + "  Synchronise would copy \(toRight) to the right and \(toLeft) to the left."
        syncButton.isEnabled = toRight + toLeft > 0
        let selection = !outline.selectedRowIndexes.isEmpty
        for button in copyButtons { button.isEnabled = selection }
    }

    // MARK: Changing what Synchronise does

    private func cycle(_ index: Int) {
        let choices = all[index].possibleActions
        guard choices.count > 1 else { return }
        let now = choices.firstIndex(of: all[index].action) ?? -1
        all[index].action = choices[(now + 1) % choices.count]
    }

    @objc private func clicked() {
        guard !working, outline.clickedRow >= 0, outline.clickedColumn == outline.column(withIdentifier: .init("action")),
              let node = outline.item(atRow: outline.clickedRow) as? SyncNode, let index = node.entry else { return }
        cycle(index)
        outline.reloadData(forRowIndexes: IndexSet(integer: outline.clickedRow),
                           columnIndexes: IndexSet(integersIn: 0..<outline.numberOfColumns))
        updateStatus()
    }

    private func cycleSelected() {
        guard !working else { return }
        for row in outline.selectedRowIndexes {
            if let node = outline.item(atRow: row) as? SyncNode, let index = node.entry { cycle(index) }
        }
        outline.reloadData(forRowIndexes: outline.selectedRowIndexes,
                           columnIndexes: IndexSet(integersIn: 0..<outline.numberOfColumns))
        updateStatus()
    }

    /// A double click opens a folder, compares a file that is on both sides, or shows a file that is on one.
    @objc private func doubleClicked() {
        guard outline.clickedRow >= 0, let node = outline.item(atRow: outline.clickedRow) as? SyncNode else { return }
        guard let index = node.entry else {
            if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
            return
        }
        let entry = all[index]
        if let left = entry.left, let right = entry.right {
            compareFiles?(left, right)
        } else if let only = entry.left ?? entry.right {
            viewFile?(only)
        }
    }

    // MARK: Copying

    @objc private func copySelectedToRight() { copySelected(.copyToRight) }
    @objc private func copySelectedToLeft() { copySelected(.copyToLeft) }

    private func copySelected(_ action: SyncEntry.Action) {
        guard !working else { return }
        var work: [SyncEntry] = []
        for index in selectedEntries() {
            var entry = all[index]
            let hasSource = action == .copyToRight ? entry.left != nil : entry.right != nil
            if hasSource && entry.state != .equal {
                entry.action = action
                work.append(entry)
            }
        }
        guard !work.isEmpty else {
            return Dialogs.info("Nothing to copy in that direction", "The selected rows are the same on both sides, or exist only on the other side.")
        }
        let side = action == .copyToRight ? "right" : "left"
        confirmAndRun(work, title: "Copy \(work.count) file(s) to the \(side)?", okTitle: "Copy")
    }

    @objc private func synchronise() {
        guard !working else { return }
        let work = all.filter { $0.action != .none }
        guard !work.isEmpty else { return }
        confirmAndRun(work, title: "Synchronise the two folders?", okTitle: "Synchronise")
    }

    private func confirmAndRun(_ work: [SyncEntry], title: String, okTitle: String) {
        let toRight = work.filter { $0.action == .copyToRight }.count
        let replaced = work.filter { $0.left != nil && $0.right != nil }.count
        var message = "\(toRight) file(s) are copied to the right and \(work.count - toRight) to the left."
        if replaced > 0 { message += "\n\(replaced) existing file(s) are replaced. This cannot be undone." }
        guard Dialogs.confirm(title: title, message: message, okTitle: okTitle, destructive: replaced > 0) else { return }
        setWorking(true, "Copying…")
        let left = leftRoot, right = rightRoot
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var last = Date.distantPast
            let failures = FolderSync.apply(work, left: left, right: right, progress: { done, total, path in
                guard Date().timeIntervalSince(last) > 0.1 else { return }
                last = Date()
                DispatchQueue.main.async { self?.statusLabel.stringValue = "Copying \(done + 1) of \(total): \(path)" }
            }, isCancelled: { self?.cancelled ?? true })
            DispatchQueue.main.async {
                guard let self else { return }
                self.setWorking(false)
                self.onDone()
                if !failures.isEmpty {
                    var lines = failures.prefix(12).map { "\($0.path)\n    \($0.message)" }
                    if failures.count > 12 { lines.append("… and \(failures.count - 12) more") }
                    Dialogs.error("\(failures.count) file(s) were not copied", lines.joined(separator: "\n"))
                }
                self.compare()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        cancelled = true
    }

    // MARK: Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? SyncNode) ?? root).children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? SyncNode) ?? root).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? SyncNode)?.entry == nil
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("row")
        let view = outlineView.makeView(withIdentifier: id, owner: nil) as? TintRowView ?? TintRowView()
        view.identifier = id
        return view
    }

    func outlineViewSelectionDidChange(_ notification: Notification) { updateStatus() }

    /// The colour of one side of a row.
    private func color(_ node: SyncNode, side: Int) -> NSColor {
        guard let index = node.entry else {
            return node.differs ? DiffColors.differs : (node.orphans ? DiffColors.orphan : Theme.text)
        }
        switch all[index].state {
        case .equal: return Theme.text
        case .different: return DiffColors.differs
        case .leftNewer: return side == 0 ? DiffColors.differs : DiffColors.older
        case .rightNewer: return side == 1 ? DiffColors.differs : DiffColors.older
        case .leftOnly, .rightOnly: return DiffColors.orphan
        }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let column = tableColumn, let node = item as? SyncNode else { return nil }
        let id = column.identifier.rawValue
        let entry = node.entry.map { all[$0] }
        if id == "action" {
            let cell = FillCellView.make(outlineView, column.identifier, font: NSFont.boldSystemFont(ofSize: 13), alignment: .center)
            var text = "", color = Theme.dimmed
            if let entry {
                switch entry.action {
                case .copyToRight: (text, color) = ("→", .systemGreen)
                case .copyToLeft: (text, color) = ("←", .systemBlue)
                case .none: (text, color) = entry.state == .equal ? ("=", Theme.dimmed)
                    : (entry.state == .different ? ("≠", DiffColors.differs) : ("–", Theme.dimmed))
                }
                cell.toolTip = "What Synchronise does with this file. Click to change."
            } else {
                text = node.differs || node.orphans ? "≠" : "="
                color = node.differs ? DiffColors.differs : (node.orphans ? DiffColors.orphan : Theme.dimmed)
                cell.toolTip = nil
            }
            cell.textField?.stringValue = text
            cell.textField?.textColor = color
            return cell
        }
        let side = id.hasPrefix("l") ? 0 : 1
        let present = side == 0 ? node.hasLeft : node.hasRight
        let isName = id.hasSuffix("name")
        let cell = FillCellView.make(outlineView, column.identifier, font: Theme.font,
                                     alignment: id.hasSuffix("size") ? .right : .left, icon: isName)
        cell.textField?.lineBreakMode = .byTruncatingMiddle
        // The side that lacks the file is greyed, so a gap is easy to see.
        cell.fill = present ? nil : DiffColors.missingFill
        var text = ""
        if present {
            let item = side == 0 ? entry?.left : entry?.right
            switch id.dropFirst() {
            case "name": text = node.name
            case "size": text = entry == nil ? "" : Format.size(side == 0 ? node.leftBytes : node.rightBytes)
            default: text = item.map { Format.date($0.modified) } ?? ""
            }
        }
        if isName {
            // The left name is indented by the outline itself; the right name follows it by hand.
            if side == 1 { cell.indent.constant = CGFloat(outlineView.level(forItem: node)) * outlineView.indentationPerLevel + 18 }
            let item = side == 0 ? entry?.left : entry?.right
            cell.imageView?.image = !present ? nil : (item.map(IconCache.icon(for:)) ?? NSWorkspace.shared.icon(for: .folder))
        }
        cell.textField?.stringValue = text
        cell.textField?.textColor = color(node, side: side)
        return cell
    }
}

// MARK: - Password question for ssh

/// ssh runs the app again with its question as the argument and reads the answer from the output.
enum Askpass {
    static func run() -> Never {
        let question = CommandLine.arguments.dropFirst().joined(separator: " ")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "McCommander — SFTP"
        alert.informativeText = question
        if question.contains("yes/no") {
            // A server this Mac has not seen before: ssh shows its fingerprint and asks whether to trust it.
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Trust This Server")
            if alert.runModal() == .alertSecondButtonReturn {
                print("yes")
                exit(0)
            }
            exit(1)
        }
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            print(field.stringValue)
            exit(0)
        }
        exit(1)
    }
}
