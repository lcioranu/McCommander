import Foundation

/// Copies, moves or deletes files. `run()` blocks, so call it on a background queue.
///
/// A file is copied to a temporary name next to its target and then renamed over it,
/// so a cancelled or failed copy never leaves a half-written target file.
public final class FileOperation {
    public enum Kind { case copy, move, trash, delete }
    public enum ConflictChoice { case overwrite, overwriteAll, skip, skipAll, cancel }

    public struct Progress {
        public var currentPath = ""
        public var bytesDone: Int64 = 0
        public var bytesTotal: Int64 = 0
        public var itemsDone = 0
        public var itemsTotal = 0
        public init() {}
    }

    public struct Failure {
        public let path: String
        public let message: String
    }

    public struct Outcome {
        public let failures: [Failure]
        public let cancelled: Bool
    }

    public let kind: Kind
    public let sources: [URL]
    public let destination: URL?
    /// True: the sources are placed inside `destination`. False: the single source gets `destination` as its new path.
    public let destinationIsDirectory: Bool

    /// Called on the worker thread, at most about 20 times a second.
    public var onProgress: ((Progress) -> Void)?
    /// Called on the worker thread when a target file exists. Without a handler the file is skipped.
    public var onConflict: ((_ source: URL, _ target: URL) -> ConflictChoice)?

    private let lock = NSLock()
    private var cancelledFlag = false
    private var pausedFlag = false
    private var progress = Progress()
    private var bytesBase: Int64 = 0
    private var failures: [Failure] = []
    private var overwriteAll = false
    private var skipAll = false
    private var lastReport = Date.distantPast
    private var tempCounter = 0
    private let fm = FileManager.default

    public init(kind: Kind, sources: [URL], destination: URL? = nil, destinationIsDirectory: Bool = true) {
        self.kind = kind
        self.sources = sources
        self.destination = destination
        self.destinationIsDirectory = destinationIsDirectory
    }

    public func cancel() {
        lock.lock(); cancelledFlag = true; lock.unlock()
    }

