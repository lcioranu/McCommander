import Foundation

/// A plugin: a small program in its own folder that shows something as folders and files.
///
/// The folder holds `plugin.json` and the program it names. The app starts the program once per request,
/// for example `program list /some/path`, and reads the answer. `docs/PLUGINS.md` describes the requests.
public struct Plugin: Hashable {
    public static let root = "/plugin:"

    /// A way to add an account or connection, shown in the Plugins menu, for example "Google Drive".
    public struct Connection: Hashable {
        public let title: String
        /// A terminal command. `{name}` stands for the short name the user gives the new connection.
        public let command: String
    }

    /// The name of the plugin's folder. It is also the first part of the panel path: `/plugin:/<id>/…`.
    public let id: String
    public let name: String
    public let summary: String
    public let executable: URL
    /// What the plugin can do besides listing: `get`, `put`, `mkdir`, `delete`, `rename`.
    public let abilities: Set<String>
    /// A command for the terminal that sets the plugin up, for example signing in to an account.
    public let setup: String?
    public let connections: [Connection]
    /// A settings file the user edits, and the text it starts with.
    public let settings: URL?
    public let settingsTemplate: String

    public func url(_ path: String) -> URL {
        let clean = path.hasPrefix("/") ? path : "/" + path
        return URL(fileURLWithPath: Plugin.root + "/" + id + (clean == "/" ? "" : clean), isDirectory: true)
    }

    /// Runs one request and returns what the plugin printed.
    @discardableResult
    func call(_ arguments: [String]) throws -> String {
        // Apps started from the Finder get a short PATH, without the folders Homebrew installs tools in.
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        return try Shell.run(executable.path, arguments, in: executable.deletingLastPathComponent(),
                             environment: ["PATH": path, "PYTHONDONTWRITEBYTECODE": "1"])
    }
}

public enum PluginManager {
    /// Folders that hold one subfolder per plugin. Later folders win when two plugins share an id.
    public static var folders: [URL] = []

