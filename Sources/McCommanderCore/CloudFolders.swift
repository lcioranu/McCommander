import Foundation

/// A cloud account that its own app (Google Drive, OneDrive, Dropbox, iCloud) shows as a folder on this Mac.
///
/// These are not mounted disks, so they are missing from the list of volumes. macOS keeps them in
/// `~/Library/CloudStorage`, one folder per account, named `<Service>-<account>`.
public struct CloudFolder: Equatable {
    public let name: String
    public let url: URL

    /// The cloud folders below `home`, iCloud Drive first, then the others by name.
    public static func all(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [CloudFolder] {
        let fm = FileManager.default
        var found: [CloudFolder] = []
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if isFolder(iCloud) { found.append(CloudFolder(name: "iCloud Drive", url: iCloud)) }

        let storage = home.appendingPathComponent("Library/CloudStorage")
        let folders = ((try? fm.contentsOfDirectory(atPath: storage.path)) ?? [])
            .filter { !$0.hasPrefix(".") && isFolder(storage.appendingPathComponent($0)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let services = folders.map(service)
        for (folder, service) in zip(folders, services) {
            // The account is shown only when the same service is there more than once.
            let account = folder.split(separator: "-", maxSplits: 1).dropFirst().first.map(String.init)
            let several = services.filter { $0 == service }.count > 1
            let name = several && account != nil ? "\(service) (\(account!))" : service
            found.append(CloudFolder(name: name, url: storage.appendingPathComponent(folder)))
        }
        return found
    }

    /// "GoogleDrive-me@example.com" -> "Google Drive"
    static func service(_ folder: String) -> String {
        let raw = String(folder.split(separator: "-", maxSplits: 1).first ?? Substring(folder))
        let known = ["GoogleDrive": "Google Drive", "OneDrive": "OneDrive", "Dropbox": "Dropbox", "Box": "Box",
                     "pCloud": "pCloud", "ProtonDrive": "Proton Drive", "SynologyDrive": "Synology Drive"]
        return known[raw] ?? raw
    }

    /// False for a file whose contents are only in the cloud: reading it would download it. Also false when there
    /// is no such file.
    public static func isOnThisMac(_ file: URL) -> Bool {
        var st = stat()
        let dataless: UInt32 = 0x4000_0000   // SF_DATALESS
        return stat(file.path, &st) == 0 && st.st_flags & dataless == 0
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
