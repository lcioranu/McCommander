import AppKit

/// The file list. Keys are offered to the panel first; the table handles what the panel leaves.
final class FileTableView: NSTableView {
    var keyHandler: ((NSEvent) -> Bool)?
    var onFocus: (() -> Void)?
    var onToggleMark: ((Int) -> Void)?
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
        if event.modifierFlags.contains(.command), row >= 0 {
            window?.makeFirstResponder(self)
            onToggleMark?(row)
            return
        }
        super.mouseDown(with: event)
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
    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }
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
