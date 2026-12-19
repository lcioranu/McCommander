import Foundation

/// An SFTP server, written as `user@host` or `user@host:port`. A host name from `~/.ssh/config` works too.
public struct RemoteHost: Hashable {
    public static let root = "/sftp:"

    public let user: String
    public let host: String
    public let port: Int?

    public init?(spec: String) {
        var rest = spec.trimmingCharacters(in: .whitespaces)
        var user = ""
        if let at = rest.lastIndex(of: "@") {
            user = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
        }
        var port: Int?
        if let colon = rest.lastIndex(of: ":") {
            guard let number = Int(rest[rest.index(after: colon)...]), number > 0, number < 65536 else { return nil }
            port = number
            rest = String(rest[..<colon])
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        guard !rest.isEmpty, !rest.hasPrefix("-"), rest.unicodeScalars.allSatisfy(allowed.contains),
              !user.hasPrefix("-"), !user.contains("/"), !user.contains(" ") else { return nil }
        self.user = user
        self.host = rest
        self.port = port
    }

    /// `user@host`, as ssh wants it.
    public var target: String { user.isEmpty ? host : user + "@" + host }

    public var spec: String { target + (port.map { ":\($0)" } ?? "") }

    /// The panel path of a folder on this server.
    public func url(_ remotePath: String) -> URL {
        let path = remotePath.hasPrefix("/") ? remotePath : "/" + remotePath
        return URL(fileURLWithPath: RemoteHost.root + "/" + spec + (path == "/" ? "" : path), isDirectory: true)
    }
}

/// File transfer over SSH with the `ssh` and `sftp` tools of macOS.
///
/// One connection per server stays open in the background and every command reuses it, so the password
/// is asked once. Keys, agents and `~/.ssh/config` work as they do in the terminal.
public enum SFTP {
    /// A program that ssh starts to ask for a password or to confirm a new server. Nil: never ask.
    public static var askpass: String?
    /// Extra `-o` style arguments for ssh. Used by the tests.
    public static var extraOptions: [String] = []

    private static var connected = Set<RemoteHost>()
    private static let lock = NSLock()

    private static var controlPath: String {
        let folder = NSHomeDirectory() + "/.ssh"
        if !FileManager.default.fileExists(atPath: folder) {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        }
        return folder + "/mcc-%C"
    }

    private static func options(_ host: RemoteHost) -> [String] {
        ["-o", "ControlPath=" + controlPath, "-o", "ConnectTimeout=15"] + extraOptions
    }

    public static func isConnected(_ host: RemoteHost) -> Bool {
        let port = host.port.map { ["-p", String($0)] } ?? []
        return (try? Shell.run("/usr/bin/ssh", ["-O", "check"] + options(host) + port + [host.target])) != nil
    }

    /// Opens the background connection. Asks for a password when the server wants one.
    public static func connect(_ host: RemoteHost) throws {
        if isConnected(host) { return }
        var arguments = ["-f", "-N", "-o", "ControlMaster=yes", "-o", "ControlPersist=3600",
                         "-o", "ServerAliveInterval=30"] + options(host)
        var environment: [String: String] = [:]
        if let askpass {
            environment = ["SSH_ASKPASS": askpass, "SSH_ASKPASS_REQUIRE": "force", "MCCOMMANDER_ASKPASS": "1"]
        } else {
            arguments += ["-o", "BatchMode=yes"]
        }
        if let port = host.port { arguments += ["-p", String(port)] }
        do {
            try Shell.run("/usr/bin/ssh", arguments + [host.target], environment: environment)
        } catch {
            throw ToolError(message: "Cannot connect to \(host.spec).\n\(error.localizedDescription)")
        }
        lock.lock()
        connected.insert(host)
        lock.unlock()
    }

    public static func disconnect(_ host: RemoteHost) {
        let port = host.port.map { ["-p", String($0)] } ?? []
        _ = try? Shell.run("/usr/bin/ssh", ["-O", "exit"] + options(host) + port + [host.target])
        lock.lock()
        connected.remove(host)
        lock.unlock()
    }

    /// The servers this app connected to and has not disconnected from.
    public static var connectedHosts: [RemoteHost] {
        lock.lock()
        defer { lock.unlock() }
        return Array(connected)
    }

