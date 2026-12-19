import Foundation

/// A file mask such as `*.txt;*.md | *.bak`: names to include, then after `|` names to exclude.
/// Patterns are separated by `;` or spaces and are matched without regard to case.
public struct WildcardMask {
    private let include: [String]
    private let exclude: [String]

    /// - Parameter substringIfPlain: a pattern without `*` or `?` matches any name that contains it
    ///   (used by the search dialog, where `report` means `*report*`).
    public init(_ text: String, substringIfPlain: Bool = false) {
        let parts = text.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        func patterns(_ s: String) -> [String] {
            s.split(whereSeparator: { $0 == ";" || $0 == " " }).map { raw in
                var p = String(raw)
                if p == "*.*" { p = "*" }
                if substringIfPlain && !p.contains("*") && !p.contains("?") { p = "*" + p + "*" }
                return p
            }
        }
        include = patterns(parts.first ?? "")
        exclude = parts.count > 1 ? patterns(parts[1]) : []
    }

    public func matches(_ name: String) -> Bool {
        func hit(_ pattern: String) -> Bool { fnmatch(pattern, name, FNM_CASEFOLD) == 0 }
        if exclude.contains(where: hit) { return false }
        return include.isEmpty ? true : include.contains(where: hit)
    }
}
