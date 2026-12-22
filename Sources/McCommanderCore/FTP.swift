import Foundation

/// An FTP server. `secure` means the connection must be encrypted (`ftps://`).
public struct FTPHost: Hashable {
    public let host: RemoteHost
    public let secure: Bool

    public init?(spec: String, secure: Bool) {
        guard let host = RemoteHost(spec: spec) else { return nil }
        self.host = host
        self.secure = secure
    }

    /// The first part of the panel path: `/ftp:` or `/ftps:`.
    public static func root(secure: Bool) -> String { secure ? "/ftps:" : "/ftp:" }

    public func url(_ remotePath: String) -> URL {
        let path = remotePath.hasPrefix("/") ? remotePath : "/" + remotePath
        return URL(fileURLWithPath: FTPHost.root(secure: secure) + "/" + host.spec + (path == "/" ? "" : path), isDirectory: true)
    }
}

/// File transfer over FTP with the `curl` of macOS.
///
/// The password is kept in memory until the app quits or disconnects. It reaches curl through a pipe, so it is
/// neither in the process list nor on disk.
public enum FTP {
    /// Asks for the password of a server; nil cancels. Called off the main thread.
    public static var askPassword: ((FTPHost) -> String?)?
    /// Asks whether to go on when the server's certificate cannot be verified. Called off the main thread.
    public static var confirmCertificate: ((FTPHost) -> Bool)?

    private static let lock = NSLock()
    /// Held while a question is open, so that two panels do not ask at the same time.
    private static let asking = NSLock()
    private static var passwords: [FTPHost: String] = [:]
    private static var trusted = Set<FTPHost>()
    private static var withoutMLSD = Set<FTPHost>()

    private static func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    public static func disconnectAll() {
        locked {
            passwords = [:]
            trusted = []
            withoutMLSD = []
        }
    }

    private static func password(_ host: FTPHost) throws -> String {
        if host.host.user.isEmpty { return "" }
        asking.lock()
        defer { asking.unlock() }
        if let known = locked({ passwords[host] }) { return known }
        guard let answer = askPassword?(host) else { throw ToolError(message: "No password was given for \(host.host.spec).") }
        locked { passwords[host] = answer }
        return answer
    }

    /// What went wrong, with curl's number for it and the last answer of the server.
    private struct Failure: Error {
        let code: Int
        let reply: String
        let text: String
    }

    // MARK: Running curl

    /// One line of a curl settings file.
    static func option(_ name: String, _ value: String) -> String {
        name + " = \"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    /// A line break in a name would be read by the server as the start of another command.
    static func check(_ path: String) throws {
        if path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
            throw ToolError(message: "“\(path)” has a line break or another control character in its name. FTP cannot handle that.")
        }
    }

    static func address(_ host: FTPHost, _ path: String, folder: Bool) throws -> String {
        try check(path)
        let implicit = host.secure && host.host.port == 990
        let start = (implicit ? "ftps://" : "ftp://") + host.host.host + (host.host.port.map { ":\($0)" } ?? "") + "/"
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let parts = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        // The leading %2F makes the path start at the top of the server, not at the login folder.
        return start + "%2F" + parts.joined(separator: "/") + (folder && !parts.isEmpty ? "/" : "")
    }

