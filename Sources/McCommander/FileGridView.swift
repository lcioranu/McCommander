import AppKit
import McCommanderCore
import QuickLookThumbnailing

/// How a panel shows its files.
enum ViewMode: String {
    /// One file per line, with columns.
    case full
    /// Names only, in several columns that run on to the right.
    case brief
    /// A picture of every file with its name below.
    case thumbnails
}

/// Shows the files of a panel as short columns of names or as thumbnails.
///
/// It only draws and reports clicks. The cursor and the marks belong to the panel, as with the file list.
final class FileGridView: NSView, NSDraggingSource {
    var mode: ViewMode = .brief
    var items: [FileItem] = [] {
        didSet {
            nameWidth = nil
            layoutItems()
        }
    }
    var cursor = -1 {
        didSet {
            guard cursor != oldValue else { return }
            redraw(oldValue)
            redraw(cursor)
        }
    }
    var panelActive = false { didSet { if oldValue != panelActive { redraw(cursor) } } }
    var isMarked: (FileItem) -> Bool = { _ in false }

    var keyHandler: ((NSEvent) -> Bool)?
    var onFocus: (() -> Void)?
    var onSelect: ((Int) -> Void)?
    var onOpen: (() -> Void)?
    var onPaintMark: ((Int, Bool) -> Void)?
    var onMarkRange: ((Int) -> Void)?
    var contextMenuProvider: (() -> NSMenu?)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onSelectAll: (() -> Void)?
    /// The file to drag, or nil when it cannot leave the panel this way.
    var dragItem: ((Int) -> NSURL?)?
    var dropOperation: ((NSDraggingInfo) -> NSDragOperation)?
    var onDrop: ((NSDraggingInfo) -> Bool)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: Layout

