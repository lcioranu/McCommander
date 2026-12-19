import Foundation

/// One file that exists in the left folder, the right folder or both, with what to do about it.
public struct SyncEntry: Equatable {
    public enum State { case equal, leftNewer, rightNewer, leftOnly, rightOnly, different }
    public enum Action { case none, copyToRight, copyToLeft }

    /// Path below the two folders, for example `docs/notes.txt`.
    public let path: String
    public let left: FileItem?
    public let right: FileItem?
    public let state: State
    public var action: Action

    /// The actions that make sense for this file.
    public var possibleActions: [Action] {
        switch state {
        case .leftOnly: return [.copyToRight, .none]
        case .rightOnly: return [.copyToLeft, .none]
        case .equal: return [.none]
        default: return [.copyToRight, .copyToLeft, .none]
        }
    }
}

public enum FolderSync {
    public struct Options {
        public var subfolders = true
        public var byContent = false
        public var showHidden = false
        /// True when a side is an archive or a server, whose listings give dates to the minute, or to the day for
        /// files older than half a year. Dates that close count as the same.
        public var coarseDates = false
        public init(subfolders: Bool = true, byContent: Bool = false, showHidden: Bool = false, coarseDates: Bool = false) {
            self.subfolders = subfolders
            self.byContent = byContent
            self.showHidden = showHidden
            self.coarseDates = coarseDates
        }
    }

    public enum Direction { case both, toRight, toLeft }

