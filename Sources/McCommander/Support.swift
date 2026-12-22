import AppKit
import McCommanderCore
import UniformTypeIdentifiers

// MARK: - Settings

enum Settings {
    private static let d = UserDefaults.standard

    static var showHidden: Bool {
        get { d.bool(forKey: "showHidden") }
        set { d.set(newValue, forKey: "showHidden") }
    }

    /// True: typing letters in a panel jumps to a file. False: letters go to the command line.
    static var quickSearchLetters: Bool {
        get { d.bool(forKey: "quickSearchLetters") }
        set { d.set(newValue, forKey: "quickSearchLetters") }
    }

    static var hotlist: [String] {
        get { d.stringArray(forKey: "hotlist") ?? [] }
        set { d.set(newValue, forKey: "hotlist") }
    }

    static func tabs(_ side: String) -> (paths: [String], index: Int) {
        (d.stringArray(forKey: "tabs.\(side)") ?? [], d.integer(forKey: "tabIndex.\(side)"))
    }

    static func setTabs(_ side: String, paths: [String], index: Int) {
        d.set(paths, forKey: "tabs.\(side)")
        d.set(index, forKey: "tabIndex.\(side)")
    }

    /// The address last typed in "Connect to a server". Never holds a password.
    static var lastServer: String {
        get { d.string(forKey: "lastServer") ?? "" }
        set { d.set(newValue, forKey: "lastServer") }
    }

    /// Where the user puts plugins of their own: one folder per plugin.
    static var userPluginsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/McCommander/Plugins", isDirectory: true)
    }

    /// Server addresses that were connected to, newest first. Never holds a password.
    static var servers: [String] {
        get { d.stringArray(forKey: "servers") ?? [] }
        set { d.set(Array(newValue.prefix(30)), forKey: "servers") }
    }

    /// The buttons of the toolbar in order, "-" for a gap. Nil: the standard toolbar.
    static var toolbar: [String]? {
        get { d.stringArray(forKey: "toolbar") }
        set { d.set(newValue, forKey: "toolbar") }
    }

    /// How a panel shows its files.
    static func viewMode(_ side: String) -> ViewMode { d.string(forKey: "view." + side).flatMap(ViewMode.init) ?? .full }
    static func setViewMode(_ side: String, _ mode: ViewMode) { d.set(mode.rawValue, forKey: "view." + side) }

    /// The columns of a panel after the name, in order.
    static func columns(_ side: String) -> [String] { d.stringArray(forKey: "columns." + side) ?? PanelColumn.standard }
    static func setColumns(_ side: String, _ ids: [String]?) { d.set(ids, forKey: "columns." + side) }
    static func columnWidths(_ side: String) -> [String: Double] {
        d.dictionary(forKey: "columnWidths." + side) as? [String: Double] ?? [:]
    }
    static func setColumnWidths(_ side: String, _ widths: [String: Double]?) { d.set(widths, forKey: "columnWidths." + side) }

    /// The side of a thumbnail in points.
    static var thumbnailSize: CGFloat {
        get {
            let saved = d.double(forKey: "thumbnailSize")
            return saved == 0 ? 96 : min(max(saved, 48), 256)
        }
        set {
            d.set(Double(newValue), forKey: "thumbnailSize")
            NotificationCenter.default.post(name: Theme.changed, object: nil)
        }
    }

    static var activeSide: String {
        get { d.string(forKey: "activeSide") ?? "left" }
        set { d.set(newValue, forKey: "activeSide") }
    }
}

// MARK: - Theme

/// The colours and fonts the user has chosen. Anything not chosen follows macOS, light and dark.
enum Theme {
    /// Sent after a colour or font was changed.
    static let changed = Notification.Name("McCommanderThemeChanged")

    /// The colours that can be set, with their names in the settings.
    enum Slot: String, CaseIterable {
        case text, background, marked, cursor, header

        var title: String {
            switch self {
            case .text: return "File names"
            case .background: return "Background"
            case .marked: return "Marked files"
            case .cursor: return "Cursor"
            case .header: return "Path line, active panel"
            }
        }

        var standard: NSColor {
            switch self {
            case .text: return .labelColor
            case .background: return .controlBackgroundColor
            case .marked: return .systemRed
            case .cursor, .header: return .controlAccentColor
            }
        }
    }

    /// A colour for the files that match a mask such as `*.swift;*.c`.
    struct TypeRule {
        var mask: String
        var color: NSColor
    }

    private static let d = UserDefaults.standard
    static let sizes: ClosedRange<Double> = 9...28

    // Read once and kept: these are asked for with every cell that is drawn.
    private(set) static var font = listFont()
    /// The font of the viewer, the editor, the comparison, the terminal and the command line.
    private(set) static var textFont = fixedFont()
    static let smallFont = NSFont.systemFont(ofSize: 11)
    private(set) static var rowHeight = height(of: font)
    /// The height of a line in a table of text, such as the viewer for large files.
    static var textRowHeight: CGFloat { max(height(of: textFont) - 2, 17) }
    private static var colors = Dictionary(uniqueKeysWithValues: Slot.allCases.map { ($0, color(for: $0)) })
    private static var rules = activeRules()

