import Foundation

/// Where a panel is: a folder on disk, a folder inside an archive, or a folder on a server.
///
/// All of them are written as one path, so history, tabs and the path line work the same way:
/// - `/Users/me/files.zip/docs` is the folder `docs` inside the archive `/Users/me/files.zip`;
/// - `/sftp:/me@example.com/var/www` is the folder `/var/www` on the server `example.com`;
/// - `/ftp:/me@example.com/pub` and `/ftps:/…` are the same for an FTP server;
/// - `/plugin:/database/shop/orders.csv` is the file `/shop/orders.csv` shown by the plugin `database`.
public enum Location: Equatable {
    case local(URL)
    case archive(file: URL, inner: String)
    case remote(RemoteStore, path: String)

    public var isLocal: Bool {
        if case .local = self { return true }
        return false
    }

    /// Whether a panel path stands for a place on a server or in a plugin.
    public static func isRemote(_ path: String) -> Bool {
        [RemoteHost.root, FTPHost.root(secure: false), FTPHost.root(secure: true), Plugin.root]
            .contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// The panel path for an address such as `sftp://me@example.com/var`. Nil when it is not a server address.
    public static func path(forAddress text: String) -> String? {
        for (scheme, root) in [("sftp://", RemoteHost.root), ("ftp://", FTPHost.root(secure: false)),
                               ("ftps://", FTPHost.root(secure: true))] where text.lowercased().hasPrefix(scheme) {
            return root + "/" + text.dropFirst(scheme.count)
        }
        return nil
    }

    /// Resolves the path of a folder. Do not use it for a file: an archive file resolves to its own top folder.
    public static func resolve(directory url: URL) -> Location {
        let path = url.path
        if path == RemoteHost.root || path.hasPrefix(RemoteHost.root + "/") {
            let rest = path.dropFirst(RemoteHost.root.count + 1)
            let parts = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            guard let first = parts.first, let host = RemoteHost(spec: String(first)) else { return .local(url) }
            return .remote(.sftp(host), path: "/" + (parts.count > 1 ? String(parts[1]) : ""))
        }
        for secure in [false, true] {
            let root = FTPHost.root(secure: secure)
            guard path == root || path.hasPrefix(root + "/") else { continue }
            let parts = path.dropFirst(root.count + 1).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            guard let first = parts.first, let host = FTPHost(spec: String(first), secure: secure) else { return .local(url) }
            return .remote(.ftp(host), path: "/" + (parts.count > 1 ? String(parts[1]) : ""))
        }
        if path == Plugin.root || path.hasPrefix(Plugin.root + "/") {
            let rest = path.dropFirst(Plugin.root.count + 1)
            let parts = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            guard let first = parts.first, let plugin = PluginManager.find(String(first)) else { return .local(url) }
            return .remote(.plugin(plugin), path: "/" + (parts.count > 1 ? String(parts[1]) : ""))
        }
        // Walk up to the first entry that exists. When that is an archive file, the rest is a path inside it.
        var existing = path
        var inner: [String] = []
        var st = stat()
        while existing != "/" && !existing.isEmpty && stat(existing, &st) != 0 {
            inner.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        if existing.isEmpty || existing == "/" || stat(existing, &st) != 0 { return .local(url) }
        let file = URL(fileURLWithPath: existing)
        if (st.st_mode & S_IFMT) == S_IFREG && Archiver.isBrowsable(file) {
            return .archive(file: file, inner: inner.joined(separator: "/"))
        }
        return .local(url)
    }
}

/// Lists a folder wherever it is.
public enum VirtualLister {
    public static func list(_ url: URL, showHidden: Bool) throws -> [FileItem] {
        switch Location.resolve(directory: url) {
        case .local:
            return try DirectoryLister.list(url, showHidden: showHidden)
        case .archive(let file, let inner):
            return try ArchiveIndex.load(file).list(inner, archive: file, showHidden: showHidden)
        case .remote(let store, let path):
            return try store.list(path, showHidden: showHidden)
        }
    }
}

/// Runs a command line tool and returns what it printed.
public enum Shell {
    /// `secretInput` is given to the tool through a pipe, so it is never written to disk.
    ///
    /// Output and errors go to temporary files, not pipes: a tool that leaves a background process behind
    /// (ssh does) would keep a pipe open and the read would never end.
    @discardableResult
    public static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil,
                           environment: [String: String] = [:], input: String? = nil,
                           secretInput: String? = nil) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("McCommander", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let outURL = folder.appendingPathComponent("out-\(id)")
        let errURL = folder.appendingPathComponent("err-\(id)")
        let inURL = folder.appendingPathComponent("in-\(id)")
        defer { for url in [outURL, errURL, inURL] { try? FileManager.default.removeItem(at: url) } }
        FileManager.default.createFile(atPath: outURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        FileManager.default.createFile(atPath: errURL.path, contents: nil, attributes: [.posixPermissions: 0o600])

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        for (key, value) in environment { env[key] = value }
        process.environment = env
        process.standardOutput = try FileHandle(forWritingTo: outURL)
        process.standardError = try FileHandle(forWritingTo: errURL)
        var pipe: Pipe?
        if secretInput != nil {
            pipe = Pipe()
            process.standardInput = pipe
        } else if let input {
            try Data(input.utf8).write(to: inURL)
            process.standardInput = try FileHandle(forReadingFrom: inURL)
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        try process.run()
        if let pipe, let secretInput {
            let handle = pipe.fileHandleForWriting
            // A tool that stops early must not take the app down with SIGPIPE.
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? handle.write(contentsOf: Data(secretInput.utf8))
            try? handle.close()
        }
        process.waitUntilExit()
        let output = String(decoding: (try? Data(contentsOf: outURL)) ?? Data(), as: UTF8.self)
        if process.terminationStatus != 0 {
            let errors = String(decoding: (try? Data(contentsOf: errURL)) ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (tool as NSString).lastPathComponent
            throw ToolError(message: errors.isEmpty ? "\(name) ended with status \(process.terminationStatus)." : errors)
        }
        return output
    }
}

/// Reads lines in the form of `ls -l`, which both `tar -tv` and SFTP servers print.
enum ListingParser {
    struct Line {
        var type: Character
        var mode: UInt16
        var size: Int64
        var modified: Date
        var name: String
        /// What a hard link in an archive points to.
        var link: String?
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"^([\-dlhbcps])([rwxsStT\-]{9})\S*\s+\S+\s+(\S+)\s+(\S+)\s+(\d+)\s+([A-Za-z]{3})\s+(\d{1,2})\s+(\d{1,2}:\d{2}|\d{4})\s(.*)$"#)

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    static func parse(_ text: String, now: Date = Date()) -> [Line] {
        var lines: [Line] = []
        let calendar = Calendar.current
        let thisYear = calendar.component(.year, from: now)
        for raw in text.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let ns = line as NSString
            guard let match = pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            func group(_ index: Int) -> String { ns.substring(with: match.range(at: index)) }
            guard let month = months.firstIndex(of: group(6).lowercased()) else { continue }
            var parts = DateComponents()
            parts.month = month + 1
            parts.day = Int(group(7))
            let stamp = group(8)
            if stamp.contains(":") {
                let clock = stamp.split(separator: ":")
                parts.hour = Int(clock[0])
                parts.minute = Int(clock[1])
                parts.year = thisYear
                // A listing leaves the year out for recent files, so a date in the future belongs to last year.
                if let date = calendar.date(from: parts), date.timeIntervalSince(now) > 86_400 * 2 {
                    parts.year = thisYear - 1
                }
            } else {
                parts.year = Int(stamp)
            }
            var mode: UInt16 = 0
            for (index, letter) in group(2).enumerated() where letter != "-" && letter != "S" && letter != "T" {
                mode |= 1 << UInt16(8 - index)
            }
            var name = group(9)
            let type = Character(group(1))
            if type == "l", let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            var hardLink: String?
            if type == "h", let link = name.range(of: " link to ") {
                hardLink = String(name[link.upperBound...])
                name = String(name[..<link.lowerBound])
            }
            lines.append(Line(type: type, mode: mode, size: Int64(group(5)) ?? 0,
                              modified: calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0), name: name, link: hardLink))
        }
        return lines
    }
}
