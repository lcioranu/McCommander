import XCTest
@testable import McCommanderCore

/// Writing into archives other than zip, and FTP.
final class WriteTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("mcc-write-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    @discardableResult
    private func write(_ relative: String, _ text: String = "x") throws -> URL {
        let url = root.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private func unpacked(_ archive: URL) throws -> [String: String] {
        let folder = root.appendingPathComponent("out-\(UUID().uuidString)")
        try Archiver.unpack(archive, to: folder)
        var found: [String: String] = [:]
        for case let path as String in fm.enumerator(atPath: folder.path)! {
            let url = folder.appendingPathComponent(path)
            if DirectoryLister.item(atPath: url.path)?.isDirectory == false { found[path] = read(url) }
        }
        return found
    }

    // MARK: Archives

    private func checkWriting(_ ext: String, dotPrefix: Bool = false) throws {
        try write("p/keep [1]*.txt", "keep")
        try write("p/dir/old.txt", "old")
        try write("p/dir/stay.txt", "stay")
        try write("p/dir/été$.txt", "summer")
        try write("p/directory.txt", "near name")
        let archive = root.appendingPathComponent("a." + ext)
        try Archiver.pack(names: dotPrefix ? ["."] : ["keep [1]*.txt", "dir", "directory.txt"],
                          in: root.appendingPathComponent("p"), to: archive)
        XCTAssertTrue(Archiver.isWritable(archive))
        // A folder of the same name is merged; a file of the same name is replaced.
        try write("n/dir/old.txt", "new")
        try write("n/dir/sub/added.txt", "added")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("n/dir/link").path, withDestinationPath: "old.txt")
        try Archiver.add([root.appendingPathComponent("n/dir")], to: archive, inner: "")
        try Archiver.add([try write("n/-deep.txt", "deep")], to: archive, inner: "made/deeper")
        XCTAssertEqual(try unpacked(archive), [
            "keep [1]*.txt": "keep", "dir/old.txt": "new", "dir/stay.txt": "stay", "dir/été$.txt": "summer",
            "directory.txt": "near name", "dir/sub/added.txt": "added", "dir/link": "new", "made/deeper/-deep.txt": "deep",
        ], ext)
        try Archiver.remove([("dir/été$.txt", false), ("keep [1]*.txt", false)], from: archive)
        XCTAssertNil(try unpacked(archive)["keep [1]*.txt"], ext)
        try Archiver.remove([("dir", true)], from: archive)
        XCTAssertEqual(try unpacked(archive), ["directory.txt": "near name", "made/deeper/-deep.txt": "deep"], ext)
        XCTAssertThrowsError(try Archiver.remove([("nothing", false)], from: archive))
        // No half-written archive is left next to it.
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).filter { $0.contains(".mcc-") }, [])
    }

    func testWritingTar() throws { try checkWriting("tar") }
    func testWritingTarGz() throws { try checkWriting("tar.gz", dotPrefix: true) }
    func testWritingTbz2() throws { try checkWriting("tbz2") }
    func testWritingTarXz() throws { try checkWriting("tar.xz") }
    func testWriting7z() throws { try checkWriting("7z") }

    func testArchivesThatCannotBeWritten() {
        for name in ["a.rar", "a.iso", "a.tar.zst", "a.gz"] {
            XCTAssertFalse(Archiver.isWritable(URL(fileURLWithPath: "/x/" + name)), name)
        }
    }

    func testDamagedArchiveIsLeftAlone() throws {
        var noise = ""
        for _ in 0..<4000 { noise += String(UInt64.random(in: 0 ... .max), radix: 36) }
        try write("p/big.txt", noise)
        let archive = root.appendingPathComponent("a.tgz")
        try Archiver.pack(names: ["big.txt"], in: root.appendingPathComponent("p"), to: archive)
        let half = try Data(contentsOf: archive).prefix(9000)
        try half.write(to: archive)
        XCTAssertThrowsError(try Archiver.add([try write("new.txt")], to: archive, inner: ""))
        XCTAssertEqual(try Data(contentsOf: archive), half)
    }

    func testHardLinkedFileIsNotTornApart() throws {
        let first = try write("p/first.txt", "data")
        try fm.linkItem(at: first, to: root.appendingPathComponent("p/second.txt"))
        let archive = root.appendingPathComponent("a.tar")
        try Archiver.pack(names: ["first.txt", "second.txt"], in: root.appendingPathComponent("p"), to: archive)
        let before = try Data(contentsOf: archive)
        XCTAssertThrowsError(try Archiver.remove([("first.txt", false)], from: archive))
        XCTAssertEqual(try Data(contentsOf: archive), before)
        try Archiver.remove([("second.txt", false)], from: archive)
        XCTAssertEqual(try unpacked(archive), ["first.txt": "data"])
    }

    // MARK: FTP

    func testFTPAddresses() throws {
        let host = try XCTUnwrap(FTPHost(spec: "me@site.com@ftp.example.com:2121", secure: false))
        XCTAssertEqual(host.host.user, "me@site.com")
        XCTAssertEqual(host.url("/pub").path, "/ftp:/me@site.com@ftp.example.com:2121/pub")
        XCTAssertEqual(Location.resolve(directory: host.url("/pub/a")), .remote(.ftp(host), path: "/pub/a"))
        XCTAssertEqual(try FTP.address(host, "/a b/ü;x#", folder: false), "ftp://ftp.example.com:2121/%2Fa%20b/%C3%BC%3Bx%23")
        XCTAssertEqual(try FTP.address(host, "/", folder: true), "ftp://ftp.example.com:2121/%2F")
        XCTAssertEqual(Location.path(forAddress: "FTPS://h/x"), "/ftps:/h/x")
        XCTAssertNil(Location.path(forAddress: "/Users/me"))
        XCTAssertTrue(Location.isRemote("/ftps:/h/x"))
        XCTAssertFalse(Location.isRemote("/ftp"))
        // A name must not be able to smuggle a second command to the server, or a second line to curl.
        XCTAssertThrowsError(try FTP.address(host, "/a\r\nDELE b", folder: false))
        XCTAssertEqual(FTP.option("output", #"/a "b"\c"#), #"output = "/a \"b\"\\c""#)
    }

    func testFTPListings() throws {
        let lines = FTP.parseMLSD("type=cdir;modify=20240101000000; .\r\ntype=file;size=12;modify=20240131101500.123;UNIX.mode=0640; a b.txt\r\n"
            + "Type=dir;Modify=20230601120000; docs\r\ntype=OS.unix=slink:/x;size=1; link\r\n")
        XCTAssertEqual(lines.map(\.name), ["a b.txt", "docs", "link"])
        XCTAssertEqual(lines.map(\.type), ["-", "d", "l"])
        XCTAssertEqual(lines[0].size, 12)
        XCTAssertEqual(lines[0].mode, 0o640)
        XCTAssertEqual(lines[0].modified, ISO8601DateFormatter().date(from: "2024-01-31T10:15:00Z"))
        let windows = try FTP.parseLIST("01-31-24  12:05AM       <DIR>          My Docs\r\n12-01-2023  03:15PM                 1234 file.txt\r\n")
        XCTAssertEqual(windows.map(\.name), ["My Docs", "file.txt"])
        XCTAssertEqual(windows.map(\.type), ["d", "-"])
        XCTAssertEqual(windows[1].size, 1234)
        XCTAssertEqual(Calendar.current.component(.hour, from: windows[0].modified), 0)
        XCTAssertEqual(Calendar.current.component(.hour, from: windows[1].modified), 15)
        XCTAssertEqual(try FTP.parseLIST("total 0\r\n").count, 0)
        XCTAssertThrowsError(try FTP.parseLIST("something else entirely"))
    }

    /// Needs servers that serve empty folders to the user `me` with the password `se"cr\et`:
    /// MCC_FTP_HOSTS="ftp://me@127.0.0.1:2121 ftps://me@127.0.0.1:2122" swift test
    func testFTPAgainstServers() throws {
        guard let list = ProcessInfo.processInfo.environment["MCC_FTP_HOSTS"] else { throw XCTSkip("No test server given.") }
        defer {
            FTP.askPassword = nil
            FTP.confirmCertificate = nil
            FTP.disconnectAll()
        }
        for address in list.split(separator: " ").map(String.init) {
            let secure = address.hasPrefix("ftps")
            let host = try XCTUnwrap(FTPHost(spec: String(address[address.range(of: "://")!.upperBound...]), secure: secure))
            FTP.disconnectAll()
            FTP.askPassword = { _ in "wrong" }
            FTP.confirmCertificate = { _ in false }
            XCTAssertThrowsError(try FTP.connect(host), address)
            var asked = 0, certificates = 0
            FTP.askPassword = { _ in asked += 1; return #"se"cr\et"# }
            FTP.confirmCertificate = { _ in certificates += 1; return true }
            XCTAssertEqual(try FTP.connect(host), "/", address)

            let store = RemoteStore.ftp(host)
            try write("up/one.txt", "one")
            try write("up/fold er/two #é;.txt", "two")
            try write("up/fold er/.hidden", "")
            try fm.createDirectory(at: root.appendingPathComponent("up/fold er/empty"), withIntermediateDirectories: true)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
                                 ofItemAtPath: root.appendingPathComponent("up/one.txt").path)
            let sources = [root.appendingPathComponent("up/one.txt"), root.appendingPathComponent("up/fold er")]
            try store.makeFolder("/base")
            try store.upload(sources, to: "/base")
            try store.upload(sources, to: "/base")   // again: replaces, and the folders are already there
            let names = try store.list("/base", showHidden: false)
            XCTAssertEqual(Set(names.map(\.name)), ["one.txt", "fold er"], address)
            XCTAssertEqual(names.first { $0.name == "one.txt" }?.size, 3)
            XCTAssertLessThan(abs(names.first { $0.name == "one.txt" }!.modified.timeIntervalSinceNow), 86_400)
            XCTAssertEqual(Set(try VirtualLister.list(host.url("/base/fold er"), showHidden: true).map(\.name)),
                           ["two #é;.txt", ".hidden", "empty"], address)
            XCTAssertThrowsError(try store.list("/base/one.txt", showHidden: true))
            XCTAssertThrowsError(try store.list("/missing", showHidden: true))
            try store.rename("/base/one.txt", to: "/base/re named.txt")
            let got = try store.download([("/base/re named.txt", false), ("/base/fold er", true)],
                                         to: root.appendingPathComponent("down-\(host.host.port ?? 21)"))
            XCTAssertEqual(read(got[0]), "one")
            XCTAssertEqual(read(got[1].appendingPathComponent("two #é;.txt")), "two")
            XCTAssertEqual(read(got[1].appendingPathComponent(".hidden")), "")
            XCTAssertTrue(fm.fileExists(atPath: got[1].appendingPathComponent("empty").path))
            try store.upload(sources[0], as: "/base/again.txt")
            try store.delete([("/base", true)])
            XCTAssertEqual(try store.list("/", showHidden: true).count, 0, address)
            XCTAssertEqual(asked, 1, "the password is asked once")
            XCTAssertEqual(certificates, secure ? 1 : 0)
        }
    }
}
