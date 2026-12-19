import Foundation

/// Renames many files at once from a pattern, a search and replace, and a counter.
public enum MultiRename {
    public enum LetterCase: Int { case unchanged, lower, upper, firstUpper }

    public struct Rule {
        /// Pattern for the name without extension. `[N]` is the old name, `[N2-5]` characters 2 to 5 of it,
        /// `[C]` the counter, `[E]` the old extension, `[Y] [M] [D] [h] [m] [s]` the date and time of the file.
        public var name = "[N]"
        /// Pattern for the extension.
        public var ext = "[E]"
        public var search = ""
        public var replace = ""
        public var regex = false
        public var caseSensitive = false
        public var letterCase = LetterCase.unchanged
        public var counterStart = 1
        public var counterStep = 1
        public var counterDigits = 1
        public init() {}
    }

    public struct Change: Equatable {
        public let url: URL
        public let oldName: String
        public let newName: String
        /// Why this file cannot be renamed. Nil when it can, or when the name stays as it is.
        public var problem: String?
        public var changes: Bool { oldName != newName }
    }

    /// The new name of one file. `index` counts from 0 in the order of the list.
    public static func newName(for name: String, isFolder: Bool = false, modified: Date = Date(), index: Int,
                               rule: Rule) -> String {
        let parts = isFolder ? (base: name, ext: "") : FileItem.split(name)
        let counter = rule.counterStart + index * rule.counterStep
        let digits = String(repeating: "0", count: max(rule.counterDigits - String(abs(counter)).count, 0))
        let number = (counter < 0 ? "-" : "") + digits + String(abs(counter))
        let date = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: modified)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }

        func expand(_ pattern: String) -> String {
            var out = ""
            var rest = Substring(pattern)
            while let open = rest.firstIndex(of: "[") {
                out += rest[..<open]
                guard let close = rest[open...].firstIndex(of: "]") else { rest = rest[open...]; break }
                let token = String(rest[rest.index(after: open)..<close])
                switch token {
                case "N": out += parts.base
                case "E": out += parts.ext
                case "C": out += number
                case "Y": out += String(format: "%04d", date.year ?? 0)
                case "M": out += two(date.month)
                case "D": out += two(date.day)
                case "h": out += two(date.hour)
                case "m": out += two(date.minute)
                case "s": out += two(date.second)
                default:
                    if token.hasPrefix("N"), let range = slice(String(token.dropFirst()), of: parts.base) {
                        out += range
                    } else {
                        out += "[" + token + "]"
                    }
                }
                rest = rest[rest.index(after: close)...]
            }
            return out + rest
        }
        var base = expand(rule.name)
        var ext = expand(rule.ext)
        if isFolder && rule.ext != "[E]" && !ext.isEmpty { base += "." + ext; ext = "" }
        var result = ext.isEmpty || isFolder ? base : base + "." + ext
        if !rule.search.isEmpty {
            var options: String.CompareOptions = rule.caseSensitive ? [] : [.caseInsensitive]
            if rule.regex { options.insert(.regularExpression) }
            result = result.replacingOccurrences(of: rule.search, with: rule.replace, options: options)
        }
        switch rule.letterCase {
        case .unchanged: break
        case .lower: result = result.lowercased()
        case .upper: result = result.uppercased()
        case .firstUpper: result = result.prefix(1).uppercased() + result.dropFirst().lowercased()
        }
        return result
    }

    /// `2-5`, `3-` or `4` as characters of `text`, counted from 1.
    private static func slice(_ spec: String, of text: String) -> String? {
        let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard let first = bounds.first, let from = Int(first), from >= 1, bounds.count <= 2 else { return nil }
        let characters = Array(text)
        var to = from
        if bounds.count == 2 {
            if bounds[1].isEmpty { to = characters.count } else if let end = Int(bounds[1]) { to = end } else { return nil }
        }
        guard from <= characters.count, to >= from else { return "" }
        return String(characters[(from - 1)..<min(to, characters.count)])
    }

    /// Works out every new name and marks the ones that cannot be used.
    public static func plan(_ items: [FileItem], rule: Rule) -> [Change] {
        var changes = items.enumerated().map { index, item in
            Change(url: item.url, oldName: item.name,
                   newName: newName(for: item.name, isFolder: item.isBrowsable, modified: item.modified, index: index, rule: rule))
        }
        var seen: [String: Int] = [:]
        for change in changes { seen[change.newName.lowercased(), default: 0] += 1 }
        let renamedAway = Set(changes.map { $0.oldName.lowercased() })
        for index in changes.indices where changes[index].changes {
            let change = changes[index]
            let key = change.newName.lowercased()
            if change.newName.isEmpty || change.newName == "." || change.newName == ".." {
                changes[index].problem = "The new name is empty."
            } else if change.newName.contains("/") || change.newName.contains("\0") {
                changes[index].problem = "The new name contains a slash."
            } else if seen[key, default: 0] > 1 {
                changes[index].problem = "Another file gets the same name."
            } else if key != change.oldName.lowercased(), !renamedAway.contains(key),
                      FileManager.default.fileExists(atPath: change.url.deletingLastPathComponent().appendingPathComponent(change.newName).path) {
                changes[index].problem = "A file with this name already exists."
            }
        }
        return changes
    }

    /// Renames the files of a plan that has no problems. Every file first gets a temporary name, so names can be
    /// swapped. Returns what was renamed (for undo) and what failed.
    public static func apply(_ changes: [Change]) -> (done: [(from: URL, to: URL)], failures: [(name: String, message: String)]) {
        let work = changes.filter { $0.changes && $0.problem == nil }
        var parked: [(change: Change, temporary: URL)] = []
        var failures: [(name: String, message: String)] = []
        var done: [(from: URL, to: URL)] = []
        for change in work {
            let temporary = change.url.deletingLastPathComponent().appendingPathComponent(".mccommander-rename-\(UUID().uuidString)")
            if Darwin.rename(change.url.path, temporary.path) == 0 {
                parked.append((change, temporary))
            } else {
                failures.append((change.oldName, String(cString: strerror(errno))))
            }
        }
        for (change, temporary) in parked {
            let target = change.url.deletingLastPathComponent().appendingPathComponent(change.newName)
            var st = stat()
            if lstat(target.path, &st) != 0, Darwin.rename(temporary.path, target.path) == 0 {
                done.append((change.url, target))
            } else {
                let reason = lstat(target.path, &st) == 0 ? "A file with the new name exists." : String(cString: strerror(errno))
                _ = Darwin.rename(temporary.path, change.url.path)
                failures.append((change.oldName, reason))
            }
        }
        return (done, failures)
    }

    /// Gives the files their old names back.
    public static func undo(_ done: [(from: URL, to: URL)]) -> [(name: String, message: String)] {
        let changes = done.map { Change(url: $0.to, oldName: $0.to.lastPathComponent, newName: $0.from.lastPathComponent) }
        return apply(changes).failures
    }
}
