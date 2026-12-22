import AppKit
import McCommanderCore

// ssh starts this program again to ask for a password or to confirm a server it has not seen before.
if ProcessInfo.processInfo.environment["MCCOMMANDER_ASKPASS"] != nil {
    Askpass.run()
}

SFTP.askpass = Bundle.main.executablePath
// FTP asks its questions here: the work runs in the background, the dialog on the main thread.
FTP.askPassword = { host in
    DispatchQueue.main.sync {
        Dialogs.password(title: "Password for \(host.host.spec)",
                         message: host.secure ? "The connection is encrypted. The password is not stored."
                             : "This is plain FTP: the password is sent unencrypted. It is not stored.")
    }
}
FTP.confirmCertificate = { host in
    DispatchQueue.main.sync {
        Dialogs.confirm(title: "The certificate of \(host.host.host) cannot be verified",
                        message: "Many FTP servers use a certificate of their own making. The connection is encrypted, but "
                            + "nothing proves that this is the right server. Go on only if you know the server and trust the network. "
                            + "This is asked again after you disconnect or quit.",
                        okTitle: "Connect Anyway", destructive: true)
    }
}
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