    static var text: NSColor { colors[.text]! }
    static var background: NSColor { colors[.background]! }
    static var marked: NSColor { colors[.marked]! }
    static let dimmed = NSColor.secondaryLabelColor
    static var headerActive: NSColor { colors[.header]! }
    /// White or black, whichever can be read on the path line.
    static var headerText: NSColor {
        guard d.string(forKey: "color.header") != nil, let c = headerActive.usingColorSpace(.sRGB) else { return .white }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6 ? .black : .white
    }
    static let headerInactive = NSColor.unemphasizedSelectedContentBackgroundColor
    static var cursorFill: NSColor { colors[.cursor]!.withAlphaComponent(0.22) }
    static var cursorBorder: NSColor { colors[.cursor]! }
    static let cursorBorderInactive = NSColor.tertiaryLabelColor
    static let bar = NSColor.windowBackgroundColor

    /// The colour of a file name in a panel.
    static func color(of item: FileItem, marked isMarked: Bool) -> NSColor {
        if isMarked { return marked }
        if !item.isBrowsable, !rules.isEmpty, let rule = rules.first(where: { $0.0.matches(item.name) }) { return rule.1 }
        return item.isHidden ? dimmed : text
    }

    // MARK: What is saved

    static func family(text: Bool) -> String { d.string(forKey: text ? "font.text" : "font.list") ?? "" }
    static func size(text: Bool) -> Double {
        let saved = d.double(forKey: text ? "fontSize.text" : "fontSize.list")
        return saved == 0 ? 12 : min(max(saved, sizes.lowerBound), sizes.upperBound)
    }

    /// An empty family is the standard font of macOS.
    static func setFont(family: String, size: Double, text: Bool) {
        d.set(family.isEmpty ? nil : family, forKey: text ? "font.text" : "font.list")
        d.set(size, forKey: text ? "fontSize.text" : "fontSize.list")
        reload()
    }

    static func color(for slot: Slot) -> NSColor {
        d.string(forKey: "color." + slot.rawValue).flatMap(color(hex:)) ?? slot.standard
    }

    static func setColor(_ color: NSColor?, for slot: Slot) {
        d.set(color.flatMap(hex), forKey: "color." + slot.rawValue)
        reload()
    }

    static var typeRules: [TypeRule] {
        get {
            (d.array(forKey: "typeColors") as? [[String]] ?? []).compactMap { pair in
                guard pair.count == 2, let color = color(hex: pair[1]) else { return nil }
                return TypeRule(mask: pair[0], color: color)
            }
        }
        set {
            d.set(newValue.map { [$0.mask, hex($0.color) ?? "808080"] }, forKey: "typeColors")
            reload()
        }
    }

    static func reset() {
        for key in ["font.text", "font.list", "fontSize.text", "fontSize.list", "typeColors"] + Slot.allCases.map({ "color." + $0.rawValue }) {
            d.removeObject(forKey: key)
        }
        reload()
    }