    private var cell = NSSize(width: 160, height: 19)
    /// Files per column in the brief view, per row with thumbnails.
    private var perLine = 1
    private var nameWidth: CGFloat?
    private var thumbnail: CGFloat { Settings.thumbnailSize }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        guard let clip = superview as? NSClipView else { return }
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipChanged), name: NSView.frameDidChangeNotification, object: clip)
        layoutItems()
    }

    @objc private func clipChanged() {
        layoutItems()
        scrollToCursor()
    }

    /// Call after a font or the size of the thumbnails changed.
    func themeChanged() {
        nameWidth = nil
        layoutItems()
    }

    private func layoutItems() {
        guard let clip = superview as? NSClipView else { return }
        let space = clip.bounds.size
        var size = space
        if mode == .brief {
            if nameWidth == nil {
                // The longest names in letters are the widest on screen, near enough.
                let longest = items.lazy.map(\.name).sorted { $0.utf16.count > $1.utf16.count }.prefix(5)
                nameWidth = longest.map { ($0 as NSString).size(withAttributes: [.font: Theme.font]).width }.max() ?? 0
            }
            let widest = max(120, min(420, space.width))
            cell = NSSize(width: min(max(ceil(nameWidth!) + 34, 120), widest), height: Theme.rowHeight)
            perLine = max(Int(space.height / cell.height), 1)
            size.width = max(CGFloat((items.count + perLine - 1) / perLine) * cell.width, space.width)
        } else {
            let wanted = NSSize(width: thumbnail + 28, height: thumbnail + 14 + labelHeight)
            perLine = max(Int(space.width / wanted.width), 1)
            // The rest of the width is shared out, so the pictures fill the panel evenly.
            cell = NSSize(width: max(floor(space.width / CGFloat(perLine)), 40), height: wanted.height)
            size.height = max(CGFloat((items.count + perLine - 1) / perLine) * cell.height, space.height)
        }
        if frame.size != size { setFrameSize(size) }
        needsDisplay = true
    }

    private var labelHeight: CGFloat { (Theme.rowHeight - 4) * 2 }

    private func rect(_ index: Int) -> NSRect {
        let line = index / perLine, place = index % perLine
        let origin = mode == .brief ? NSPoint(x: CGFloat(line) * cell.width, y: CGFloat(place) * cell.height)
            : NSPoint(x: CGFloat(place) * cell.width, y: CGFloat(line) * cell.height)
        return NSRect(origin: origin, size: cell)
    }

    func index(at point: NSPoint) -> Int? {
        guard point.x >= 0, point.y >= 0 else { return nil }
        let column = Int(point.x / cell.width), row = Int(point.y / cell.height)
        guard mode == .brief ? row < perLine : column < perLine else { return nil }
        let index = mode == .brief ? column * perLine + row : row * perLine + column
        return items.indices.contains(index) ? index : nil
    }

    private func indexes(in area: NSRect) -> Range<Int> {
        let first = mode == .brief ? Int(max(area.minX, 0) / cell.width) : Int(max(area.minY, 0) / cell.height)
        let last = mode == .brief ? Int(max(area.maxX, 0) / cell.width) : Int(max(area.maxY, 0) / cell.height)
        let lower = min(first * perLine, items.count)
        return lower..<max(min((last + 1) * perLine, items.count), lower)
    }

    func redraw(_ index: Int) {
        if items.indices.contains(index) { setNeedsDisplay(rect(index)) }
    }

    func scrollToCursor() {
        if items.indices.contains(cursor) { scrollToVisible(rect(cursor)) }
    }

    /// How many files fit on the screen, less one line.
    var pageCount: Int {
        let lines = mode == .brief ? visibleRect.width / cell.width : visibleRect.height / cell.height
        return max(Int(lines) - (mode == .brief ? 0 : 1), 1) * perLine
    }

    /// Where an arrow key leads from `index`.
    func neighbour(of index: Int, right dx: Int, down dy: Int) -> Int {
        let along = mode == .brief ? dy : dx, across = mode == .brief ? dx : dy
        if along != 0 { return min(max(index + along, 0), items.count - 1) }
        let target = index + across * perLine
        if target < 0 { return mode == .brief ? 0 : index }
        if target < items.count { return target }
        // Below the last full line: go to the last file, unless the cursor is already in its line.
        return mode == .brief || index / perLine < (items.count - 1) / perLine ? items.count - 1 : index
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.setFill()
        dirtyRect.fill()
        for index in indexes(in: dirtyRect) where needsToDraw(rect(index)) {
            let area = rect(index), item = items[index]
            if index == cursor {
                if panelActive {
                    Theme.cursorFill.setFill()
                    area.fill(using: .sourceOver)
                }
                (panelActive ? Theme.cursorBorder : Theme.cursorBorderInactive).setStroke()
                NSBezierPath(rect: area.insetBy(dx: 0.5, dy: 0.5)).stroke()
            }
            let style = NSMutableParagraphStyle()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Theme.font, .foregroundColor: Theme.color(of: item, marked: isMarked(item)), .paragraphStyle: style,
            ]
            let fade: CGFloat = item.isHidden ? 0.5 : 1
            if mode == .brief {
                style.lineBreakMode = .byTruncatingMiddle
                let icon = NSRect(x: area.minX + 6, y: area.midY - 8, width: 16, height: 16)
                draw(IconCache.icon(for: item), in: icon, fade)
                (item.name as NSString).draw(in: NSRect(x: area.minX + 26, y: area.minY + 2, width: area.width - 32,
                                                        height: area.height - 2), withAttributes: attributes)
            } else {
                style.lineBreakMode = .byWordWrapping
                style.alignment = .center
                let box = NSRect(x: area.midX - thumbnail / 2, y: area.minY + 6, width: thumbnail, height: thumbnail)
                if let picture = Thumbnails.shared.picture(for: item, size: thumbnail, ready: { [weak self] in self?.pictureArrived(item) }) {
                    draw(picture, in: box, fade)
                } else {
                    draw(IconCache.icon(for: item), in: box.insetBy(dx: thumbnail / 6, dy: thumbnail / 6), fade)
                }
                (item.name as NSString).draw(
                    with: NSRect(x: area.minX + 4, y: box.maxY + 4, width: area.width - 8, height: labelHeight),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
            }
        }
    }

    /// Draws a picture as large as fits, in its own proportions.
    private func draw(_ image: NSImage, in box: NSRect, _ fade: CGFloat) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(box.width / image.size.width, box.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: fade, respectFlipped: true, hints: nil)
    }

    private func pictureArrived(_ item: FileItem) {
        let shown = indexes(in: visibleRect)
        if let index = shown.first(where: { items[$0].url == item.url }) { redraw(index) }
    }

    // MARK: Keyboard and mouse

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) != true { super.keyDown(with: event) }
    }

    override func becomeFirstResponder() -> Bool {
        onFocus?()
        return true
    }

    private var pressed: (index: Int, at: NSPoint)?

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        pressed = nil
        guard let index = index(at: point) else { return }
        let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if mods == [.shift] { onMarkRange?(index); return }
        if mods == [.command] {
            paintMarks(in: self, with: event, from: index, on: !isMarked(items[index]), rowAt: index(at:), set: onPaintMark)
            return
        }
        onSelect?(index)
        if event.clickCount == 2 { onOpen?() } else { pressed = (index, point) }
    }

    /// A drag with the right button marks the files it passes; a right click alone opens the context menu.
    override func rightMouseDown(with event: NSEvent) {
        guard let start = index(at: convert(event.locationInWindow, from: nil)),
              rightDragLeaves(start, in: self, rowAt: index(at:)) else { return super.rightMouseDown(with: event) }
        window?.makeFirstResponder(self)
        paintMarks(in: self, with: event, from: start, on: !isMarked(items[start]), rowAt: index(at:), set: onPaintMark)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let start = pressed, hypot(point.x - start.at.x, point.y - start.at.y) > 4 else { return }
        pressed = nil
        guard items.indices.contains(start.index), let url = dragItem?(start.index) else { return }
        let dragged = NSDraggingItem(pasteboardWriter: url)
        let side: CGFloat = mode == .brief ? 16 : 48
        dragged.setDraggingFrame(NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                                 contents: IconCache.icon(for: items[start.index]))
        beginDraggingSession(with: [dragged], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.copy, .move] : [.copy, .move, .link]
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation?(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation?(sender) ?? [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onDrop?(sender) ?? false }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        if let index = index(at: convert(event.locationInWindow, from: nil)) { onSelect?(index) }
        return contextMenuProvider?()
    }

    override func selectAll(_ sender: Any?) { onSelectAll?() }
    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { "Files" }

    override func accessibilityChildren() -> [Any]? {
        indexes(in: visibleRect).map { index in
            let element = NSAccessibilityElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityLabel(items[index].name + (isMarked(items[index]) ? ", marked" : ""))
            element.setAccessibilityFrameInParentSpace(convertForAccessibility(rect(index)))
            element.setAccessibilitySelected(index == cursor)
            return element
        }
    }

    /// Accessibility counts from the bottom of the view.
    private func convertForAccessibility(_ area: NSRect) -> NSRect {
        NSRect(x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height)
    }
}

