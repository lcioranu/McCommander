import AppKit
import McCommanderCore

/// Shows a text file with syntax colours in the preview panel: YAML, JSON, source code, settings files.
/// A gutter on the left has the line numbers and an arrow at every line that can be collapsed.
///
/// Quick Look shows many of these as a bare icon (YAML, TOML) or as text without colours.
final class CodePreviewView: NSView {
    /// Only the start of a larger file is shown; F3 shows more.
    static let limit = 1024 * 1024

    private let scroll: NSScrollView
    private let textView: NSTextView
    private let gutter = CodeGutterView()
    private var pass = 0
    private(set) var url: URL?

    /// The whole text with its colours; the text view shows it without the collapsed lines.
    private var full = NSAttributedString()
    /// The range of every line of `full`, with its line end.
    private var lineRanges: [NSRange] = []
    private var regions: [Int: FoldRegion] = [:]
    private var collapsed: Set<Int> = []
    /// For every line shown: its number in the file (from 0) and where it starts in the text view.
    private var shown: [(line: Int, start: Int)] = []

    /// File types that Quick Look shows better than coloured source: as a picture or as a page.
    private static let leftToQuickLook: Set<String> = ["svg", "html", "htm", "xhtml", "ipynb"]

    override init(frame: NSRect) {
        (scroll, textView) = makeTextView()
        super.init(frame: frame)
        scroll.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        addSubview(gutter)
        addSubview(scroll)
        gutter.owner = self
        arrange()
        scroll.contentView.postsBoundsChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(textMoved), name: NSView.boundsDidChangeNotification,
                           object: scroll.contentView)
        center.addObserver(self, selector: #selector(textMoved), name: NSView.frameDidChangeNotification, object: textView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func textMoved() { gutter.needsDisplay = true }

    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }

    private func arrange() {
        let digits = max(3, String(lineRanges.count).count)
        let width = CGFloat(digits) * 7.5 + 26
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = NSRect(x: width, y: 0, width: max(bounds.width - width, 0), height: bounds.height)
    }

    /// The language to colour `url` with, or nil when this view should not show the file.
    static func language(for url: URL) -> SyntaxLanguage? {
        guard url.isFileURL, !leftToQuickLook.contains(url.pathExtension.lowercased()),
              PageView.kind(of: url) == nil,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        let start = (try? handle.read(upToCount: 4096)) ?? Data()
        try? handle.close()
        guard !start.contains(0) else { return nil }
        let firstLine = String(decoding: start.prefix(200), as: UTF8.self).components(separatedBy: .newlines).first ?? ""
        return SyntaxLanguage.detect(fileName: url.lastPathComponent, firstLine: firstLine)
    }

