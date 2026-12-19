import Foundation

/// Finds files by name mask and, optionally, by text they contain. `run()` blocks.
public final class FileSearch {
    public struct Options {
        public var root: URL
        public var mask: String
        public var text: String
        public var caseSensitive: Bool
        public var recursive: Bool
        public var includeHidden: Bool

        public init(root: URL, mask: String = "*", text: String = "", caseSensitive: Bool = false,
                    recursive: Bool = true, includeHidden: Bool = true) {
            self.root = root
            self.mask = mask
            self.text = text
            self.caseSensitive = caseSensitive
            self.recursive = recursive
            self.includeHidden = includeHidden
        }
    }

    /// Files larger than this are not searched for text.
    public static let maxTextSearchSize: Int64 = 512 * 1024 * 1024

    public let options: Options
    /// Called on the worker thread with batches of results.
    public var onFound: (([URL]) -> Void)?
    /// Called on the worker thread with the directory being read.
    public var onDirectory: ((String) -> Void)?

    private let lock = NSLock()
    private var cancelledFlag = false

    public init(_ options: Options) {
        self.options = options
    }

    public func cancel() {
        lock.lock(); cancelledFlag = true; lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelledFlag
    }

    /// Returns the number of files found.
    @discardableResult
    public func run() -> Int {
        let mask = WildcardMask(options.mask.isEmpty ? "*" : options.mask, substringIfPlain: true)
        let needle = Array(options.text.utf8)
        var batch: [URL] = []
        var total = 0
        var lastFlush = Date()
        var stack = [options.root.path]
        var st = stat()

        func flush() {
            if !batch.isEmpty { onFound?(batch); batch.removeAll() }
            lastFlush = Date()
        }

        while let directory = stack.popLast() {
            if isCancelled { break }
            onDirectory?(directory)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { continue }
            let prefix = directory.hasSuffix("/") ? directory : directory + "/"
            for name in names.sorted() {
                if isCancelled { break }
                if !options.includeHidden && name.hasPrefix(".") { continue }
                let path = prefix + name
                guard lstat(path, &st) == 0 else { continue }
                let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                if isDir && options.recursive { stack.append(path) }
                guard mask.matches(name) else { continue }
                if !needle.isEmpty {
                    guard (st.st_mode & S_IFMT) == S_IFREG,
                          Self.file(path, size: Int64(st.st_size), contains: needle, caseSensitive: options.caseSensitive)
                    else { continue }
                }
                batch.append(URL(fileURLWithPath: path, isDirectory: isDir))
                total += 1
                if batch.count >= 200 || Date().timeIntervalSince(lastFlush) > 0.2 { flush() }
            }
        }
        flush()
        return total
    }

    static func file(_ path: String, size: Int64, contains needle: [UInt8], caseSensitive: Bool) -> Bool {
        guard size >= Int64(needle.count), size <= maxTextSearchSize,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return false }
        return data.withUnsafeBytes { contains($0, needle, caseSensitive: caseSensitive) }
    }

    /// Byte search. Without case sensitivity only the letters A–Z are folded.
    public static func contains(_ haystack: UnsafeRawBufferPointer, _ needle: [UInt8], caseSensitive: Bool) -> Bool {
        let n = needle.count
        guard n > 0 else { return true }
        guard haystack.count >= n, let base = haystack.baseAddress else { return false }
        if caseSensitive {
            return needle.withUnsafeBytes { memmem(base, haystack.count, $0.baseAddress, n) != nil }
        }
        func fold(_ b: UInt8) -> UInt8 { b >= 65 && b <= 90 ? b + 32 : b }
        let folded = needle.map(fold)
        let bytes = haystack.bindMemory(to: UInt8.self)
        let first = folded[0]
        var i = 0
        let last = bytes.count - n
        while i <= last {
            if fold(bytes[i]) == first {
                var j = 1
                while j < n && fold(bytes[i + j]) == folded[j] { j += 1 }
                if j == n { return true }
            }
            i += 1
        }
        return false
    }
}