    private static func attempt(_ host: FTPHost, _ lines: [String]) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("McCommander", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // For FTP the "headers" are the answers of the server. They do not hold the password.
        let replies = folder.appendingPathComponent("ftp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: replies) }
        let secret = try password(host)
        let user = host.host.user.isEmpty ? "anonymous" : host.host.user
        guard !secret.contains("\n"), !secret.contains("\r") else { throw ToolError(message: "The password has a line break in it.") }
        var config = ["silent", "show-error", "globoff", "fail-early", "ftp-method = singlecwd", "connect-timeout = 15",
                      "speed-limit = 1", "speed-time = 60", option("dump-header", replies.path), option("user", user + ":" + secret)]
        if host.secure { config.append("ssl-reqd") }
        if locked({ trusted.contains(host) }) { config.append("insecure") }
        do {
            // -q: the user's own ~/.curlrc must not change what happens here.
            return try Shell.run("/usr/bin/curl", ["-q", "--config", "-"],
                                 secretInput: (config + lines).joined(separator: "\n") + "\n")
        } catch let error as ToolError {
            let text = error.message
            var code = 0
            if let open = text.range(of: "curl: ("), let close = text[open.upperBound...].firstIndex(of: ")") {
                code = Int(text[open.upperBound..<close]) ?? 0
            }
            let answers = String(decoding: (try? Data(contentsOf: replies)) ?? Data(), as: UTF8.self)
                .components(separatedBy: .newlines)
            let reply = answers.last { $0.count > 3 && ($0.hasPrefix("4") || $0.hasPrefix("5")) && Int($0.prefix(3)) != nil } ?? ""
            throw Failure(code: code, reply: reply, text: text)
        }
    }

    /// Runs curl, and asks about an unknown certificate once.
    private static func run(_ host: FTPHost, _ lines: [String]) throws -> String {
        do {
            return try attempt(host, lines)
        } catch let failure as Failure where failure.code == 60 && !locked({ trusted.contains(host) }) {
            guard confirmCertificate?(host) == true else {
                // The password was never tried, so it is asked for again next time.
                _ = locked { passwords.removeValue(forKey: host) }
                throw ToolError(message: "The certificate of \(host.host.host) could not be verified.")
            }
            _ = locked { trusted.insert(host) }
            return try attempt(host, lines)
        }
    }

    /// Runs curl and turns a failure into a message for the user.
    @discardableResult
    private static func transfer(_ host: FTPHost, _ lines: [String]) throws -> String {
        do { return try run(host, lines) } catch let failure as Failure { throw explain(failure, host) }
    }

    private static func explain(_ failure: Failure, _ host: FTPHost) -> ToolError {
        switch failure.code {
        case 67:
            // A wrong password must not be used again.
            _ = locked { passwords.removeValue(forKey: host) }
            return ToolError(message: "\(host.host.host) refused the user name or the password."
                + (failure.reply.isEmpty ? "" : "\n" + failure.reply))
        case 64:
            return ToolError(message: "\(host.host.host) does not offer an encrypted connection. "
                + "With ftp:// instead of ftps:// the password and the files are sent unencrypted.")
        default:
            return ToolError(message: failure.reply.isEmpty ? failure.text : failure.reply)
        }
    }

    // MARK: Commands

    /// Signs in and returns the folder the server starts in.
    public static func connect(_ host: FTPHost) throws -> String {
        let root = try address(host, "/", folder: true).replacingOccurrences(of: "%2F", with: "")
        let output = try transfer(host, ["head", option("url", root), option("write-out", "\nENTRY:%{ftp_entry_path}")])
        guard let range = output.range(of: "\nENTRY:", options: .backwards) else { return "/" }
        let path = String(output[range.upperBound...]).trimmingCharacters(in: .newlines)
        return path.hasPrefix("/") ? path : "/"
    }

    public static func list(_ host: FTPHost, _ path: String, showHidden: Bool) throws -> [FileItem] {
        let url = option("url", try address(host, path, folder: true))
        var lines: [ListingParser.Line]?
        if !locked({ withoutMLSD.contains(host) }) {
            do {
                lines = parseMLSD(try run(host, [option("request", "MLSD"), url]))
            } catch let failure as Failure {
                // An older server does not know MLSD, which gives exact dates and sizes.
                guard ["500", "501", "502", "504"].contains(String(failure.reply.prefix(3))) else { throw explain(failure, host) }
                _ = locked { withoutMLSD.insert(host) }
            }
        }
        if lines == nil {
            var text: String?
            if showHidden { text = try? run(host, [option("request", "LIST -a"), url]) }
            lines = try parseLIST(text ?? transfer(host, [option("request", "LIST"), url]))
        }
        let base = host.url(path).path
        return (lines ?? []).compactMap { line in
            guard !line.name.isEmpty, line.name != ".", line.name != "..", !line.name.contains("/") else { return nil }
            let hidden = line.name.hasPrefix(".")
            if hidden && !showHidden { return nil }
            let isDirectory = line.type == "d"
            return FileItem(url: URL(fileURLWithPath: base + "/" + line.name, isDirectory: isDirectory), name: line.name,
                            isDirectory: isDirectory, isSymlink: line.type == "l", isHidden: hidden,
                            size: isDirectory ? 0 : line.size, modified: line.modified, mode: line.mode)
        }
    }

    /// Downloads files and folders into `folder`. Returns where each one landed.
    public static func download(_ host: FTPHost, _ entries: [RemoteStore.Entry], to folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var lines: [String] = []
        func collect(_ entry: RemoteStore.Entry, into folder: URL) throws -> URL {
            let target = folder.appendingPathComponent((entry.path as NSString).lastPathComponent)
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                for child in try list(host, entry.path, showHidden: true) {
                    _ = try collect((SFTP.join(entry.path, child.name), child.isDirectory), into: target)
                }
            } else {
                lines += [option("url", try address(host, entry.path, folder: false)), option("output", target.path)]
            }
            return target
        }
        let targets = try entries.map { try collect($0, into: folder) }
        // One run for all files, so the server sees one sign-in. remote-time keeps the dates.
        if !lines.isEmpty { try transfer(host, ["remote-time"] + lines) }
        return targets
    }

