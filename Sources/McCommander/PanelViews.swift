import AppKit

/// The file list. Keys are offered to the panel first; the table handles what the panel leaves.
final class FileTableView: NSTableView {
    var keyHandler: ((NSEvent) -> Bool)?
    var onFocus: (() -> Void)?
    /// Marks or unmarks a row and puts the cursor on it.
    var onPaintMark: ((Int, Bool) -> Void)?
    /// Marks everything from the cursor to a row.
    var onMarkRange: ((Int) -> Void)?
    var isRowMarked: ((Int) -> Bool)?
    var contextMenuProvider: (() -> NSMenu?)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onSelectAll: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus?() }
        return ok
    }

    override func mouseDown(with event: NSEvent) {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if mods == [.shift], row >= 0 {
            window?.makeFirstResponder(self)
            onMarkRange?(row)
            return
        }
        if mods == [.command], row >= 0 {
            window?.makeFirstResponder(self)
            paintMarks(in: self, with: event, from: row, on: isRowMarked?(row) != true, rowAt: rowOrNil, set: onPaintMark)
            return
        }
        super.mouseDown(with: event)
    }

    /// A drag with the right button marks the files it passes, as in Total Commander. A right click without
    /// a drag opens the context menu when the button is let go.
    override func rightMouseDown(with event: NSEvent) {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, rightDragLeaves(row, in: self, rowAt: rowOrNil) else { return super.rightMouseDown(with: event) }
        window?.makeFirstResponder(self)
        paintMarks(in: self, with: event, from: row, on: isRowMarked?(row) != true, rowAt: rowOrNil, set: onPaintMark)
    }

    private func rowOrNil(_ point: NSPoint) -> Int? {
        let row = self.row(at: point)
        return row >= 0 ? row : nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        window?.makeFirstResponder(self)
        if row >= 0 {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return contextMenuProvider?()
    }

    override func selectAll(_ sender: Any?) { onSelectAll?() }

    /// A table that selects one row at a time switches Select All off. Here it marks all files, so it stays on.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(selectAll(_:)) || super.validateUserInterfaceItem(item)
    }

    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }
}

/// Waits to see what a press of the right button on a file becomes. True when the mouse moved on to another
/// file with the button held, false when the button was let go first.
func rightDragLeaves(_ start: Int, in view: NSView, rowAt: (NSPoint) -> Int?) -> Bool {
    while let event = view.window?.nextEvent(matching: [.rightMouseDragged, .rightMouseUp]) {
        if event.type == .rightMouseUp { return false }
        if let row = rowAt(view.convert(event.locationInWindow, from: nil)), row != start { return true }
    }
    return false
}

/// Marks or unmarks the file that was pressed, then every file the mouse passes until the button is let go.
func paintMarks(in view: NSView, with press: NSEvent, from start: Int, on: Bool, rowAt: (NSPoint) -> Int?,
                set: ((Int, Bool) -> Void)?) {
    let right = press.type == .rightMouseDown
    let up: NSEvent.EventType = right ? .rightMouseUp : .leftMouseUp
    var last = start
    set?(start, on)
    while let event = view.window?.nextEvent(matching: right ? [.rightMouseDragged, .rightMouseUp]
                                                             : [.leftMouseDragged, .leftMouseUp]), event.type != up {
        view.autoscroll(with: event)
        guard let row = rowAt(view.convert(event.locationInWindow, from: nil)), row != last else { continue }
        // Every file in between, so a fast drag does not skip any.
        for passed in stride(from: last, through: row, by: row > last ? 1 : -1) where passed != last { set?(passed, on) }
        last = row
    }
}

/// Draws the cursor: a filled bar in the active panel, a thin frame in the other one.
final class FileRowView: NSTableRowView {
    var panelActive = false {
        didSet { if oldValue != panelActive { needsDisplay = true } }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        if panelActive {
            Theme.cursorFill.setFill()
            bounds.fill(using: .sourceOver)
        }
        (panelActive ? Theme.cursorBorder : Theme.cursorBorderInactive).setStroke()
        let frame = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        frame.lineWidth = 1
        frame.stroke()
    }
}

/// The path line above a file list. A click turns it into an edit field.
final class PathField: NSTextField {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if isEditable {
            super.mouseDown(with: event)
        } else {
            onClick?()
        }
    }
}

/// A view with a solid, appearance-aware background colour.
final class ColorView: NSView {
    var color: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        dirtyRect.fill()
    }
}

func smallButton(_ title: String, tooltip: String, target: AnyObject?, action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.bezelStyle = .recessed
    button.controlSize = .small
    button.font = Theme.smallFont
    button.toolTip = tooltip
    button.setContentHuggingPriority(.required, for: .horizontal)
    button.refusesFirstResponder = true
    return button
}