    public static func all() -> [Plugin] {
        var found: [String: Plugin] = [:]
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names {
                if let plugin = load(folder.appendingPathComponent(name, isDirectory: true)) { found[plugin.id] = plugin }
            }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func find(_ id: String) -> Plugin? {
        for folder in folders.reversed() {
            if let plugin = load(folder.appendingPathComponent(id, isDirectory: true)) { return plugin }
        }
        return nil
    }

    public static func load(_ folder: URL) -> Plugin? {
        let id = folder.lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !id.isEmpty, id.unicodeScalars.allSatisfy(allowed.contains),
              let data = try? Data(contentsOf: folder.appendingPathComponent("plugin.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = manifest["command"] as? String, !command.contains("..") else { return nil }
        let executable = folder.appendingPathComponent(command)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let settings = (manifest["settings"] as? String).map {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)
        }
        let connections = (manifest["connect"] as? [[String: String]] ?? []).compactMap { entry -> Plugin.Connection? in
            guard let title = entry["title"], let command = entry["command"] else { return nil }
            return Plugin.Connection(title: title, command: command)
        }
        return Plugin(id: id, name: manifest["name"] as? String ?? id, summary: manifest["description"] as? String ?? "",
                      executable: executable, abilities: Set(manifest["can"] as? [String] ?? []),
                      setup: manifest["setup"] as? String, connections: connections, settings: settings,
                      settingsTemplate: manifest["settingsTemplate"] as? String ?? "")
    }
}

/// A place that is not on this Mac's disk: an SFTP or FTP server, or whatever a plugin shows.
public enum RemoteStore: Hashable {
    case sftp(RemoteHost)
    case ftp(FTPHost)
    case plugin(Plugin)

    public typealias Entry = (path: String, isDirectory: Bool)

    /// A short name for messages.
    public var label: String {
        switch self {
        case .sftp(let host): return host.spec
        case .ftp(let host): return host.host.spec
        case .plugin(let plugin): return plugin.name
        }
    }

    public func url(_ path: String) -> URL {
        switch self {
        case .sftp(let host): return host.url(path)
        case .ftp(let host): return host.url(path)
        case .plugin(let plugin): return plugin.url(path)
        }
    }

    /// Whether the place supports `get`, `put`, `mkdir`, `delete` or `rename`.
    public func can(_ ability: String) -> Bool {
        switch self {
        case .sftp, .ftp: return true
        case .plugin(let plugin): return plugin.abilities.contains(ability)
        }
    }

    private func require(_ ability: String, _ what: String) throws {
        if !can(ability) { throw ToolError(message: "“\(label)” does not support \(what).") }
    }

    public func list(_ path: String, showHidden: Bool) throws -> [FileItem] {
        switch self {
        case .sftp(let host):
            return try SFTP.list(host, path, showHidden: showHidden)
        case .ftp(let host):
            return try FTP.list(host, path, showHidden: showHidden)
        case .plugin(let plugin):
            let output = try plugin.call(["list", path])
            guard let rows = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [[String: Any]] else {
                throw ToolError(message: "“\(plugin.name)” gave an answer that is not a list of files.")
            }
            let base = plugin.url(path).path
            let iso = ISO8601DateFormatter()
            var items: [FileItem] = []
            for row in rows {
                guard let name = row["name"] as? String, !name.isEmpty, !name.contains("/"), name != ".", name != ".."
                else { continue }
                let hidden = name.hasPrefix(".")
                if hidden && !showHidden { continue }
                let isDirectory = row["dir"] as? Bool ?? false
                var modified = Date(timeIntervalSince1970: 0)
                if let seconds = row["modified"] as? Double {
                    modified = Date(timeIntervalSince1970: seconds)
                } else if let text = row["modified"] as? String, let date = iso.date(from: text) {
                    modified = date
                }
                items.append(FileItem(url: URL(fileURLWithPath: base + "/" + name, isDirectory: isDirectory), name: name,
                                      isDirectory: isDirectory, isHidden: hidden,
                                      size: isDirectory ? 0 : (row["size"] as? NSNumber)?.int64Value ?? 0,
                                      modified: modified, mode: isDirectory ? 0o755 : 0o644))
            }
            return items
        }
    }

    /// Downloads files and folders into `folder`. Returns where each one landed.
    public func download(_ entries: [Entry], to folder: URL) throws -> [URL] {
        switch self {
        case .sftp(let host):
            return try SFTP.download(host, entries.map(\.path), to: folder)
        case .ftp(let host):
            return try FTP.download(host, entries, to: folder)
        case .plugin(let plugin):
            try require("get", "copying files out")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func fetch(_ entry: Entry, into folder: URL) throws -> URL {
                let target = folder.appendingPathComponent((entry.path as NSString).lastPathComponent)
                if entry.isDirectory {
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                    for child in try list(entry.path, showHidden: true) {
                        _ = try fetch((SFTP.join(entry.path, child.name), child.isDirectory), into: target)
                    }
                } else {
                    try plugin.call(["get", entry.path, target.path])
                }
                return target
            }
            return try entries.map { try fetch($0, into: folder) }
        }
    }

    /// Uploads files and folders into the folder `folder`. Files with the same name are replaced.
    public func upload(_ files: [URL], to folder: String) throws {
        switch self {
        case .sftp(let host):
            try SFTP.upload(host, files, to: folder)
        case .ftp(let host):
            try FTP.upload(host, files, to: folder)
        case .plugin(let plugin):
            try require("put", "adding files")
            func send(_ file: URL, into folder: String) throws {
                let target = SFTP.join(folder, file.lastPathComponent)
                guard let item = DirectoryLister.item(atPath: file.path) else {
                    throw ToolError(message: "“\(file.path)” is no longer there.")
                }
                if item.isDirectory && !item.isSymlink {
                    try require("mkdir", "creating folders")
                    let existing = (try? list(folder, showHidden: true).map(\.name)) ?? []
                    if !existing.contains(file.lastPathComponent) { try plugin.call(["mkdir", target]) }
                    for child in try DirectoryLister.list(file, showHidden: true) { try send(child.url, into: target) }
                } else {
                    try plugin.call(["put", file.path, target])
                }
            }
            for file in files { try send(file, into: folder) }
        }
    }

    /// Uploads one file under another name.
    public func upload(_ file: URL, as path: String) throws {
        switch self {
        case .sftp(let host): try SFTP.upload(host, file, as: path)
        case .ftp(let host): try FTP.upload(host, file, as: path)
        case .plugin(let plugin):
            try require("put", "adding files")
            try plugin.call(["put", file.path, path])
        }
    }

    public func makeFolder(_ path: String) throws {
        switch self {
        case .sftp(let host): try SFTP.makeFolder(host, path)
        case .ftp(let host): try FTP.makeFolder(host, path)
        case .plugin(let plugin):
            try require("mkdir", "creating folders")
            try plugin.call(["mkdir", path])
        }
    }

    public func rename(_ path: String, to newPath: String) throws {
        switch self {
        case .sftp(let host): try SFTP.rename(host, path, to: newPath)
        case .ftp(let host): try FTP.rename(host, path, to: newPath)
        case .plugin(let plugin):
            try require("rename", "renaming")
            try plugin.call(["rename", path, newPath])
        }
    }

    /// Deletes files, and folders with everything in them. There is no trash.
    public func delete(_ entries: [Entry]) throws {
        switch self {
        case .sftp(let host): try SFTP.delete(host, entries)
        case .ftp(let host): try FTP.delete(host, entries)
        case .plugin(let plugin):
            try require("delete", "deleting")
            for entry in entries { try plugin.call([entry.isDirectory ? "rmdir" : "delete", entry.path]) }
        }
    }
}