    /// Uploads files and folders into the server folder `folder`. Files with the same name are replaced.
    public static func upload(_ host: FTPHost, _ files: [URL], to folder: String) throws {
        var folders: [String] = []
        var lines: [String] = []
        func collect(_ file: URL, into folder: String) throws {
            let target = SFTP.join(folder, file.lastPathComponent)
            guard let item = DirectoryLister.item(atPath: file.path) else {
                throw ToolError(message: "“\(file.path)” is no longer there.")
            }
            if item.isDirectory {
                if item.isSymlink {
                    throw ToolError(message: "“\(file.path)” is a link to a folder. FTP cannot store links. Nothing was uploaded.")
                }
                try check(target)
                folders.append(target)
                for child in try DirectoryLister.list(file, showHidden: true) { try collect(child.url, into: target) }
            } else {
                try check(file.path)
                lines += [option("url", try address(host, target, folder: false)), option("upload-file", file.path)]
            }
        }
        for file in files { try collect(file, into: folder) }
        // The star lets a folder that is already there pass.
        if !folders.isEmpty { try command(host, folders.map { "*MKD " + $0 }) }
        if !lines.isEmpty { try transfer(host, lines) }
    }

    /// Uploads one file under another name.
    public static func upload(_ host: FTPHost, _ file: URL, as path: String) throws {
        try check(file.path)
        try transfer(host, [option("url", try address(host, path, folder: false)), option("upload-file", file.path)])
    }

    /// Sends commands in one session. It stops at the first one that fails.
    private static func command(_ host: FTPHost, _ commands: [String]) throws {
        for command in commands { try check(command) }
        let root = try address(host, "/", folder: true)
        try transfer(host, ["head", option("url", root), option("output", "/dev/null")] + commands.map { option("quote", $0) })
    }

    public static func makeFolder(_ host: FTPHost, _ path: String) throws { try command(host, ["MKD " + path]) }

    public static func rename(_ host: FTPHost, _ path: String, to newPath: String) throws {
        try command(host, ["RNFR " + path, "RNTO " + newPath])
    }

