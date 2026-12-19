import AppKit
import McCommanderCore

// ssh starts this program again to ask for a password or to confirm a server it has not seen before.
if ProcessInfo.processInfo.environment["MCCOMMANDER_ASKPASS"] != nil {
    Askpass.run()
}

SFTP.askpass = Bundle.main.executablePath
// Development aid: extra ssh arguments, separated by spaces, for a test server.
if let extra = ProcessInfo.processInfo.environment["MCCOMMANDER_SSH_OPTIONS"] {
    SFTP.extraOptions = extra.split(separator: " ").map(String.init)
}
// After "Restart as Administrator" the panels open in the folders they showed before.
for side in ["left", "right"] {
    if let path = ProcessInfo.processInfo.environment["MCCOMMANDER_START_" + side.uppercased()] {
        UserDefaults.standard.set([path], forKey: "tabs.\(side)")
        UserDefaults.standard.set(0, forKey: "tabIndex.\(side)")
    }
}
// Plugins come with the app, and the user can add more in Application Support.
var pluginFolders: [URL] = []
if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Plugins", isDirectory: true) { pluginFolders.append(bundled) }
if let extra = ProcessInfo.processInfo.environment["MCCOMMANDER_PLUGINS"] {
    pluginFolders.append(URL(fileURLWithPath: extra, isDirectory: true))
}
pluginFolders.append(Settings.userPluginsFolder)
PluginManager.folders = pluginFolders

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
