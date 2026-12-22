import AppKit

/// The "Colours and Fonts" page of the Customise window. Every change shows at once.
final class AppearancePane: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private var fonts: [(popup: NSPopUpButton, field: NSTextField, stepper: NSStepper)] = []
    private var wells: [NSColorWell] = []
    private let slider = NSSlider(value: 96, minValue: 48, maxValue: 256, target: nil, action: nil)
    private let table = NSTableView()
    private var rules = Theme.typeRules

    init() {
        super.init(frame: .zero)
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }

        for (tag, title) in ["Font of the file list:", "Font of text windows:"].enumerated() {
            grid.addRow(with: [label(title), fontRow(tag)])
        }
        slider.target = self
        slider.action = #selector(thumbnailChanged)
        slider.isContinuous = false
        slider.widthAnchor.constraint(equalToConstant: 220).isActive = true
        slider.setAccessibilityLabel("Size of thumbnails")
        grid.addRow(with: [label("Size of thumbnails:"), slider])
        for (index, slot) in Theme.Slot.allCases.enumerated() {
            let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 22))
            well.tag = index
            well.target = self
            well.action = #selector(colorChanged(_:))
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
            well.heightAnchor.constraint(equalToConstant: 22).isActive = true
            well.setAccessibilityLabel(slot.title)
            wells.append(well)
            grid.addRow(with: [label(slot.title + ":"), well])
            grid.row(at: grid.numberOfRows - 1).rowAlignment = .none
            grid.row(at: grid.numberOfRows - 1).yPlacement = .center
        }

        let note = label("Text windows are the viewer, the editor, the comparison and the terminal; open windows keep their font. "
            + "A colour you choose is the same in light and dark mode.")
        note.font = Theme.smallFont
        note.textColor = Theme.dimmed
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 0
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for (id, title, width) in [("mask", "Files that match (the first line that fits counts)", CGFloat(500)), ("color", "Colour", 70)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.style = .plain
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        func button(_ title: String, _ action: Selector) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            return button
        }
        let bar = NSStackView(views: [button("Add File Type", #selector(addRule)), button("Remove", #selector(removeRule)), NSView(),
                                      button("All Standard", #selector(resetAll))])
        bar.orientation = .horizontal
        let form = NSStackView(views: [grid, NSView()])
        form.orientation = .horizontal
        let stack = verticalStack([form, note, scroll, bar])
        stack.spacing = 10
        pin(stack, insets: NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12))
        load()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func fontRow(_ tag: Int) -> NSView {
        let popup = NSPopUpButton()
        popup.tag = tag
        popup.target = self
        popup.action = #selector(fontChanged(_:))
        popup.addItem(withTitle: "Standard")
        popup.menu?.addItem(.separator())
        let manager = NSFontManager.shared
        let families = tag == 0 ? manager.availableFontFamilies.filter { !$0.hasPrefix(".") }
            : Array(Set((manager.availableFontNames(with: .fixedPitchFontMask) ?? [])
                .compactMap { NSFont(name: $0, size: 12)?.familyName }.filter { !$0.hasPrefix(".") })).sorted()
        popup.addItems(withTitles: families)
        popup.widthAnchor.constraint(equalToConstant: 220).isActive = true
        popup.setAccessibilityLabel(tag == 0 ? "Font of the file list" : "Font of text windows")
        let field = NSTextField(string: "")
        field.tag = tag
        field.alignment = .right
        field.target = self
        field.action = #selector(sizeTyped(_:))
        field.widthAnchor.constraint(equalToConstant: 40).isActive = true
        field.setAccessibilityLabel("Font size")
        let stepper = NSStepper()
        stepper.tag = tag
        stepper.minValue = Theme.sizes.lowerBound
        stepper.maxValue = Theme.sizes.upperBound
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(sizeStepped(_:))
        fonts.append((popup, field, stepper))
        let row = NSStackView(views: [popup, field, stepper])
        row.orientation = .horizontal
        row.spacing = 6
        return row
    }

    /// Shows what is set now.
    private func load() {
        for (tag, controls) in fonts.enumerated() {
            let family = Theme.family(text: tag == 1)
            if family.isEmpty || controls.popup.item(withTitle: family) == nil { controls.popup.selectItem(at: 0) }
            else { controls.popup.selectItem(withTitle: family) }
            controls.stepper.doubleValue = Theme.size(text: tag == 1)
            controls.field.stringValue = String(format: "%g", controls.stepper.doubleValue)
        }
        for well in wells { well.color = Theme.color(for: Theme.Slot.allCases[well.tag]) }
        slider.doubleValue = Double(Settings.thumbnailSize)
    }

    private func applyFont(_ tag: Int) {
        let popup = fonts[tag].popup
        Theme.setFont(family: popup.indexOfSelectedItem == 0 ? "" : popup.titleOfSelectedItem ?? "",
                      size: fonts[tag].stepper.doubleValue, text: tag == 1)
        load()
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) { applyFont(sender.tag) }
    @objc private func sizeStepped(_ sender: NSStepper) { applyFont(sender.tag) }

    @objc private func sizeTyped(_ sender: NSTextField) {
        // The stepper keeps the number within its limits; text that is no number leaves the size as it was.
        if let size = Double(sender.stringValue.replacingOccurrences(of: ",", with: ".")) { fonts[sender.tag].stepper.doubleValue = size }
        applyFont(sender.tag)
    }

    @objc private func colorChanged(_ sender: NSColorWell) { Theme.setColor(sender.color, for: Theme.Slot.allCases[sender.tag]) }
    @objc private func thumbnailChanged() { Settings.thumbnailSize = CGFloat(slider.doubleValue) }

    @objc private func resetAll() {
        Theme.reset()
        Settings.thumbnailSize = 96
        rules = []
        table.reloadData()
        load()
    }

    // MARK: File types

    @objc private func addRule() {
        rules.append(Theme.TypeRule(mask: "*.txt", color: .systemBlue))
        Theme.typeRules = rules
        table.reloadData()
        table.editColumn(0, row: rules.count - 1, with: nil, select: true)
    }

    @objc private func removeRule() {
        guard rules.indices.contains(table.selectedRow) else { return NSSound.beep() }
        rules.remove(at: table.selectedRow)
        Theme.typeRules = rules
        table.reloadData()
    }

    @objc private func maskChanged(_ sender: NSTextField) {
        let row = table.row(for: sender)
        guard rules.indices.contains(row), rules[row].mask != sender.stringValue else { return }
        rules[row].mask = sender.stringValue
        Theme.typeRules = rules
    }

    @objc private func ruleColorChanged(_ sender: NSColorWell) {
        let row = table.row(for: sender)
        guard rules.indices.contains(row) else { return }
        rules[row].color = sender.color
        Theme.typeRules = rules
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rules.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        if tableColumn?.identifier.rawValue == "mask" {
            let field = NSTextField(string: rules[row].mask)
            field.isBordered = false
            field.drawsBackground = false
            field.placeholderString = "*.jpg;*.png"
            field.target = self
            field.action = #selector(maskChanged(_:))
            field.cell?.sendsActionOnEndEditing = true
            cell.pin(field, insets: NSEdgeInsets(top: 3, left: 2, bottom: 2, right: 2))
            cell.textField = field
        } else {
            let well = NSColorWell()
            well.color = rules[row].color
            well.target = self
            well.action = #selector(ruleColorChanged(_:))
            well.setAccessibilityLabel("Colour for " + rules[row].mask)
            cell.pin(well, insets: NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4))
        }
        return cell
    }
}
