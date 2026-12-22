import AppKit
import ImageIO
import McCommanderCore
import UniformTypeIdentifiers

/// A column the file list can show after the name.
struct PanelColumn {
    let id: String
    let title: String
    /// What the menu calls it.
    let name: String
    let width: CGFloat
    /// The value is not in the listing; it is read per file, in the background.
    let isExtra: Bool

    static let standard = ["ext", "size", "date", "attr"]

    static let all: [PanelColumn] = [
        PanelColumn(id: "ext", title: "Ext", name: "Extension", width: 52, isExtra: false),
        PanelColumn(id: "size", title: "Size", name: "Size", width: 78, isExtra: false),
        PanelColumn(id: "date", title: "Date", name: "Date Modified", width: 122, isExtra: false),
        PanelColumn(id: "attr", title: "Attr", name: "Permissions (rwx)", width: 84, isExtra: false),
        PanelColumn(id: "mode", title: "Mode", name: "Permissions (Number)", width: 46, isExtra: false),
        PanelColumn(id: "kind", title: "Kind", name: "Kind", width: 120, isExtra: true),
        PanelColumn(id: "created", title: "Created", name: "Date Created", width: 122, isExtra: true),
        PanelColumn(id: "added", title: "Added", name: "Date Added", width: 122, isExtra: true),
        PanelColumn(id: "opened", title: "Opened", name: "Date Last Opened", width: 122, isExtra: true),
        PanelColumn(id: "owner", title: "Owner", name: "Owner", width: 80, isExtra: true),
        PanelColumn(id: "group", title: "Group", name: "Group", width: 70, isExtra: true),
        PanelColumn(id: "tags", title: "Tags", name: "Finder Tags", width: 100, isExtra: true),
        PanelColumn(id: "pixels", title: "Pixels", name: "Picture Size in Pixels", width: 90, isExtra: true),
    ]

    static func find(_ id: String) -> PanelColumn? { all.first { $0.id == id } }

    enum Value {
        case text(String)
        case date(Date)
    }

    /// Reads the values of the extra columns `ids` for one file. Slow on a network drive: call it in the background.
    static func values(_ ids: [String], of item: FileItem) -> [String: Value] {
        var found: [String: Value] = [:]
        if ids.contains("kind") {
            let kind = item.isBrowsable ? UTType.folder.localizedDescription
                : UTType(filenameExtension: item.ext)?.localizedDescription
            found["kind"] = .text(kind ?? (item.ext.isEmpty ? "document" : item.ext.uppercased() + " file"))
        }
        // The rest is known only for files on a disk; this is nil inside an archive or on a server.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: item.url.path) else { return found }
        let keys: [String: URLResourceKey] = ["added": .addedToDirectoryDateKey, "opened": .contentAccessDateKey, "tags": .tagNamesKey]
        let values = try? item.url.resourceValues(forKeys: Set(ids.compactMap { keys[$0] }))
        for id in ids {
            switch id {
            case "created": found[id] = (attributes[.creationDate] as? Date).map(Value.date)
            case "added": found[id] = (values?.addedToDirectoryDate).map(Value.date)
            case "opened": found[id] = (values?.contentAccessDate).map(Value.date)
            case "owner": found[id] = (attributes[.ownerAccountName] as? String).map(Value.text)
            case "group": found[id] = (attributes[.groupOwnerAccountName] as? String).map(Value.text)
            case "tags": found[id] = (values?.tagNames).map { .text($0.joined(separator: ", ")) }
            case "pixels": found[id] = pixels(item).map(Value.text)
            default: break
            }
        }
        return found
    }

    private static func pixels(_ item: FileItem) -> String? {
        guard !item.isDirectory, UTType(filenameExtension: item.ext)?.conforms(to: .image) == true,
              CloudFolder.isOnThisMac(item.url),
              let source = CGImageSourceCreateWithURL(item.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // Orientations 5 to 8 lie on their side: the picture is shown turned.
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return turned ? "\(height) × \(width)" : "\(width) × \(height)"
    }
}
