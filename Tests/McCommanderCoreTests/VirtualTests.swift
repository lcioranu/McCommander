import XCTest
@testable import McCommanderCore

final class VirtualTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("mcc-virtual-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    @discardableResult
    private func write(_ relative: String, _ text: String = "x") throws -> URL {
        let url = root.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    // MARK: Listing lines

    func testListingParser() {
        let now = ISO8601DateFormatter().date(from: "2026-12-19T12:00:00Z")!
        let text = """
            drwxr-xr-x  0 501    0           0 Dec 19 14:01 dir one/
            -rw-r--r--  0 501    0           6 Dec 19 14:01 dir one/a file.txt
            lrwxr-xr-x  0 501    0           0 Jan  2  2023 link -> top.md
            -rwxr-x---    ? me wheel         105 Dec 25 09:30 later.sh
            total 12
            """
        let lines = ListingParser.parse(text, now: now)
        XCTAssertEqual(lines.map(\.name), ["dir one/", "dir one/a file.txt", "link", "later.sh"])
        XCTAssertEqual(lines[1].size, 6)
        XCTAssertEqual(lines[1].mode, 0o644)
        XCTAssertEqual(lines[3].mode, 0o750)
        XCTAssertEqual(lines[2].type, "l")
        let calendar = Calendar.current
        XCTAssertEqual(calendar.component(.year, from: lines[2].modified), 2023)
        XCTAssertEqual(calendar.component(.year, from: lines[0].modified), 2026)
        // 25 December has not come yet on 19 December, so that file is from the year before.
        XCTAssertEqual(calendar.component(.year, from: lines[3].modified), 2025)
    }

    // MARK: Archives

    private func makeTree() throws {
        try write("src/top.md", "top")
        try write("src/dir one/a file.txt", "hello")
        try write("src/dir one/sub/b[1].txt", "deep")
        try write("src/.hidden", "h")
    }

    private func checkArchive(_ archive: URL) throws {
        XCTAssertEqual(Location.resolve(directory: archive), .archive(file: archive, inner: ""))
        let inside = archive.appendingPathComponent("dir one/sub")
        XCTAssertEqual(Location.resolve(directory: inside), .archive(file: archive, inner: "dir one/sub"))

        let top = try VirtualLister.list(archive, showHidden: false)
        XCTAssertEqual(Set(top.map(\.name)), ["top.md", "dir one"])
        XCTAssertEqual(try VirtualLister.list(archive, showHidden: true).count, 3)
        XCTAssertEqual(top.first { $0.name == "top.md" }?.size, 3)
        XCTAssertEqual(top.first { $0.name == "dir one" }?.isDirectory, true)
        let deep = try VirtualLister.list(inside, showHidden: false)
        XCTAssertEqual(deep.map(\.name), ["b[1].txt"])
        XCTAssertEqual(deep[0].url.path, inside.path + "/b[1].txt")
        XCTAssertThrowsError(try VirtualLister.list(archive.appendingPathComponent("nothing"), showHidden: false))

        let index = try ArchiveIndex.load(archive)
        XCTAssertEqual(index.measure(["dir one"]).files, 2)
        let stage = root.appendingPathComponent("stage-\(archive.lastPathComponent)")
        let one = try index.extract(["dir one/sub/b[1].txt"], from: archive, to: stage)
        XCTAssertEqual(read(one[0]), "deep")
        XCTAssertFalse(fm.fileExists(atPath: stage.appendingPathComponent("top.md").path))
        let folder = try index.extract(["dir one"], from: archive, to: stage.appendingPathComponent("all"))
        XCTAssertEqual(read(folder[0].appendingPathComponent("a file.txt")), "hello")
        XCTAssertEqual(read(folder[0].appendingPathComponent("sub/b[1].txt")), "deep")
    }

    func testZipAsFolder() throws {
        try makeTree()
        let archive = root.appendingPathComponent("t.zip")
        try Archiver.pack(names: ["top.md", "dir one", ".hidden"], in: root.appendingPathComponent("src"), to: archive)
        try checkArchive(archive)
    }

    func testTarWithDotPrefixAsFolder() throws {
        try makeTree()
        let archive = root.appendingPathComponent("t.tar.gz")
        try Shell.run("/usr/bin/tar", ["-czf", archive.path, "."], in: root.appendingPathComponent("src"))
        try checkArchive(archive)
    }

    func testFolderNamedLikeAnArchiveIsAFolder() throws {
        try write("real.zip/file.txt")
        let folder = root.appendingPathComponent("real.zip")
        XCTAssertEqual(Location.resolve(directory: folder), .local(folder))
        XCTAssertEqual(try VirtualLister.list(folder, showHidden: false).map(\.name), ["file.txt"])
    }

    // MARK: Compare and merge

    func testTextLinesRoundTrip() {
        for text in ["", "a", "a\n", "a\nb", "a\r\nb\r\n", "\n", "a\n\nb\n"] {
            XCTAssertEqual(TextLines(text).text, text, "round trip of \(text.debugDescription)")
        }
        XCTAssertEqual(TextLines("a\r\nb\r\n").lines, ["a", "b"])
    }

    func testDiffRowsAndBlocks() {
        let left = ["one", "two", "three", "four", "five"]
        let right = ["one", "2", "three", "five", "six"]
        let result = TextDiff.compare(left: left, right: right)
        XCTAssertEqual(result.rows.map(\.kind), [.same, .changed, .same, .leftOnly, .same, .rightOnly])
        XCTAssertEqual(result.blocks.count, 3)
        XCTAssertEqual(result.blocks[1].left, 3..<4)
        XCTAssertEqual(result.blocks[1].right, 3..<3)
        XCTAssertEqual(result.blocks[2].left, 5..<5)
        XCTAssertEqual(result.blocks[2].right, 4..<5)
        XCTAssertTrue(TextDiff.compare(left: left, right: left).blocks.isEmpty)
        XCTAssertEqual(TextDiff.compare(left: [], right: ["a"]).rows.map(\.kind), [.rightOnly])
    }

    func testMergingEveryBlockMakesTheSidesEqual() {
        let left = ["a", "b", "c", "d", "e", "f"]
        var right = ["a", "x", "c", "e", "f", "g", "h"]
        // Take every block from the left, last block first so earlier line numbers stay valid.
        for block in TextDiff.compare(left: left, right: right).blocks.reversed() {
            right.replaceSubrange(block.right, with: left[block.left])
        }
        XCTAssertEqual(right, left)
    }

    func testDiffOptions() {
        let left = ["Hello   World", "x"], right = ["hello world", "x"]
        XCTAssertEqual(TextDiff.compare(left: left, right: right).blocks.count, 1)
        let relaxed = TextDiff.Options(ignoreWhitespace: true, ignoreCase: true)
        XCTAssertTrue(TextDiff.compare(left: left, right: right, options: relaxed).blocks.isEmpty)
    }

    func testFirstDifference() throws {
        let a = try write("a.bin", "0123456789"), b = try write("b.bin", "01234x6789")
        let c = try write("c.bin", "01234"), d = try write("d.bin", "0123456789")
        XCTAssertEqual(try FileCompare.firstDifference(a, b), 5)
        XCTAssertEqual(try FileCompare.firstDifference(a, c), 5)
        XCTAssertNil(try FileCompare.firstDifference(a, d))
        XCTAssertTrue(FileCompare.sameContent(a, d))
    }

    // MARK: Folder synchronisation

    private func setDate(_ url: URL, _ seconds: TimeInterval) throws {
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    func testSyncCompareAndApply() throws {
        let base: TimeInterval = 1_700_000_000
        try setDate(write("L/same.txt", "same"), base)
        try setDate(write("R/same.txt", "same"), base)
        try setDate(write("L/newer-left.txt", "new"), base + 100)
        try setDate(write("R/newer-left.txt", "old"), base)
        try setDate(write("L/sub/newer-right.txt", "old"), base)
        try setDate(write("R/sub/newer-right.txt", "newer"), base + 100)
        try write("L/sub/deep/only-left.txt", "l")
        try write("R/only-right.txt", "r")
        try setDate(write("L/differs.txt", "aaaa"), base)
        try setDate(write("R/differs.txt", "bbbbbb"), base)
        let left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R")

        var entries = FolderSync.compare(left: left, right: right)
        let states = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.state) })
        XCTAssertEqual(states["same.txt"], .equal)
        XCTAssertEqual(states["newer-left.txt"], .leftNewer)
        XCTAssertEqual(states["sub/newer-right.txt"], .rightNewer)
        XCTAssertEqual(states["sub/deep/only-left.txt"], .leftOnly)
        XCTAssertEqual(states["only-right.txt"], .rightOnly)
        XCTAssertEqual(states["differs.txt"], .different)
        XCTAssertEqual(entries.first { $0.path == "differs.txt" }?.action, SyncEntry.Action.none)

        XCTAssertEqual(FolderSync.compare(left: left, right: right, options: .init(subfolders: false)).count, 4)
        let oneWay = FolderSync.withActions(entries, direction: .toRight)
        XCTAssertEqual(oneWay.first { $0.path == "only-right.txt" }?.action, SyncEntry.Action.none)
        XCTAssertEqual(oneWay.first { $0.path == "sub/newer-right.txt" }?.action, .copyToRight)

        entries = FolderSync.withActions(entries, direction: .both)
        XCTAssertTrue(FolderSync.apply(entries, left: left, right: right).isEmpty)
        XCTAssertEqual(read(right.appendingPathComponent("newer-left.txt")), "new")
        XCTAssertEqual(read(left.appendingPathComponent("sub/newer-right.txt")), "newer")
        XCTAssertEqual(read(right.appendingPathComponent("sub/deep/only-left.txt")), "l")
        XCTAssertEqual(read(left.appendingPathComponent("only-right.txt")), "r")
        XCTAssertEqual(read(left.appendingPathComponent("differs.txt")), "aaaa")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: right.path).filter { $0.hasPrefix(".mccommander") }, [])

        let after = FolderSync.compare(left: left, right: right)
        XCTAssertEqual(after.filter { $0.state != .equal }.map(\.path), ["differs.txt"])
    }

    func testSyncByContentIgnoresDates() throws {
        try setDate(write("L/a.txt", "same"), 1_700_000_000)
        try setDate(write("R/a.txt", "same"), 1_700_009_000)
        let left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R")
        XCTAssertEqual(FolderSync.compare(left: left, right: right).first?.state, .rightNewer)
        XCTAssertEqual(FolderSync.compare(left: left, right: right, options: .init(byContent: true)).first?.state, .equal)
    }

    // MARK: Plugins

    /// A plugin that shows the folder `store` next to it.
    private func makePlugin() throws -> Plugin {
        let folder = root.appendingPathComponent("plugins/demo")
        try fm.createDirectory(at: folder.appendingPathComponent("store/docs"), withIntermediateDirectories: true)
        try "hello".write(to: folder.appendingPathComponent("store/docs/a.txt"), atomically: true, encoding: .utf8)
        let script = """
            #!/bin/sh
            store="$(dirname "$0")/store"
            case "$1" in
            list)
                [ -d "$store$2" ] || { echo "No such folder: $2" >&2; exit 1; }
                printf '['; first=1
                for f in "$store$2"/*; do
                    [ -e "$f" ] || continue
                    [ $first = 1 ] || printf ','; first=0
                    if [ -d "$f" ]; then printf '{"name":"%s","dir":true}' "$(basename "$f")"
                    else printf '{"name":"%s","size":%s,"modified":1700000000}' "$(basename "$f")" "$(stat -f %z "$f")"; fi
                done
                printf ']' ;;
            get) cp "$store$2" "$3" ;;
            put) cp "$2" "$store$3" ;;
            mkdir) mkdir "$store$2" ;;
            delete) rm "$store$2" ;;
            rmdir) rm -r "$store$2" ;;
            rename) mv "$store$2" "$store$3" ;;
            *) echo "unknown request" >&2; exit 1 ;;
            esac
            """
        try script.write(to: folder.appendingPathComponent("demo.sh"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("demo.sh").path)
        let manifest = #"{"name": "Demo", "command": "demo.sh", "can": ["get", "put", "mkdir", "delete", "rename"]}"#
        try manifest.write(to: folder.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
        PluginManager.folders = [root.appendingPathComponent("plugins")]
        return try XCTUnwrap(PluginManager.find("demo"))
    }

    func testPluginAsFolder() throws {
        let plugin = try makePlugin()
        defer { PluginManager.folders = [] }
        XCTAssertEqual(PluginManager.all().map(\.name), ["Demo"])
        XCTAssertNil(PluginManager.find("missing"))
        XCTAssertNil(PluginManager.find("../demo"))
        let store = RemoteStore.plugin(plugin)
        XCTAssertEqual(plugin.url("/docs").path, "/plugin:/demo/docs")
        XCTAssertEqual(Location.resolve(directory: plugin.url("/docs")), .remote(store, path: "/docs"))
        XCTAssertEqual(Location.resolve(directory: plugin.url("/")), .remote(store, path: "/"))

        let top = try VirtualLister.list(plugin.url("/"), showHidden: false)
        XCTAssertEqual(top.map(\.name), ["docs"])
        XCTAssertTrue(top[0].isDirectory)
        let docs = try VirtualLister.list(plugin.url("/docs"), showHidden: false)
        XCTAssertEqual(docs.map(\.name), ["a.txt"])
        XCTAssertEqual(docs[0].size, 5)
        XCTAssertEqual(docs[0].modified, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(docs[0].url.path, "/plugin:/demo/docs/a.txt")
        XCTAssertThrowsError(try store.list("/nothing", showHidden: false)) { error in
            XCTAssertEqual(error.localizedDescription, "No such folder: /nothing")
        }

        // A folder comes down with what is in it, and goes up the same way.
        let got = try store.download([("/docs", true)], to: root.appendingPathComponent("down"))
        XCTAssertEqual(read(got[0].appendingPathComponent("a.txt")), "hello")
        try write("up/new/deep/b.txt", "bee")
        try store.upload([root.appendingPathComponent("up/new")], to: "/docs")
        let stored = root.appendingPathComponent("plugins/demo/store")
        XCTAssertEqual(read(stored.appendingPathComponent("docs/new/deep/b.txt")), "bee")
        try store.rename("/docs/a.txt", to: "/docs/c.txt")
        try store.delete([("/docs/c.txt", false), ("/docs/new", true)])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: stored.appendingPathComponent("docs").path), [])
    }

    func testPluginWithoutAnAbilityRefuses() throws {
        let plugin = try makePlugin()
        defer { PluginManager.folders = [] }
        let limited = Plugin(id: plugin.id, name: plugin.name, summary: "", executable: plugin.executable,
                             abilities: ["get"], setup: nil, connections: [], settings: nil, settingsTemplate: "")
        XCTAssertThrowsError(try RemoteStore.plugin(limited).delete([("/docs/a.txt", false)]))
        XCTAssertThrowsError(try RemoteStore.plugin(limited).makeFolder("/x"))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("plugins/demo/store/docs/a.txt").path))
    }

    // MARK: SFTP

    func testRemoteHostSpec() {
        let host = RemoteHost(spec: "me@example.com:2222")
        XCTAssertEqual(host?.user, "me")
        XCTAssertEqual(host?.host, "example.com")
        XCTAssertEqual(host?.port, 2222)
        XCTAssertEqual(host?.target, "me@example.com")
        XCTAssertEqual(host?.url("/var/www").path, "/sftp:/me@example.com:2222/var/www")
        XCTAssertEqual(RemoteHost(spec: "server")?.url("/").path, "/sftp:/server")
        XCTAssertNil(RemoteHost(spec: "-oProxyCommand=x"))
        XCTAssertNil(RemoteHost(spec: "host name"))
        XCTAssertNil(RemoteHost(spec: "host:port"))
        XCTAssertEqual(Location.resolve(directory: URL(fileURLWithPath: "/sftp:/me@example.com:2222/var/www")),
                       .remote(.sftp(host!), path: "/var/www"))
        XCTAssertEqual(Location.resolve(directory: URL(fileURLWithPath: "/sftp:/server")),
                       .remote(.sftp(RemoteHost(spec: "server")!), path: "/"))
        XCTAssertEqual(SFTP.quote(#"a "b" \c"#), #""a \"b\" \\c""#)
    }

    /// Needs a server: MCC_SFTP_HOST=127.0.0.1:2299 MCC_SFTP_KEY=/path/to/key swift test
    func testSFTPAgainstAServer() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let spec = environment["MCC_SFTP_HOST"], let key = environment["MCC_SFTP_KEY"],
              let host = RemoteHost(spec: spec) else { throw XCTSkip("No test server given.") }
        SFTP.extraOptions = ["-i", key, "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=no",
                             "-o", "UserKnownHostsFile=/dev/null"]
        defer {
            SFTP.disconnect(host)
            SFTP.extraOptions = []
        }
        // The server is this machine, so "remote" paths are folders of this test.
        let remote = root.appendingPathComponent("remote dir").path
        try fm.createDirectory(atPath: remote, withIntermediateDirectories: true)
        XCTAssertFalse(try SFTP.home(host).isEmpty)
        XCTAssertTrue(SFTP.isConnected(host))

        try write("up/one.txt", "one")
        try write("up/folder/two \"q\".txt", "two")
        try SFTP.upload(host, [root.appendingPathComponent("up/one.txt"), root.appendingPathComponent("up/folder")],
                        to: remote)
        try SFTP.makeFolder(host, remote + "/made")
        var names = try SFTP.list(host, remote, showHidden: true)
        XCTAssertEqual(Set(names.map(\.name)), ["one.txt", "folder", "made"])
        XCTAssertEqual(names.first { $0.name == "one.txt" }?.size, 3)
        XCTAssertEqual(names.first { $0.name == "folder" }?.isDirectory, true)
        XCTAssertEqual(names.first { $0.name == "one.txt" }?.url.path, host.url(remote).path + "/one.txt")
        XCTAssertEqual(try VirtualLister.list(host.url(remote + "/folder"), showHidden: false).map(\.name), ["two \"q\".txt"])
        XCTAssertThrowsError(try SFTP.list(host, remote + "/one.txt", showHidden: true))

        try SFTP.rename(host, remote + "/one.txt", to: remote + "/renamed.txt")
        let got = try SFTP.download(host, [remote + "/renamed.txt", remote + "/folder"],
                                    to: root.appendingPathComponent("down"))
        XCTAssertEqual(read(got[0]), "one")
        XCTAssertEqual(read(got[1].appendingPathComponent("two \"q\".txt")), "two")
        try SFTP.upload(host, root.appendingPathComponent("up/one.txt"), as: remote + "/made/again.txt")
        XCTAssertEqual(read(URL(fileURLWithPath: remote + "/made/again.txt")), "one")

        try SFTP.delete(host, [(remote + "/folder", true), (remote + "/renamed.txt", false), (remote + "/made", true)])
        names = try SFTP.list(host, remote, showHidden: true)
        XCTAssertTrue(names.isEmpty)
    }

    func testCloudFolders() throws {
        try write("Library/CloudStorage/GoogleDrive-a@example.com/My Drive/x.txt")
        try write("Library/CloudStorage/GoogleDrive-b@example.com/My Drive/x.txt")
        try write("Library/CloudStorage/OneDrive-Personal/x.txt")
        try write("Library/CloudStorage/.hidden/x.txt")
        try write("Library/Mobile Documents/com~apple~CloudDocs/x.txt")
        let found = CloudFolder.all(home: root)
        XCTAssertEqual(found.map(\.name), ["iCloud Drive", "Google Drive (a@example.com)",
                                           "Google Drive (b@example.com)", "OneDrive"])
        XCTAssertEqual(found[3].url.path, root.appendingPathComponent("Library/CloudStorage/OneDrive-Personal").path)
        XCTAssertEqual(CloudFolder.all(home: root.appendingPathComponent("nobody")), [])
    }
}