    public static func disconnectAll() {
        for host in connectedHosts { disconnect(host) }
    }

    /// Runs sftp commands in one batch. The batch stops at the first command that fails.
    @discardableResult
    static func run(_ host: RemoteHost, _ commands: [String], in directory: URL? = nil) throws -> String {
        try connect(host)
        var arguments = ["-q", "-b", "-"] + options(host)
        if let port = host.port { arguments += ["-P", String(port)] }
        let output = try Shell.run("/usr/bin/sftp", arguments + [host.target], in: directory,
                                   input: commands.joined(separator: "\n") + "\n")
        return output.components(separatedBy: "\n").filter { !$0.hasPrefix("sftp> ") }.joined(separator: "\n")
    }

    /// A path as one sftp argument.
    static func quote(_ path: String) -> String {
        var out = "\""
        for character in path {
            if character == "\"" || character == "\\" { out.append("\\") }
            out.append(character)
        }
        return out + "\""
    }

    public static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    /// The folder the server starts in, usually the home folder.
    public static func home(_ host: RemoteHost) throws -> String {
        let output = try run(host, ["pwd"])
        if let range = output.range(of: "Remote working directory: ") {
            let line = output[range.upperBound...].prefix { $0 != "\n" && $0 != "\r" }
            if !line.isEmpty { return String(line) }
        }
        return "/"
    }

    public static func list(_ host: RemoteHost, _ path: String, showHidden: Bool) throws -> [FileItem] {
        // "cd" fails for anything that is not a folder, and after it "ls" prints plain names.
        let lines = ListingParser.parse(try run(host, ["cd " + quote(path), "ls -la"]))
        let base = host.url(path).path
        var items: [FileItem] = []
        for line in lines where line.name != "." && line.name != ".." && !line.name.contains("/") {
            let hidden = line.name.hasPrefix(".")
            if hidden && !showHidden { continue }
            let isDirectory = line.type == "d"
            items.append(FileItem(url: URL(fileURLWithPath: base + "/" + line.name, isDirectory: isDirectory),
                                  name: line.name, isDirectory: isDirectory, isSymlink: line.type == "l",
                                  isHidden: hidden, size: isDirectory ? 0 : line.size, modified: line.modified,
                                  mode: line.mode))
        }
        return items
    }

    /// Downloads files and folders into `folder`. Returns where each one landed.
    public static func download(_ host: RemoteHost, _ paths: [String], to folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try run(host, paths.map { "get -rp " + quote($0) }, in: folder)
        return paths.map { folder.appendingPathComponent(($0 as NSString).lastPathComponent) }
    }

    /// Uploads files and folders into the server folder `folder`. Files with the same name are replaced.
    public static func upload(_ host: RemoteHost, _ files: [URL], to folder: String) throws {
        try run(host, ["cd " + quote(folder)] + files.map { "put -r " + quote($0.path) })
    }

    /// Uploads one file under another name.
    public static func upload(_ host: RemoteHost, _ file: URL, as path: String) throws {
        try run(host, ["put " + quote(file.path) + " " + quote(path)])
    }

    public static func makeFolder(_ host: RemoteHost, _ path: String) throws {
        try run(host, ["mkdir " + quote(path)])
    }

    public static func rename(_ host: RemoteHost, _ path: String, to newPath: String) throws {
        try run(host, ["rename " + quote(path) + " " + quote(newPath)])
    }

    /// Deletes files and folders with everything in them. There is no trash on a server.
    public static func delete(_ host: RemoteHost, _ items: [(path: String, isDirectory: Bool)]) throws {
        var commands: [String] = []
        func collect(_ path: String, isDirectory: Bool) throws {
            if isDirectory {
                for child in try list(host, path, showHidden: true) {
                    // A link is removed, never followed.
                    try collect(join(path, child.name), isDirectory: child.isDirectory && !child.isSymlink)
                }
                commands.append("rmdir " + quote(path))
            } else {
                commands.append("rm " + quote(path))
            }
        }
        for item in items { try collect(item.path, isDirectory: item.isDirectory) }
        if !commands.isEmpty { try run(host, commands) }
    }
}