    private static func reload() {
        font = listFont()
        textFont = fixedFont()
        rowHeight = height(of: font)
        colors = Dictionary(uniqueKeysWithValues: Slot.allCases.map { ($0, color(for: $0)) })
        rules = activeRules()
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// A rule without a mask would match every file, so it does not count.
    private static func activeRules() -> [(WildcardMask, NSColor)] {
        typeRules.filter { !$0.mask.trimmingCharacters(in: .whitespaces).isEmpty }.map { (WildcardMask($0.mask), $0.color) }
    }

    private static func listFont() -> NSFont { named(family(text: false), size(text: false)) ?? .systemFont(ofSize: size(text: false)) }
    private static func fixedFont() -> NSFont {
        named(family(text: true), size(text: true)) ?? .monospacedSystemFont(ofSize: size(text: true), weight: .regular)
    }

    private static func named(_ family: String, _ size: Double) -> NSFont? {
        family.isEmpty ? nil : NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
    }

    private static func height(of font: NSFont) -> CGFloat { max(ceil(font.ascender - font.descender + font.leading) + 4, 17) }

    private static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        return [c.redComponent, c.greenComponent, c.blueComponent]
            .map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    private static func color(hex: String) -> NSColor? {
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// A colour with a light and a dark variant, given as 0xRRGGBB.
    private static func dynamic(_ light: Int, _ dark: Int) -> NSColor {
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? color(dark) : color(light)
        }
    }

    private static let syntaxColors: [SyntaxKind: NSColor] = [
        .comment: dynamic(0x6A737D, 0x8B949E),
        .string: dynamic(0xC41A16, 0xFC6A5D),
        .number: dynamic(0x1C00CF, 0xD0BF69),
        .keyword: dynamic(0x9B2393, 0xFC5FA3),
        .type: dynamic(0x0B6E8A, 0x5DD8FF),
        .tag: dynamic(0x0550AE, 0x79C0FF),
        .attribute: dynamic(0x8A5A00, 0xFFA657),
        .key: dynamic(0x7A3E9D, 0xD2A8FF),
        .meta: dynamic(0x78492A, 0xFD8F3F),
        .heading: dynamic(0x0550AE, 0x79C0FF),
        .added: dynamic(0x1A7F37, 0x56D364),
        .removed: dynamic(0xCF222E, 0xFF7B72),
    ]

    static func color(for kind: SyntaxKind) -> NSColor { syntaxColors[kind] ?? text }
}

// MARK: - Dialogs

enum Dialogs {
    /// Asks for one line of text. Returns nil when cancelled.
    static func prompt(title: String, message: String = "", value: String = "", okTitle: String = "OK",
                       selectBaseName: Bool = false, extra: NSView? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: okTitle)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 460, height: 24)
        field.lineBreakMode = .byTruncatingHead
        if let extra {
            extra.frame = NSRect(x: 0, y: 0, width: 460, height: 20)
            field.frame.origin.y = 28
            let box = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 52))
            box.addSubview(extra)
            box.addSubview(field)
            alert.accessoryView = box
        } else {
            alert.accessoryView = field
        }
        alert.window.initialFirstResponder = field
        if selectBaseName {
            let length = (FileItem.split(value).base as NSString).length
            DispatchQueue.main.async { field.currentEditor()?.selectedRange = NSRange(location: 0, length: length) }
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    /// Asks for a password. Returns nil when cancelled.
    static func password(title: String, message: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    static func confirm(title: String, message: String = "", okTitle: String, destructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = destructive ? .critical : .informational
        alert.addButton(withTitle: okTitle).hasDestructiveAction = destructive
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func info(_ title: String, _ message: String = "", style: NSAlert.Style = .informational) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    static func error(_ title: String, _ message: String = "") {
        info(title, message, style: .warning)
    }

    /// Asks what to do with a target file that already exists.
    static func conflict(source: URL, target: URL) -> FileOperation.ConflictChoice {
        func describe(_ url: URL) -> String {
            guard let item = DirectoryLister.item(atPath: url.path) else { return url.path }
            return "\(Format.size(item.size)), \(Format.date(item.modified))"
        }
        let alert = NSAlert()
        alert.messageText = "“\(target.lastPathComponent)” already exists"
        alert.informativeText = """
            In: \(target.deletingLastPathComponent().path)

            Existing file: \(describe(target))
            New file: \(describe(source))
            """
        alert.alertStyle = .warning
        let choices: [(String, FileOperation.ConflictChoice)] = [
            ("Overwrite", .overwrite), ("Overwrite All", .overwriteAll), ("Skip", .skip), ("Skip All", .skipAll),
            ("Cancel", .cancel),
        ]
        for (title, _) in choices { alert.addButton(withTitle: title) }
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return choices.indices.contains(index) ? choices[index].1 : .cancel
    }
}

// MARK: - Icons

enum IconCache {
    private static var byExtension: [String: NSImage] = [:]
    private static var byPath: [String: NSImage] = [:]
    private static let folder = NSWorkspace.shared.icon(for: .folder)
    private static let up = NSImage(systemSymbolName: "arrow.turn.left.up", accessibilityDescription: "Parent folder")

    static func icon(for item: FileItem) -> NSImage {
        if item.isParent { return up ?? folder }
        if item.isBrowsable { return folder }
        if item.isPackage {
            if let hit = byPath[item.url.path] { return hit }
            if byPath.count > 500 { byPath.removeAll() }
            let image = NSWorkspace.shared.icon(forFile: item.url.path)
            byPath[item.url.path] = image
            return image
        }
        let ext = item.ext.lowercased()
        if let hit = byExtension[ext] { return hit }
        let image = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        byExtension[ext] = image
        return image
    }
}

// MARK: - Directory watcher

/// Reports when entries are added to, removed from or renamed in one directory.
final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init?(url: URL, onChange: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                               eventMask: [.write, .rename, .delete, .extend],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let work = DispatchWorkItem(block: onChange)
            self.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    deinit {
        pending?.cancel()
        source?.cancel()
    }
}

// MARK: - Small helpers

extension NSView {
    func pin(_ child: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }
}

/// A vertical stack whose rows take the full width.
func verticalStack(_ views: [NSView]) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 0
    stack.distribution = .fill
    for view in views {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
}

func expandPath(_ text: String, relativeTo base: URL) -> URL {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    let expanded = (trimmed as NSString).expandingTildeInPath
    if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded).standardizedFileURL }
    return base.appendingPathComponent(expanded).standardizedFileURL
}
