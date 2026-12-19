import Foundation

/// A file of any size, read through memory mapping: only the part on screen is loaded.
public final class LargeFile {
    public let url: URL
    public let data: Data
    public var size: Int { data.count }

    /// The offset of every 32nd line start, so a file with very many lines needs little memory.
    private var marks: [Int] = [0]
    private static let stride = 32
    public private(set) var lineCount = 1
    public private(set) var indexed = false

    public init(url: URL) throws {
        self.url = url
        data = try Data(contentsOf: url, options: .alwaysMapped)
    }

    /// Finds the line starts. `progress` gets the part done, 0 to 1. Call once, off the main thread.
    public func indexLines(progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }) {
        var found: [Int] = [0]
        var count = 1
        let total = data.count
        let chunk = 8 << 20
        var offset = 0
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            while offset < total && !isCancelled() {
                let end = min(offset + chunk, total)
                var position = offset
                while position < end, let hit = memchr(base + position, 10, end - position) {
                    position = base.distance(to: UnsafeRawPointer(hit)) + 1
                    if position < total {
                        if count % Self.stride == 0 { found.append(position) }
                        count += 1
                    }
                }
                offset = end
                progress(Double(offset) / Double(max(total, 1)))
            }
        }
        marks = found
        lineCount = count
        indexed = true
    }

    /// Where line `index` (from 0) starts.
    public func offset(ofLine index: Int) -> Int {
        guard index > 0 else { return 0 }
        let mark = min(index / Self.stride, marks.count - 1)
        var position = marks[mark]
        var remaining = index - mark * Self.stride
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            while remaining > 0, position < data.count, let hit = memchr(base + position, 10, data.count - position) {
                position = base.distance(to: UnsafeRawPointer(hit)) + 1
                remaining -= 1
            }
        }
        return min(position, data.count)
    }

    /// The line that holds the byte at `offset`.
    public func line(containing offset: Int) -> Int {
        var low = 0, high = marks.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if marks[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        var line = low * Self.stride
        var position = marks[low]
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            while position < offset, let hit = memchr(base + position, 10, offset - position) {
                position = base.distance(to: UnsafeRawPointer(hit)) + 1
                line += 1
            }
        }
        return min(line, lineCount - 1)
    }

    /// The text of line `index`, without its line end. A very long line is cut at `limit` bytes.
    public func line(_ index: Int, limit: Int = 4000) -> String {
        let start = offset(ofLine: index)
        guard start < data.count else { return "" }
        var end = data.count
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            let span = min(data.count - start, limit)
            if let hit = memchr(base + start, 10, span) { end = base.distance(to: UnsafeRawPointer(hit)) } else { end = start + span }
        }
        var slice = data.subdata(in: start..<end)
        if slice.last == 13 { slice.removeLast() }
        return String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
    }

    public var hexRowCount: Int { max((data.count + 15) / 16, 1) }

    /// One row of a hex dump: offset, 16 bytes, and the same bytes as text.
    public func hexRow(_ row: Int) -> String {
        let start = row * 16
        guard start < data.count else { return String(format: "%010X", start) }
        let bytes = [UInt8](data.subdata(in: start..<min(start + 16, data.count)))
        var hex = ""
        for index in 0..<16 {
            hex += index < bytes.count ? String(format: "%02X ", bytes[index]) : "   "
            if index == 7 { hex += " " }
        }
        let text = String(bytes.map { $0 >= 32 && $0 < 127 ? Character(UnicodeScalar($0)) : "." })
        return String(format: "%010X  ", start) + hex + " " + text
    }

    /// The offset of the next place where `needle` occurs at or after `from`.
    public func find(_ needle: [UInt8], from: Int, caseSensitive: Bool, isCancelled: () -> Bool = { false }) -> Int? {
        guard !needle.isEmpty, from < data.count else { return nil }
        let lowered = caseSensitive ? needle : needle.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
        return data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Int? in
            let bytes = buffer.bindMemory(to: UInt8.self)
            let last = bytes.count - lowered.count
            var position = from
            let first = lowered[0]
            while position <= last {
                if position & 0xFFFFF == 0, isCancelled() { return nil }
                var byte = bytes[position]
                if !caseSensitive, byte >= 65, byte <= 90 { byte += 32 }
                if byte == first {
                    var matched = 1
                    while matched < lowered.count {
                        var other = bytes[position + matched]
                        if !caseSensitive, other >= 65, other <= 90 { other += 32 }
                        if other != lowered[matched] { break }
                        matched += 1
                    }
                    if matched == lowered.count { return position }
                }
                position += 1
            }
            return nil
        }
    }
}
