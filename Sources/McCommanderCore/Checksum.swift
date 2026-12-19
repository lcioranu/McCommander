import CryptoKit
import Foundation

/// Checksums of files, and the checksum files that `shasum` and `md5sum` write and read.
public enum Checksum {
    public enum Algorithm: String, CaseIterable {
        case md5, sha1, sha256, sha512

        public var title: String { self == .md5 ? "MD5" : "SHA-" + rawValue.dropFirst(3) }

        /// The algorithm a checksum file is written with, from its name: `files.sha256`, `SHA256SUMS`, `MD5SUMS`.
        public init?(fileName: String) {
            let lower = fileName.lowercased()
            let found = Algorithm.allCases.first { lower.hasSuffix("." + $0.rawValue) || lower.hasPrefix($0.rawValue + "sum") }
            guard let found else { return nil }
            self = found
        }
    }

    public struct Line: Equatable {
        public let hash: String
        public let path: String
        public init(hash: String, path: String) {
            self.hash = hash
            self.path = path
        }
    }

    public enum Verdict: Equatable { case ok, different, missing }

    /// The checksum of a file as lower-case hexadecimal. The file is read in pieces, so its size does not matter.
    public static func hash(of url: URL, with algorithm: Algorithm, isCancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        func digest<H: HashFunction>(_ hasher: H) throws -> String {
            var hasher = hasher
            while !isCancelled() {
                let more: Bool = try autoreleasepool {
                    guard let data = try handle.read(upToCount: 1 << 20), !data.isEmpty else { return false }
                    hasher.update(data: data)
                    return true
                }
                if !more { break }
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
        switch algorithm {
        case .md5: return try digest(Insecure.MD5())
        case .sha1: return try digest(Insecure.SHA1())
        case .sha256: return try digest(SHA256())
        case .sha512: return try digest(SHA512())
        }
    }

    /// The files below `items`, as paths relative to the folder the items are in.
    public static func files(of items: [FileItem]) -> [(path: String, url: URL)] {
        var found: [(String, URL)] = []
        func walk(_ url: URL, _ path: String) {
            guard let list = try? DirectoryLister.list(url, showHidden: true) else { return }
            for item in list {
                if item.isDirectory && !item.isSymlink { walk(item.url, path + "/" + item.name) }
                else if !item.isDirectory { found.append((path + "/" + item.name, item.url)) }
            }
        }
        for item in items where !item.isParent {
            if item.isDirectory && !item.isSymlink { walk(item.url, item.name) }
            else if !item.isDirectory { found.append((item.name, item.url)) }
        }
        return found
    }

    /// The text of a checksum file: one line per file, `hash  path`.
    public static func text(_ lines: [Line]) -> String {
        lines.map { $0.hash + "  " + $0.path + "\n" }.joined()
    }

    /// Reads a checksum file. Understands `hash  path`, `hash *path` and the BSD form `SHA256 (path) = hash`.
    public static func parse(_ text: String) -> [Line] {
        var lines: [Line] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if let open = line.range(of: " ("), let close = line.range(of: ") = ", options: .backwards), open.upperBound <= close.lowerBound {
                lines.append(Line(hash: line[close.upperBound...].lowercased(), path: String(line[open.upperBound..<close.lowerBound])))
                continue
            }
            guard let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let hash = line[..<space].lowercased()
            var path = line[space...].drop { $0 == " " || $0 == "\t" }
            if path.hasPrefix("*") { path = path.dropFirst() }
            guard !path.isEmpty, hash.allSatisfy(\.isHexDigit) else { continue }
            lines.append(Line(hash: hash, path: String(path)))
        }
        return lines
    }

    /// Checks every file a checksum file names, relative to the folder of that file.
    public static func verify(_ file: URL, algorithm: Algorithm, progress: (String) -> Void = { _ in },
                              isCancelled: () -> Bool = { false }) throws -> [(line: Line, verdict: Verdict)] {
        let data = try Data(contentsOf: file)
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var results: [(Line, Verdict)] = []
        for line in parse(text) {
            if isCancelled() { break }
            progress(line.path)
            let target = file.deletingLastPathComponent().appendingPathComponent(line.path)
            if let actual = try? hash(of: target, with: algorithm, isCancelled: isCancelled) {
                results.append((line, actual == line.hash ? .ok : .different))
            } else {
                results.append((line, .missing))
            }
        }
        return results
    }
}
