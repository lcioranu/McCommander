import Foundation

/// One entry of a directory listing.
public struct FileItem: Hashable {
    public let url: URL
    public let name: String
    /// True for directories and for symbolic links that point to a directory.
    public let isDirectory: Bool
    public let isSymlink: Bool
    /// A directory that the Finder shows as a single file (an .app, for example).
    public let isPackage: Bool
    public let isHidden: Bool
    public let size: Int64
    public let modified: Date
    public let mode: UInt16
    /// The ".." entry that leads to the parent directory.
    public let isParent: Bool

    public init(url: URL, name: String, isDirectory: Bool, isSymlink: Bool = false, isPackage: Bool = false,
                isHidden: Bool = false, size: Int64 = 0, modified: Date = Date(timeIntervalSince1970: 0),
                mode: UInt16 = 0, isParent: Bool = false) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.size = size
        self.modified = modified
        self.mode = mode
        self.isParent = isParent
    }

    public static func parent(of directory: URL) -> FileItem {
        FileItem(url: directory.deletingLastPathComponent(), name: "..", isDirectory: true, isParent: true)
    }

    /// A directory the panel can enter with Enter.
    public var isBrowsable: Bool { isDirectory && !isPackage }

    /// Name without extension. Plain directories keep their full name.
    public var baseName: String { isBrowsable ? name : FileItem.split(name).base }

    /// Extension without the dot. Empty for plain directories.
    public var ext: String { isBrowsable ? "" : FileItem.split(name).ext }

    public static func split(_ name: String) -> (base: String, ext: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ext = name[name.index(after: dot)...]
        if ext.isEmpty { return (name, "") }
        return (String(name[..<dot]), String(ext))
    }

    /// Permissions in the form `drwxr-xr-x`.
    public var attributes: String {
        if isParent { return "" }
        var out = isSymlink ? "l" : (isDirectory ? "d" : "-")
        let letters: [Character] = ["r", "w", "x"]
        for shift in stride(from: 8, through: 0, by: -1) {
            let bit = (mode >> UInt16(shift)) & 1
            out.append(bit == 1 ? letters[(8 - shift) % 3] : "-")
        }
        return out
    }
}