    /// Deletes files, and folders with everything in them. There is no trash on a server.
    public static func delete(_ host: FTPHost, _ entries: [RemoteStore.Entry]) throws {
        var commands: [String] = []
        func collect(_ entry: RemoteStore.Entry) throws {
            guard entry.isDirectory else { return commands.append("DELE " + entry.path) }
            // A link is removed, never followed: the listing does not report it as a folder.
            for child in try list(host, entry.path, showHidden: true) {
                try collect((SFTP.join(entry.path, child.name), child.isDirectory))
            }
            commands.append("RMD " + entry.path)
        }
        for entry in entries { try collect(entry) }
        if !commands.isEmpty { try command(host, commands) }
    }

    // MARK: Reading listings

    /// Lines such as `type=file;size=12;modify=20240131101500; name`.
    static func parseMLSD(_ text: String) -> [ListingParser.Line] {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.timeZone = TimeZone(identifier: "UTC")
        dates.dateFormat = "yyyyMMddHHmmss"
        return text.components(separatedBy: "\n").compactMap { raw in
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            guard let space = line.firstIndex(of: " ") else { return nil }
            var facts: [String: String] = [:]
            for fact in line[..<space].split(separator: ";") {
                guard let equals = fact.firstIndex(of: "=") else { continue }
                facts[fact[..<equals].lowercased()] = String(fact[fact.index(after: equals)...])
            }
            guard let type = facts["type"]?.lowercased(), type != "cdir", type != "pdir" else { return nil }
            let isLink = type.hasPrefix("os.unix=slink") || type.hasPrefix("os.unix=symlink")
            let isFolder = type == "dir"
            return ListingParser.Line(
                type: isLink ? "l" : (isFolder ? "d" : "-"),
                mode: facts["unix.mode"].flatMap { UInt16($0, radix: 8) }.map { $0 & 0o7777 } ?? (isFolder ? 0o755 : 0o644),
                size: facts["size"].flatMap { Int64($0) } ?? 0,
                modified: facts["modify"].flatMap { dates.date(from: String($0.prefix(14))) } ?? Date(timeIntervalSince1970: 0),
                name: String(line[line.index(after: space)...]), link: nil)
        }
    }

    /// The answer to LIST: like `ls -l`, or like `dir` on a Windows server.
    static func parseLIST(_ text: String) throws -> [ListingParser.Line] {
        let unix = ListingParser.parse(text)
        if !unix.isEmpty { return unix }
        let pattern = try NSRegularExpression(
            pattern: #"^(\d{2})-(\d{2})-(\d{2,4})\s+(\d{1,2}):(\d{2})\s*([AaPp][Mm])?\s+(<DIR>|\d+)\s(.*)$"#)
        var lines: [ListingParser.Line] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let ns = line as NSString
            guard let match = pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            func group(_ index: Int) -> String {
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
            var parts = DateComponents()
            parts.month = Int(group(1))
            parts.day = Int(group(2))
            let year = Int(group(3)) ?? 0
            parts.year = year >= 100 ? year : year + (year < 70 ? 2000 : 1900)
            var hour = Int(group(4)) ?? 0
            switch group(6).lowercased() {
            case "am": hour %= 12
            case "pm": hour = hour % 12 + 12
            default: break
            }
            parts.hour = hour
            parts.minute = Int(group(5))
            let isFolder = group(7) == "<DIR>"
            lines.append(ListingParser.Line(type: isFolder ? "d" : "-", mode: isFolder ? 0o755 : 0o644,
                                            size: Int64(group(7)) ?? 0,
                                            modified: Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 0),
                                            name: group(8).trimmingCharacters(in: .whitespaces), link: nil))
        }
        let rest = text.components(separatedBy: .newlines).filter { !$0.isEmpty && !$0.lowercased().hasPrefix("total ") }
        if lines.isEmpty && !rest.isEmpty {
            throw ToolError(message: "The server lists its files in a form McCommander cannot read:\n\(rest[0])")
        }
        return lines
    }
}
