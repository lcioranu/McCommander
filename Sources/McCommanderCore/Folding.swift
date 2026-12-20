import Foundation

/// A part of a text that can be collapsed: the line `start` stays, the lines after it up to and including
/// `end` are hidden. Lines are counted from 0.
public struct FoldRegion: Equatable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// Finds what can be collapsed in a text, from its indentation: a line followed by lines that are indented
/// more. That covers a YAML node, a JSON object, a function, a class and an `if` block alike, in any language
/// whose files are indented the usual way. A closing `}` or `]` has the indentation of the line that opened
/// the block, so it stays visible.
public enum Folding {
    /// `dashItemsNest` is for YAML, where the items of a list are often written at the indentation of their key:
    /// they then belong to that key, and the lines of one item belong to the item.
    public static func regions(lines: [String], tabWidth: Int = 4, dashItemsNest: Bool = false) -> [FoldRegion] {
        var regions: [FoldRegion] = []
        var open: [(line: Int, indent: Int)] = []
        var lastWithText = -1

        func close(downTo indent: Int) {
            while let top = open.last, top.indent >= indent {
                open.removeLast()
                if lastWithText > top.line { regions.append(FoldRegion(start: top.line, end: lastWithText)) }
            }
        }

        for (index, line) in lines.enumerated() {
            guard let indent = indentation(of: line, tabWidth: tabWidth, dashItemsNest: dashItemsNest) else { continue }
            close(downTo: indent)
            open.append((index, indent))
            lastWithText = index
        }
        close(downTo: 0)
        return regions.sorted { $0.start < $1.start }
    }

    /// The indentation of a line in half columns, or nil for a line without text.
    private static func indentation(of line: String, tabWidth: Int, dashItemsNest: Bool) -> Int? {
        var columns = 0
        for character in line.unicodeScalars {
            switch character {
            case " ": columns += 1
            case "\t": columns += tabWidth - columns % tabWidth
            case "\r", "\n": return nil
            default:
                let dash = dashItemsNest && character == "-"
                return columns * 2 + (dash ? 1 : 0)
            }
        }
        return nil
    }
}