/// Pictures of files, made by Quick Look in the background and kept while there is room.
final class Thumbnails {
    static let shared = Thumbnails()

    private let cache = NSCache<NSString, NSImage>()
    private var waiting: [String: [() -> Void]] = [:]
    private var failed = Set<String>()

    private init() { cache.countLimit = 1500 }

    /// The picture, when there is one. Otherwise starts making it and calls `ready` later. Main thread only.
    func picture(for item: FileItem, size: CGFloat, ready: @escaping () -> Void) -> NSImage? {
        guard !item.isParent, !item.isBrowsable, !item.isPackage, item.size > 0 else { return nil }
        let key = "\(item.url.path)|\(item.modified.timeIntervalSince1970)|\(item.size)|\(Int(size))"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if failed.contains(key) { return nil }
        if waiting[key] != nil { waiting[key]!.append(ready); return nil }
        guard CloudFolder.isOnThisMac(item.url) else { return nil }
        waiting[key] = [ready]
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: size, height: size),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] made, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let image = made?.nsImage {
                    self.cache.setObject(image, forKey: key as NSString)
                } else {
                    if self.failed.count > 5000 { self.failed.removeAll() }
                    self.failed.insert(key)
                }
                let calls = self.waiting.removeValue(forKey: key) ?? []
                if made != nil { calls.forEach { $0() } }
            }
        }
        return nil
    }
}
