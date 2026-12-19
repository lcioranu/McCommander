import Foundation

/// A text file as lines, remembering how its lines ended so it can be written back the same way.
public struct TextLines: Equatable {
    public var lines: [String]
    public var usesCRLF: Bool
    public var endsWithNewline: Bool

    public init(_ text: String) {
        usesCRLF = text.contains("\r\n")
        var parts = text.components(separatedBy: "\n")
        endsWithNewline = parts.count > 1 && parts.last == ""
        if endsWithNewline { parts.removeLast() }
        if text.isEmpty { parts = [] }
        lines = parts.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    }

    public var text: String {
        let separator = usesCRLF ? "\r\n" : "\n"
        return lines.joined(separator: separator) + (endsWithNewline && !lines.isEmpty ? separator : "")
    }
}

public struct DiffRow: Equatable {
    public enum Kind { case same, changed, leftOnly, rightOnly }
    public let kind: Kind
    /// Index of the line on each side, nil where that side has no line.
    public let left: Int?
    public let right: Int?
}

/// A run of rows that differ, with the lines it covers on each side. Either range can be empty.
public struct DiffBlock: Equatable {
    public let rows: Range<Int>
    public let left: Range<Int>
    public let right: Range<Int>
}

public struct DiffResult {
    public let rows: [DiffRow]
    public let blocks: [DiffBlock]
}

public enum TextDiff {
    public struct Options {
        public var ignoreWhitespace = false
        public var ignoreCase = false
        public init(ignoreWhitespace: Bool = false, ignoreCase: Bool = false) {
            self.ignoreWhitespace = ignoreWhitespace
            self.ignoreCase = ignoreCase
        }
    }

    /// Above this many lines in the part that differs, that part is shown as one block instead of being aligned.
    static let alignLimit = 60_000

    public static func compare(left: [String], right: [String], options: Options = Options()) -> DiffResult {
        // Lines become numbers, so the comparison works on integers.
        var ids: [String: Int] = [:]
        func id(_ line: String) -> Int {
            var key = line
            if options.ignoreWhitespace {
                key = key.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            }
            if options.ignoreCase { key = key.lowercased() }
            if let known = ids[key] { return known }
            ids[key] = ids.count
            return ids.count - 1
        }
        let a = left.map(id), b = right.map(id)

        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix && suffix < b.count - prefix
            && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let aMid = Array(a[prefix..<(a.count - suffix)]), bMid = Array(b[prefix..<(b.count - suffix)])

        var removed = Set<Int>(), inserted = Set<Int>()
        if aMid.count + bMid.count > alignLimit {
            removed = Set(aMid.indices)
            inserted = Set(bMid.indices)
        } else {
            for change in bMid.difference(from: aMid) {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): inserted.insert(offset)
                }
            }
        }

        var rows: [DiffRow] = []
        var blocks: [DiffBlock] = []
        rows.reserveCapacity(max(a.count, b.count))
        for index in 0..<prefix { rows.append(DiffRow(kind: .same, left: index, right: index)) }
        var i = 0, j = 0
        while i < aMid.count || j < bMid.count {
            let startI = i, startJ = j
            while i < aMid.count && removed.contains(i) { i += 1 }
            while j < bMid.count && inserted.contains(j) { j += 1 }
            let leftCount = i - startI, rightCount = j - startJ
            if leftCount == 0 && rightCount == 0 {
                rows.append(DiffRow(kind: .same, left: prefix + i, right: prefix + j))
                i += 1
                j += 1
                continue
            }
            let firstRow = rows.count
            for offset in 0..<max(leftCount, rightCount) {
                let l = offset < leftCount ? prefix + startI + offset : nil
                let r = offset < rightCount ? prefix + startJ + offset : nil
                rows.append(DiffRow(kind: l == nil ? .rightOnly : (r == nil ? .leftOnly : .changed), left: l, right: r))
            }
            blocks.append(DiffBlock(rows: firstRow..<rows.count, left: (prefix + startI)..<(prefix + i),
                                    right: (prefix + startJ)..<(prefix + j)))
        }
        for offset in 0..<suffix {
            rows.append(DiffRow(kind: .same, left: a.count - suffix + offset, right: b.count - suffix + offset))
        }
        return DiffResult(rows: rows, blocks: blocks)
    }
}

public enum FileCompare {
    /// The position of the first byte that differs, or nil when the two files hold the same bytes.
    /// When one file is the start of the other, the position is the length of the shorter one.
    public static func firstDifference(_ a: URL, _ b: URL, isCancelled: () -> Bool = { false }) throws -> Int64? {
        let first = try FileHandle(forReadingFrom: a), second = try FileHandle(forReadingFrom: b)
        defer {
            try? first.close()
            try? second.close()
        }
        var position: Int64 = 0
        let chunk = 1 << 20
        while !isCancelled() {
            let x = try first.read(upToCount: chunk) ?? Data(), y = try second.read(upToCount: chunk) ?? Data()
            if x.isEmpty && y.isEmpty { return nil }
            if x != y {
                let shared = min(x.count, y.count)
                let offset = x.withUnsafeBytes { xb in
                    y.withUnsafeBytes { yb in (0..<shared).first { xb[$0] != yb[$0] } }
                }
                return position + Int64(offset ?? shared)
            }
            position += Int64(x.count)
        }
        return position
    }

    public static func sameContent(_ a: URL, _ b: URL) -> Bool {
        (try? firstDifference(a, b)) == .some(nil)
    }
}
