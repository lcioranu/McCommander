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

    /// The address last typed in "Connect to an SFTP server". Never holds a password.
    static var lastServer: String {
        get { d.string(forKey: "lastServer") ?? "" }
        set { d.set(newValue, forKey: "lastServer") }
    }

    /// Where the user puts plugins of their own: one folder per plugin.
    static var userPluginsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/McCommander/Plugins", isDirectory: true)
    }

    /// SFTP addresses that were connected to, newest first. Never holds a password.
    static var servers: [String] {
        get { d.stringArray(forKey: "servers") ?? [] }
        set { d.set(Array(newValue.prefix(30)), forKey: "servers") }
    }

    /// The buttons of the toolbar in order, "-" for a gap. Nil: the standard toolbar.
    static var toolbar: [String]? {
        get { d.stringArray(forKey: "toolbar") }
        set { d.set(newValue, forKey: "toolbar") }
    }

    static var activeSide: String {
        get { d.string(forKey: "activeSide") ?? "left" }
        set { d.set(newValue, forKey: "activeSide") }
    }
}

// MARK: - Theme

enum Theme {
    static let font = NSFont.systemFont(ofSize: 12)
    static let smallFont = NSFont.systemFont(ofSize: 11)
    static let rowHeight: CGFloat = 19

    static let text = NSColor.labelColor
    static let marked = NSColor.systemRed
    static let dimmed = NSColor.secondaryLabelColor
    static let headerActive = NSColor.controlAccentColor
    static let headerInactive = NSColor.unemphasizedSelectedContentBackgroundColor
    static let cursorFill = NSColor.controlAccentColor.withAlphaComponent(0.22)
    static let cursorBorder = NSColor.controlAccentColor
    static let cursorBorderInactive = NSColor.tertiaryLabelColor
    static let bar = NSColor.windowBackgroundColor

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