    /// While true the operation waits before the next piece of work. Stopping still works.
    public var isPaused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return pausedFlag }
        set { lock.lock(); pausedFlag = newValue; lock.unlock() }
    }

    private func waitWhilePaused() {
        while isPaused && !isCancelled { usleep(100_000) }
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelledFlag
    }

    public func run() -> Outcome {
        switch kind {
        case .trash, .delete: runDelete()
        case .copy, .move: runTransfer()
        }
        report(force: true)
        return Outcome(failures: failures, cancelled: isCancelled)
    }

    // MARK: - Delete

    private func runDelete() {
        progress.itemsTotal = sources.count
        for source in sources {
            if isCancelled { break }
            progress.currentPath = source.path
            report()
            do {
                if kind == .trash {
                    try Self.moveToTrash(source)
                } else {
                    try fm.removeItem(at: source)
                }
            } catch {
                fail(source.path, error.localizedDescription)
            }
            progress.itemsDone += 1
        }
    }

    /// Moves a file to the Trash of its disk.
    ///
    /// For files of a cloud drive (Google Drive, OneDrive and others under ~/Library/CloudStorage) macOS can refuse
    /// the usual way with "you don't have permission", although the app may change those files. Such a drive has
    /// a Trash folder of its own, and moving the file there is what puts it in the drive's trash.
    public static func moveToTrash(_ source: URL) throws {
        let fm = FileManager.default
        do {
            try fm.trashItem(at: source, resultingItemURL: nil)
        } catch let refused as CocoaError where refused.code == .fileWriteNoPermission || refused.code == .fileReadNoPermission {
            guard let bin = try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: source, create: false),
                  bin.standardizedFileURL != fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL
            else { throw refused }
            var target = bin.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: target.path) {
                // As Finder does: the time is added to the name when the Trash already has one like it.
                let stamp = DateFormatter()
                stamp.dateFormat = "HH.mm.ss"
                let base = source.deletingPathExtension().lastPathComponent, ext = source.pathExtension
                let name = "\(base) \(stamp.string(from: Date()))" + (ext.isEmpty ? "" : "." + ext)
                target = bin.appendingPathComponent(name)
            }
            do { try fm.moveItem(at: source, to: target) } catch { throw refused }
        }
    }

    // MARK: - Copy and move

    private func runTransfer() {
        guard let destination else { return }
        var pairs: [(URL, URL)] = []
        if destinationIsDirectory {
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            } catch {
                fail(destination.path, error.localizedDescription)
                return
            }
            pairs = sources.map { ($0, destination.appendingPathComponent($0.lastPathComponent)) }
        } else {
            guard sources.count == 1 else {
                fail(destination.path, "Several files cannot be given the same name.")
                return
            }
            try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            pairs = [(sources[0], destination)]
        }

        var slow = pairs
        if kind == .move {
            slow = []
            for (source, target) in pairs {
                if isCancelled { return }
                if !fastMove(source, target) { slow.append((source, target)) }
            }
        }
        for (source, _) in slow {
            let (bytes, count) = Self.measure(source)
            progress.bytesTotal += bytes
            progress.itemsTotal += count
        }
        for (source, target) in slow {
            if isCancelled { return }
            transfer(source.path, target.path)
        }
    }

    /// Moves by renaming, which is instant on one volume.
    /// Returns false when the item has to be copied and deleted instead.
    private func fastMove(_ source: URL, _ target: URL) -> Bool {
        var s = stat(), d = stat(), parent = stat()
        guard lstat(source.path, &s) == 0 else {
            fail(source.path, Self.errnoText())
            return true
        }
        guard stat(target.deletingLastPathComponent().path, &parent) == 0 else { return false }
        if parent.st_dev != s.st_dev { return false }
        let sourceIsDir = Self.isDir(s)
        if lstat(target.path, &d) == 0 {
            if s.st_dev == d.st_dev && s.st_ino == d.st_ino {
                // The same file: only a change of letter case in the name is a real rename.
                if source.path != target.path, Darwin.rename(source.path, target.path) == 0 { return true }
                fail(source.path, "Source and target are the same file.")
                return true
            }
            if sourceIsDir || Self.isDir(d) { return false }
            if !resolveConflict(source.path, target.path) { return true }
        }
        if sourceIsDir && Self.isInside(target.path, source.path) {
            fail(source.path, "A folder cannot be moved into itself.")
            return true
        }
        if Darwin.rename(source.path, target.path) == 0 { return true }
        if errno == EXDEV { return false }
        fail(source.path, Self.errnoText())
        return true
    }

    private func transfer(_ source: String, _ target: String) {
        if isCancelled { return }
        var s = stat()
        guard lstat(source, &s) == 0 else {
            fail(source, Self.errnoText())
            return
        }
        if Self.isDir(s) {
            transferDirectory(source, target)
            return
        }
        let size = Int64(s.st_size)
        progress.currentPath = source
        report()
        let type = s.st_mode & S_IFMT
        guard type == S_IFREG || type == S_IFLNK else {
            fail(source, "This kind of file (device, pipe or socket) is not copied.")
            advance(size)
            return
        }
        var d = stat()
        if lstat(target, &d) == 0 {
            if s.st_dev == d.st_dev && s.st_ino == d.st_ino {
                fail(source, "Source and target are the same file.")
                advance(size)
                return
            }
            if Self.isDir(d) {
                fail(target, "A folder with this name already exists.")
                advance(size)
                return
            }
            if !resolveConflict(source, target) {
                advance(size)
                return
            }
        }
        tempCounter += 1
        let temp = (target as NSString).deletingLastPathComponent + "/.mccommander-\(getpid())-\(tempCounter).tmp"
        if copyFile(source, temp) {
            if Darwin.rename(temp, target) != 0 {
                fail(target, Self.errnoText())
                unlink(temp)
            } else if kind == .move, unlink(source) != 0 {
                fail(source, "Copied, but the original could not be removed: " + Self.errnoText())
            }
        } else {
            unlink(temp)
        }
        advance(size)
    }

    private func transferDirectory(_ source: String, _ target: String) {
        if Self.isInside(target, source) {
            fail(source, "A folder cannot be copied into itself.")
            return
        }
        var d = stat()
        if stat(target, &d) == 0 {
            guard Self.isDir(d) else {
                fail(target, "A file with this name already exists.")
                return
            }
        } else if mkdir(target, 0o755) != 0 {
            fail(target, Self.errnoText())
            return
        }
        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: source)
        } catch {
            fail(source, error.localizedDescription)
            return
        }
        for name in names {
            if isCancelled { return }
            transfer(source + "/" + name, target + "/" + name)
        }
        // Permissions, dates and extended attributes of the folder itself.
        copyfile(source, target, nil, Self.metadataFlags)
        // Fails, as it should, when a file was skipped and the folder is not empty.
        if kind == .move { rmdir(source) }
    }

    // MARK: - Low-level copy

    private static let metadataFlags: copyfile_flags_t = 0b0111            // ACL, stat, extended attributes
    private static let copyFlags: copyfile_flags_t = 0b1111                // metadata and data
        | (1 << 18)                                                        // do not follow a source symlink
        | (1 << 24)                                                        // clone on APFS when possible

    private func copyFile(_ source: String, _ target: String) -> Bool {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, _, _, context in
            guard what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let context else { return COPYFILE_CONTINUE }
            let operation = Unmanaged<FileOperation>.fromOpaque(context).takeUnretainedValue()
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            return operation.fileProgress(Int64(copied)) ? COPYFILE_CONTINUE : COPYFILE_QUIT
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())
        if copyfile(source, target, state, Self.copyFlags) == 0 { return true }
        if !isCancelled { fail(source, Self.errnoText()) }
        return false
    }

    private func fileProgress(_ copied: Int64) -> Bool {
        progress.bytesDone = bytesBase + copied
        report()
        waitWhilePaused()
        return !isCancelled
    }

    // MARK: - Helpers

    private func resolveConflict(_ source: String, _ target: String) -> Bool {
        if overwriteAll { return true }
        if skipAll { return false }
        let choice = onConflict?(URL(fileURLWithPath: source), URL(fileURLWithPath: target)) ?? .skip
        switch choice {
        case .overwrite: return true
        case .overwriteAll: overwriteAll = true; return true
        case .skip: return false
        case .skipAll: skipAll = true; return false
        case .cancel: cancel(); return false
        }
    }

    private func advance(_ size: Int64) {
        bytesBase += size
        progress.bytesDone = bytesBase
        progress.itemsDone += 1
        report()
        waitWhilePaused()
    }

    private func report(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastReport) > 0.05 else { return }
        lastReport = now
        onProgress?(progress)
    }

    private func fail(_ path: String, _ message: String) {
        failures.append(Failure(path: path, message: message))
    }

    private static func errnoText() -> String { String(cString: strerror(errno)) }

    private static func isDir(_ st: stat) -> Bool { (st.st_mode & S_IFMT) == S_IFDIR }

    private static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// Total size and number of files below `url`.
    public static func measure(_ url: URL, isCancelled: () -> Bool = { false }) -> (bytes: Int64, files: Int) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return (0, 0) }
        guard isDir(st) else { return (Int64(st.st_size), 1) }
        var bytes: Int64 = 0
        var files = 0
        var stack = [url.path]
        while let directory = stack.popLast() {
            if isCancelled() { break }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { continue }
            for name in names {
                let path = directory + "/" + name
                guard lstat(path, &st) == 0 else { continue }
                if isDir(st) {
                    stack.append(path)
                } else {
                    bytes += Int64(st.st_size)
                    files += 1
                }
            }
        }
        return (bytes, files)
    }

    /// Renames one item in place. A change of letter case only is allowed.
    public static func rename(_ url: URL, to newName: String) throws -> URL {
        guard !newName.isEmpty, !newName.contains("/") else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError,
                          userInfo: [NSLocalizedDescriptionKey: "The name is empty or contains a slash."])
        }
        let target = url.deletingLastPathComponent().appendingPathComponent(newName)
        var s = stat(), d = stat()
        if lstat(target.path, &d) == 0, lstat(url.path, &s) == 0, !(s.st_dev == d.st_dev && s.st_ino == d.st_ino) {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteFileExistsError,
                          userInfo: [NSLocalizedDescriptionKey: "“\(newName)” already exists."])
        }
        if Darwin.rename(url.path, target.path) != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: errnoText()])
        }
        return target
    }
}
