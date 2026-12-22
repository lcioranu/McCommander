import Foundation

extension Archiver {
    /// Archive types that can be opened like a folder. A lone `.gz` or `.bz2` holds one file, not a folder.
    private static let browsable: Set<String> = [
        "zip", "jar", "tar", "tgz", "tbz", "tbz2", "txz", "7z", "rar", "cpio", "iso",
    ]

    public static func isBrowsable(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if browsable.contains(url.pathExtension.lowercased()) { return true }
        return [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst"].contains { name.hasSuffix($0) }
    }
}

/// The contents of one archive, read once with `tar -tv` and kept while the archive does not change.
public final class ArchiveIndex {
    struct Entry {
        var path: String
        /// What comes before `path` in the archive: nothing, `./` or `/`.
        var prefix: String
        var isDirectory: Bool
        var isSymlink: Bool
        var size: Int64
        var modified: Date
        var mode: UInt16
        /// For a hard link: the path in the archive that holds the data.
        var hardLink: String?
    }

    private(set) var entries: [String: Entry] = [:]
    /// Folders that have no entry of their own; they show because something is stored below them.
    private(set) var impliedFolders = Set<String>()
    /// Whether the paths are stored as `./path`.
    private(set) var usesDotPrefix = false
    private var children: [String: [String]] = [:]

    private static var cache: [String: (stamp: String, index: ArchiveIndex)] = [:]
    private static let lock = NSLock()

    public static func load(_ archive: URL) throws -> ArchiveIndex {
        var st = stat()
        guard stat(archive.path, &st) == 0 else { throw ToolError(message: "The archive is no longer there.") }
        let stamp = "\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec).\(st.st_size)"
        lock.lock()
        let hit = cache[archive.path]
        lock.unlock()
        if let hit, hit.stamp == stamp { return hit.index }
        let listing = try Shell.run("/usr/bin/tar", ["-tvf", archive.path])
        let index = ArchiveIndex(listing: listing)
        lock.lock()
        if cache.count > 8 { cache.removeAll() }
        cache[archive.path] = (stamp, index)
        lock.unlock()
        return index
    }

    init(listing: String) {
        for line in ListingParser.parse(listing) {
            var name = line.name
            var prefix = ""
            if name.hasPrefix("./") {
                prefix = "./"
                usesDotPrefix = true
                name.removeFirst(2)
            } else if name.hasPrefix("/") {
                prefix = "/"
            }
            let isDirectory = line.type == "d" || name.hasSuffix("/")
            let parts = name.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if parts.isEmpty || parts.contains("..") || parts == ["."] { continue }
            let path = parts.joined(separator: "/")
            add(Entry(path: path, prefix: prefix, isDirectory: isDirectory, isSymlink: line.type == "l",
                      size: line.size, modified: line.modified, mode: line.mode,
                      hardLink: line.link.map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }))
        }
    }

    private func add(_ entry: Entry) {
        let known = entries[entry.path]
        entries[entry.path] = entry
        impliedFolders.remove(entry.path)
        if known != nil { return }
        let parent = (entry.path as NSString).deletingLastPathComponent
        children[parent, default: []].append((entry.path as NSString).lastPathComponent)
        // Some archives list files without listing their folders.
        if !parent.isEmpty && entries[parent] == nil {
            add(Entry(path: parent, prefix: entry.prefix, isDirectory: true, isSymlink: false, size: 0,
                      modified: entry.modified, mode: 0o755))
            impliedFolders.insert(parent)
        }
    }

    public func list(_ inner: String, archive: URL, showHidden: Bool) throws -> [FileItem] {
        if !inner.isEmpty {
            guard let folder = entries[inner], folder.isDirectory else {
                throw ToolError(message: "“\(inner)” is not a folder in this archive.")
            }
        }
        let base = archive.path + (inner.isEmpty ? "" : "/" + inner)
        var items: [FileItem] = []
        for name in children[inner] ?? [] {
            guard let entry = entries[inner.isEmpty ? name : inner + "/" + name] else { continue }
            let hidden = name.hasPrefix(".")
            if hidden && !showHidden { continue }
            items.append(FileItem(url: URL(fileURLWithPath: base + "/" + name, isDirectory: entry.isDirectory),
                                  name: name, isDirectory: entry.isDirectory, isSymlink: entry.isSymlink,
                                  isHidden: hidden, size: entry.isDirectory ? 0 : entry.size,
                                  modified: entry.modified, mode: entry.mode))
        }
        return items
    }

    /// Total size and number of the files below `paths`.
    public func measure(_ paths: [String]) -> (bytes: Int64, files: Int) {
        var bytes: Int64 = 0, files = 0
        for entry in entries.values where !entry.isDirectory {
            if paths.contains(where: { entry.path == $0 || entry.path.hasPrefix($0 + "/") }) {
                bytes += entry.size
                files += 1
            }
        }
        return (bytes, files)
    }

    /// Unpacks the entries `paths` (and what is below them) into `folder`, keeping their paths.
    /// Returns where each one landed.
    public func extract(_ paths: [String], from archive: URL, to folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var members: [String] = []
        for path in paths {
            guard let entry = entries[path] else { throw ToolError(message: "“\(path)” is not in this archive.") }
            // tar reads member names as patterns, so the pattern characters are escaped.
            var escaped = ""
            for character in entry.prefix + entry.path {
                if "*?[]\\".contains(character) { escaped.append("\\") }
                escaped.append(character)
            }
            members.append(escaped)
        }
        try Shell.run("/usr/bin/tar", ["-xf", archive.path, "-C", folder.path] + members)
        return paths.map { folder.appendingPathComponent($0) }
    }
}
