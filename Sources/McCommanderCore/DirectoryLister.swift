import Foundation

public enum SortKey: String {
    case name, ext, size, date
}

public struct SortSpec: Equatable {
    public var key: SortKey
    public var ascending: Bool

    public init(key: SortKey = .name, ascending: Bool = true) {
        self.key = key
        self.ascending = ascending
    }
}

public enum DirectoryLister {
    /// Reads one directory. Throws when the directory cannot be read.
    public static func list(_ directory: URL, showHidden: Bool) throws -> [FileItem] {
        let base = directory.path
        let names = try FileManager.default.contentsOfDirectory(atPath: base)
        var items: [FileItem] = []
        items.reserveCapacity(names.count)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        for name in names {
            guard let item = item(atPath: prefix + name, name: name) else { continue }
            if !showHidden && item.isHidden { continue }
            items.append(item)
        }
        return items
    }

    public static func item(atPath path: String, name: String? = nil) -> FileItem? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let isLink = (st.st_mode & S_IFMT) == S_IFLNK
        var isDir = (st.st_mode & S_IFMT) == S_IFDIR
        var size = Int64(st.st_size)
        if isLink {
            var target = stat()
            if stat(path, &target) == 0 {
                isDir = (target.st_mode & S_IFMT) == S_IFDIR
                size = Int64(target.st_size)
            }
        }
        let name = name ?? (path as NSString).lastPathComponent
        let url = URL(fileURLWithPath: path, isDirectory: isDir)
        var isPackage = false
        if isDir, name.contains(".") {
            isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
        }
        let hidden = name.hasPrefix(".") || (st.st_flags & UInt32(UF_HIDDEN)) != 0
        let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)
            + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000)
        return FileItem(url: url, name: name, isDirectory: isDir, isSymlink: isLink, isPackage: isPackage,
                        isHidden: hidden, size: isDir ? 0 : size, modified: modified,
                        mode: UInt16(st.st_mode & 0o7777))
    }

    /// Directories come first. They are ordered by name, or by date when sorting by date.
    public static func sort(_ items: [FileItem], by spec: SortSpec) -> [FileItem] {
        func byName(_ a: FileItem, _ b: FileItem) -> ComparisonResult {
            a.name.localizedStandardCompare(b.name)
        }
        return items.sorted { a, b in
            if a.isBrowsable != b.isBrowsable { return a.isBrowsable }
            var result: ComparisonResult = .orderedSame
            let key: SortKey = a.isBrowsable && spec.key != .date ? .name : spec.key
            switch key {
            case .name:
                result = byName(a, b)
            case .ext:
                result = a.ext.localizedStandardCompare(b.ext)
            case .size:
                result = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .date:
                result = a.modified == b.modified ? .orderedSame
                    : (a.modified < b.modified ? .orderedAscending : .orderedDescending)
            }
            if result == .orderedSame { return byName(a, b) == .orderedAscending }
            return spec.ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }
}