    func show(_ url: URL, language: SyntaxLanguage) {
        self.url = url
        var data = Data()
        if let handle = try? FileHandle(forReadingFrom: url) {
            data = (try? handle.read(upToCount: Self.limit + 1)) ?? Data()
            try? handle.close()
        }
        let cutOff = data.count > Self.limit
        data = data.prefix(Self.limit)
        var text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        if cutOff { text += "\n\n… only the first \(Format.size(Int64(Self.limit))) is shown. F3 shows more." }

        let font = textView.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        full = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: Theme.text])
        let string = text as NSString
        lineRanges = []
        var lines: [String] = []
        var position = 0
        while position < string.length {
            let range = string.lineRange(for: NSRange(location: position, length: 0))
            lineRanges.append(range)
            lines.append(string.substring(with: range))
            position = range.location + range.length
        }
        let found = Folding.regions(lines: lines, dashItemsNest: language.name == "YAML")
        regions = Dictionary(found.map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
        collapsed = []
        arrange()
        rebuild()
        textView.scrollToBeginningOfDocument(nil)

        pass += 1
        let current = pass
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tokens = SyntaxHighlighter.tokens(text, language: language)
            let coloured = NSTextStorage(string: text)
            applySyntax(tokens, to: coloured, font: font)
            DispatchQueue.main.async {
                guard let self, current == self.pass else { return }
                self.full = coloured
                self.rebuild(keepPosition: true)
            }
        }
    }

    // MARK: Collapsing

    /// Puts the lines that are not collapsed into the text view.
    private func rebuild(keepPosition: Bool = false) {
        let origin = scroll.contentView.bounds.origin
        let font = textView.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let result = NSMutableAttributedString()
        shown = []
        var line = 0
        while line < lineRanges.count {
            var range = lineRanges[line]
            shown.append((line, result.length))
            if collapsed.contains(line), let region = regions[line] {
                // The line without its line end, then a mark for what is hidden, then the line end.
                let text = (full.string as NSString).substring(with: range)
                let ending = text.hasSuffix("\r\n") ? 2 : (text.hasSuffix("\n") ? 1 : 0)
                range.length -= ending
                result.append(full.attributedSubstring(from: range))
                let hidden = region.end - region.start
                result.append(NSAttributedString(string: "  ⋯ \(hidden) line\(hidden == 1 ? "" : "s") ", attributes: [
                    .font: font, .foregroundColor: Theme.dimmed,
                    .backgroundColor: NSColor.quaternaryLabelColor,
                ]))
                result.append(NSAttributedString(string: "\n", attributes: [.font: font]))
                line = region.end + 1
            } else {
                result.append(full.attributedSubstring(from: range))
                line += 1
            }
        }
        textView.textStorage?.setAttributedString(result)
        if keepPosition {
            textView.layoutManager?.ensureLayout(for: textView.textContainer!)
            scroll.contentView.scroll(to: origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        gutter.needsDisplay = true
    }

    fileprivate func toggle(line: Int) {
        guard regions[line] != nil else { return }
        if collapsed.contains(line) { collapsed.remove(line) } else { collapsed.insert(line) }
        rebuild(keepPosition: true)
    }

    fileprivate func collapseAll() {
        // Only the outermost: opening one then shows its parts open, which is quicker to read.
        var end = -1
        collapsed = []
        for region in regions.values.sorted(by: { $0.start < $1.start }) where region.start > end {
            collapsed.insert(region.start)
            end = region.end
        }
        rebuild()
        textView.scrollToBeginningOfDocument(nil)
    }

    fileprivate func expandAll() {
        collapsed = []
        rebuild(keepPosition: true)
    }

    // MARK: For the gutter

    /// What the gutter draws for a line: where, its number, and whether it has an arrow.
    fileprivate struct Row {
        let y: CGFloat
        let height: CGFloat
        let line: Int
        let foldable: Bool
        let isCollapsed: Bool
    }

    /// The lines that are on screen now, in the gutter's coordinates.
    fileprivate func visibleRows() -> [Row] {
        guard let layout = textView.layoutManager, let container = textView.textContainer, !shown.isEmpty else { return [] }
        let visible = textView.visibleRect
        let inset = textView.textContainerInset.height
        let glyphs = layout.glyphRange(forBoundingRect: visible.offsetBy(dx: 0, dy: -inset), in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        // The first shown line that starts at or after the first visible character.
        var low = 0, high = shown.count
        while low < high {
            let middle = (low + high) / 2
            if shown[middle].start < characters.location { low = middle + 1 } else { high = middle }
        }
        var rows: [Row] = []
        var index = max(low - 1, 0)
        let length = textView.textStorage?.length ?? 0
        while index < shown.count, shown[index].start <= characters.location + characters.length {
            let entry = shown[index]
            index += 1
            guard entry.start < length else { continue }
            let glyph = layout.glyphIndexForCharacter(at: entry.start)
            let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let top = gutter.convert(NSPoint(x: 0, y: rect.minY + inset), from: textView).y
            rows.append(Row(y: top, height: rect.height, line: entry.line, foldable: regions[entry.line] != nil,
                            isCollapsed: collapsed.contains(entry.line)))
        }
        return rows
    }
}

/// The strip left of the text: line numbers, and an arrow at every line that can be collapsed.
final class CodeGutterView: NSView {
    fileprivate weak var owner: CodePreviewView?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
        guard let owner else { return }
        let numbers: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        let arrows: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for row in owner.visibleRows() where row.y + row.height >= dirtyRect.minY && row.y <= dirtyRect.maxY {
            let number = NSAttributedString(string: String(row.line + 1), attributes: numbers)
            let size = number.size()
            number.draw(at: NSPoint(x: bounds.maxX - 20 - size.width, y: row.y + (row.height - size.height) / 2))
            if row.foldable {
                let arrow = NSAttributedString(string: row.isCollapsed ? "▶" : "▼", attributes: arrows)
                let arrowSize = arrow.size()
                arrow.draw(at: NSPoint(x: bounds.maxX - 15, y: row.y + (row.height - arrowSize.height) / 2))
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let row = owner.visibleRows().first(where: { point.y >= $0.y && point.y < $0.y + $0.height }), row.foldable {
            owner.toggle(line: row.line)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Collapse All", action: #selector(collapseAll), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Expand All", action: #selector(expandAll), keyEquivalent: "").target = self
        return menu
    }

    @objc private func collapseAll() { owner?.collapseAll() }
    @objc private func expandAll() { owner?.expandAll() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
