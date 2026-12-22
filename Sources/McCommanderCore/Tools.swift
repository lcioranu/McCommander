import Foundation

public enum Format {
    private static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let dates: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("yyyyMMdd HHmm")
        return f
    }()

    /// Call on the main thread only.
    public static func size(_ value: Int64) -> String { bytes.string(fromByteCount: value) }

    /// Call on the main thread only.
    public static func date(_ value: Date) -> String { dates.string(from: value) }
}

public struct ToolError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

/// Packs and unpacks archives with the tools that come with macOS.
public enum Archiver {
    public static let extensions: Set<String> = [
        "zip", "jar", "tar", "tgz", "gz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar", "cpio", "iso",
    ]

    public static func isArchive(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// Packs `names` (entries of `directory`) into `archive`. The archive type follows from its extension.
    public static func pack(names: [String], in directory: URL, to archive: URL) throws {
        let safe = names.map { $0.hasPrefix("-") ? "./" + $0 : $0 }
        if archive.pathExtension.lowercased() == "zip" {
            try run("/usr/bin/zip", ["-r", "-q", "-y", archive.path] + safe, in: directory)
        } else {
            try run("/usr/bin/tar", ["-a", "-cf", archive.path] + safe, in: directory)
        }
    }

    /// Archives that files can be added to and deleted from while they are open as a folder.
    public static func isWritable(_ archive: URL) -> Bool {
        isZip(archive) || rewriteOptions(archive) != nil
    }

    private static func isZip(_ archive: URL) -> Bool {
        ["zip", "jar"].contains(archive.pathExtension.lowercased())
    }

    /// Adds files and folders to the folder `inner` of an archive. Entries with the same name are replaced.
    public static func add(_ sources: [URL], to archive: URL, inner: String) throws {
        guard isZip(archive) else { return try rewrite(archive, adding: sources, inner: inner) }
        // zip stores paths as they are given, so the files are reached through links laid out like the archive.
        let stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("McCommander/zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        let folder = inner.isEmpty ? stage : stage.appendingPathComponent(inner, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var names: [String] = []
        for source in sources {
            let name = source.lastPathComponent
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: source)
            names.append(inner.isEmpty ? (name.hasPrefix("-") ? "./" + name : name) : inner + "/" + name)
        }
        try run("/usr/bin/zip", ["-r", "-q", archive.path] + names, in: stage)
    }

    /// Deletes entries from an archive. `paths` are paths inside the archive.
    public static func remove(_ paths: [(path: String, isDirectory: Bool)], from archive: URL) throws {
        guard isZip(archive) else { return try rewrite(archive, removing: paths.map(\.path)) }
        func literal(_ text: String) -> String {
            var out = ""
            for character in text {
                if "*?[]\\".contains(character) { out.append("\\") }
                out.append(character)
            }
            return out
        }
        var patterns: [String] = []
        for entry in paths {
            patterns.append(literal(entry.path))
            if entry.isDirectory { patterns += [literal(entry.path) + "/", literal(entry.path) + "/*"] }
        }
        do {
            try run("/usr/bin/zip", ["-q", "-d", archive.path] + patterns, in: archive.deletingLastPathComponent())
        } catch let error as ToolError where error.message.contains("status 12") || error.message.contains("nothing to do") {
            throw ToolError(message: "Nothing was deleted: the entries were not found in the archive.")
        }
    }

    public static func unpack(_ archive: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        if ["zip", "jar"].contains(archive.pathExtension.lowercased()) {
            try run("/usr/bin/ditto", ["-x", "-k", archive.path, destination.path], in: destination)
        } else {
            try run("/usr/bin/tar", ["-xf", archive.path, "-C", destination.path], in: destination)
        }
    }

    private static func run(_ tool: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ToolError(message: text.isEmpty ? "\(tool) ended with status \(process.terminationStatus)." : text)
        }
    }
}

public enum DirectoryCompare {
    /// Names to mark on each side: files that the other side lacks, that are newer, or that differ in size.
    public static func differences(left: [FileItem], right: [FileItem]) -> (left: Set<String>, right: Set<String>) {
        func files(_ items: [FileItem]) -> [String: FileItem] {
            var map: [String: FileItem] = [:]
            for item in items where !item.isBrowsable && !item.isParent { map[item.name] = item }
            return map
        }
        let l = files(left), r = files(right)
        var markLeft = Set<String>(), markRight = Set<String>()
        for (name, a) in l {
            guard let b = r[name] else { markLeft.insert(name); continue }
            let delta = a.modified.timeIntervalSince(b.modified)
            if delta > 2 {
                markLeft.insert(name)
            } else if delta < -2 {
                markRight.insert(name)
            } else if a.size != b.size {
                markLeft.insert(name)
                markRight.insert(name)
            }
        }
        for name in r.keys where l[name] == nil { markRight.insert(name) }
        return (markLeft, markRight)
    }
}
