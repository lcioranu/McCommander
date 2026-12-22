import Foundation

/// Adding to and deleting from archives other than zip.
///
/// These formats cannot be changed in place, so `tar` writes a new archive next to the old one: it copies the
/// entries that stay straight from the old archive, without unpacking them, and adds the new ones. The old
/// archive is replaced only after the new one was written and holds everything it should.
extension Archiver {
    /// The `tar` options that write the kind of archive the file name stands for. Nil: `tar` cannot write it.
    static func rewriteOptions(_ archive: URL) -> [String]? {
        let name = archive.lastPathComponent.lowercased()
        let kinds: [([String], [String])] = [
            ([".tar"], ["--format", "pax"]),
            ([".tar.gz", ".tgz"], ["--format", "pax", "--gzip"]),
            ([".tar.bz2", ".tbz", ".tbz2"], ["--format", "pax", "--bzip2"]),
            ([".tar.xz", ".txz"], ["--format", "pax", "--xz"]),
            ([".7z"], ["--format", "7zip"]),
            ([".cpio"], ["--format", "cpio"]),
        ]
        return kinds.first { kind in kind.0.contains { name.hasSuffix($0) } }?.1
    }

    /// Adds files and folders to the folder `inner`. Files with the same name are replaced, folders are merged.
    static func rewrite(_ archive: URL, adding sources: [URL], inner: String) throws {
        let index = try ArchiveIndex.load(archive)
        let stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("McCommander/add-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        // The new files are laid out as in the archive, below a folder whose name is taken off again by `-s`.
        // That name also keeps them apart from the old entries, which are left out by path.
        let mark = "mcc-" + UUID().uuidString
        let top = stage.appendingPathComponent(mark, isDirectory: true)
        let folder = inner.isEmpty ? top : top.appendingPathComponent(inner, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var names: [String] = []
        var replaced: [String] = []
        func collect(_ path: String) throws {
            guard let item = DirectoryLister.item(atPath: top.path + "/" + path) else {
                throw ToolError(message: "“\(path)” could not be read.")
            }
            let old = index.entries[path]
            let isFolder = item.isDirectory && !item.isSymlink
            if let old, !(isFolder && old.isDirectory) { replaced.append(path) }
            // A folder that is already in the archive keeps its entry there.
            if !(isFolder && old?.isDirectory == true) { names.append(mark + "/" + path) }
            guard isFolder else { return }
            for child in try FileManager.default.contentsOfDirectory(atPath: top.path + "/" + path).sorted() {
                try collect(path + "/" + child)
            }
        }
        for source in sources {
            // On the same disk this is a clone and takes no space.
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
            try collect(inner.isEmpty ? source.lastPathComponent : inner + "/" + source.lastPathComponent)
        }
        guard !names.isEmpty else { return }
        let list = stage.appendingPathComponent("names")
        try Data(names.joined(separator: "\0").appending("\0").utf8).write(to: list)
        try write(archive, index: index, leavingOut: replaced,
                  adding: ["-s", ",^\(mark)/,\(index.usesDotPrefix ? "./" : ""),", "-C", stage.path, "-n", "--null", "-T", list.path],
                  added: Set(names.map { String($0.dropFirst(mark.count + 1)) }))
    }

    /// Deletes entries, and folders with everything in them.
    static func rewrite(_ archive: URL, removing paths: [String]) throws {
        let index = try ArchiveIndex.load(archive)
        let known = paths.filter { index.entries[$0] != nil }
        guard !known.isEmpty else {
            throw ToolError(message: "Nothing was deleted: the entries were not found in the archive.")
        }
        try write(archive, index: index, leavingOut: known, adding: [], added: [])
    }

    private static func write(_ archive: URL, index: ArchiveIndex, leavingOut: [String], adding: [String],
                              added: Set<String>) throws {
        // A link to an archive stays a link: the archive it points to is the one that changes.
        let real = archive.resolvingSymlinksInPath()
        guard let format = rewriteOptions(archive) else {
            throw ToolError(message: "“\(archive.lastPathComponent)” is of a kind that can only be read.")
        }
        func isLeftOut(_ path: String) -> Bool {
            leavingOut.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        let staying = index.entries.values.filter { !isLeftOut($0.path) }
        // A hard link holds no data of its own; without the file it points to it would be lost.
        if let link = staying.first(where: { $0.hardLink.map(isLeftOut) ?? false }) {
            throw ToolError(message: "“\(link.path)” is stored as a link to “\(link.hardLink!)”, so that file "
                + "cannot be deleted or replaced on its own. Unpack the archive, change it and pack it again.")
        }
        let excluded = leavingOut.compactMap { index.entries[$0] }.flatMap { ["--exclude", "^" + literal($0.prefix + $0.path)] }
        let new = real.deletingLastPathComponent()
            .appendingPathComponent(".\(real.lastPathComponent).mcc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: new) }
        // Without COPYFILE_DISABLE tar adds a "._" entry for every file that has Finder data.
        try Shell.run("/usr/bin/tar", ["-c"] + format + ["-f", new.path] + excluded + adding + ["@" + real.path],
                      environment: ["COPYFILE_DISABLE": "1"])
        let made = Set(try ArchiveIndex(listing: Shell.run("/usr/bin/tar", ["-tvf", new.path])).entries.keys)
        let wanted = Set(staying.map(\.path)).union(added)
        guard wanted.isSubset(of: made.union(index.impliedFolders)) else {
            throw ToolError(message: "The new archive was not complete, so “\(archive.lastPathComponent)” was left as it was.")
        }
        _ = try FileManager.default.replaceItemAt(real, withItemAt: new)
    }

    /// A path as a pattern that matches only itself.
    private static func literal(_ path: String) -> String {
        var out = ""
        for character in path {
            if "*?[]\\$^".contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }
}