    /// Compares the files of two folders. Folders themselves are not listed, only the files in them.
    /// The folders may be on disk, inside an archive, on a server or in a plugin. `progress` gets the number of
    /// files found so far and the folder being read. When cancelled, what was found until then is compared.
    public static func compare(left: URL, right: URL, options: Options = Options(),
                               progress: (_ files: Int, _ folder: String) -> Void = { _, _ in },
                               isCancelled: () -> Bool = { false }) -> [SyncEntry] {
        var count = 0
        let l = files(in: left, options: options, count: &count, progress: progress, isCancelled: isCancelled)
        let r = files(in: right, options: options, count: &count, progress: progress, isCancelled: isCancelled)
        var entries: [SyncEntry] = []
        for path in Set(l.keys).union(r.keys).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let a = l[path], b = r[path]
            var state = SyncEntry.State.equal
            if let a, let b {
                let delta = a.modified.timeIntervalSince(b.modified)
                var slack = 2.0
                if options.coarseDates {
                    slack = min(a.modified, b.modified).timeIntervalSinceNow < -170 * 86400 ? 86400 : 61
                }
                let newer: SyncEntry.State = delta > slack ? .leftNewer : (delta < -slack ? .rightNewer : .different)
                if options.byContent && !options.coarseDates && !isCancelled() {
                    state = a.size == b.size && FileCompare.sameContent(a.url, b.url) ? .equal : newer
                } else {
                    state = abs(delta) <= slack && a.size == b.size ? .equal : newer
                }
            } else {
                state = a != nil ? .leftOnly : .rightOnly
            }
            entries.append(SyncEntry(path: path, left: a, right: b, state: state, action: .none))
        }
        return withActions(entries, direction: .both)
    }

    /// Sets the suggested action of every entry for one direction.
    public static func withActions(_ entries: [SyncEntry], direction: Direction) -> [SyncEntry] {
        entries.map { entry in
            var copy = entry
            switch (entry.state, direction) {
            case (.equal, _), (.different, .both): copy.action = .none
            case (.leftOnly, .both), (.leftOnly, .toRight), (.leftNewer, .both): copy.action = .copyToRight
            case (.rightOnly, .both), (.rightOnly, .toLeft), (.rightNewer, .both): copy.action = .copyToLeft
            case (.leftOnly, .toLeft), (.rightOnly, .toRight): copy.action = .none
            case (_, .toRight): copy.action = .copyToRight
            case (_, .toLeft): copy.action = .copyToLeft
            }
            return copy
        }
    }

    private static func files(in root: URL, options: Options, count: inout Int,
                              progress: (_ files: Int, _ folder: String) -> Void, isCancelled: () -> Bool) -> [String: FileItem] {
        var found: [String: FileItem] = [:]
        // Folders are kept in a list, not walked by calling itself, so a very deep tree is no problem.
        var waiting: [(URL, String)] = [(root, "")]
        while let (folder, prefix) = waiting.popLast() {
            if isCancelled() { break }
            progress(count, folder.path)
            guard let items = try? VirtualLister.list(folder, showHidden: options.showHidden) else { continue }
            for item in items where !item.isParent {
                if item.isDirectory {
                    // A link to a folder is not followed, and an app bundle is not taken apart.
                    if options.subfolders && !item.isSymlink && !item.isPackage { waiting.append((item.url, prefix + item.name + "/")) }
                } else {
                    found[prefix + item.name] = item
                    count += 1
                }
            }
        }
        return found
    }

    /// Copies the files as their actions say. A file that is replaced is swapped in only after the copy is complete.
    /// Returns the files that could not be copied.
    public static func apply(_ entries: [SyncEntry], left: URL, right: URL,
                             progress: (_ done: Int, _ total: Int, _ path: String) -> Void = { _, _, _ in },
                             isCancelled: () -> Bool = { false }) -> [(path: String, message: String)] {
        let work = entries.filter { $0.action != .none }
        var failures: [(path: String, message: String)] = []
        var madeFolders = Set<String>()
        let stage = FileManager.default.temporaryDirectory.appendingPathComponent("McCommander/sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        for (index, entry) in work.enumerated() {
            if isCancelled() { break }
            progress(index, work.count, entry.path)
            let toRight = entry.action == .copyToRight
            do {
                try copy(entry.path, from: toRight ? left : right, to: toRight ? right : left, stage: stage, madeFolders: &madeFolders)
            } catch {
                failures.append((entry.path, error.localizedDescription))
            }
        }
        progress(work.count, work.count, "")
        return failures
    }

    /// Copies the file `path` below `from` to the same path below `to`, wherever the two folders are.
    private static func copy(_ path: String, from: URL, to: URL, stage: URL, madeFolders: inout Set<String>) throws {
        let manager = FileManager.default
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let sourceFolder = folder.isEmpty ? from : from.appendingPathComponent(folder)
        let targetFolder = folder.isEmpty ? to : to.appendingPathComponent(folder)

        // The file as it is on this Mac: the file itself, or a copy fetched into the staging folder.
        var local = sourceFolder.appendingPathComponent(name)
        var fetched = false
        switch Location.resolve(directory: sourceFolder) {
        case .local:
            break
        case .archive(let file, let inner):
            let place = stage.appendingPathComponent(UUID().uuidString, isDirectory: true)
            guard let got = try ArchiveIndex.load(file).extract([inner.isEmpty ? name : inner + "/" + name], from: file, to: place).first else {
                throw ToolError(message: "The file could not be taken out of the archive.")
            }
            (local, fetched) = (got, true)
        case .remote(let store, let remote):
            let place = stage.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try manager.createDirectory(at: place, withIntermediateDirectories: true)
            guard let got = try store.download([(SFTP.join(remote, name), false)], to: place).first else {
                throw ToolError(message: "The file could not be fetched.")
            }
            (local, fetched) = (got, true)
        }
        defer { if fetched { try? manager.removeItem(at: local.deletingLastPathComponent()) } }

        switch Location.resolve(directory: targetFolder) {
        case .archive:
            throw ToolError(message: "Files cannot be copied into an archive from here.")
        case .remote(let store, let remote):
            // Make the folders above the file, from the top of the compared folder down.
            if case .remote(_, let top) = Location.resolve(directory: to), !folder.isEmpty {
                var current = top
                for part in folder.split(separator: "/") {
                    current = SFTP.join(current, String(part))
                    if madeFolders.insert(store.url(current).path).inserted { try? store.makeFolder(current) }
                }
            }
            try store.upload(local, as: SFTP.join(remote, name))
        case .local:
            let target = targetFolder.appendingPathComponent(name)
            let temporary = targetFolder.appendingPathComponent(".mccommander-sync-\(UUID().uuidString)")
            do {
                try manager.createDirectory(at: targetFolder, withIntermediateDirectories: true)
                try manager.copyItem(at: local, to: temporary)
                if rename(temporary.path, target.path) != 0 { throw ToolError(message: String(cString: strerror(errno))) }
            } catch {
                try? manager.removeItem(at: temporary)
                throw error
            }
        }
    }
}
