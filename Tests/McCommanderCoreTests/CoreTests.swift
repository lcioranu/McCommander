import XCTest
@testable import McCommanderCore

final class CoreTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("mcc-tests-\(UUID().uuidString)")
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

    private func read(_ relative: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func exists(_ relative: String) -> Bool {
        fm.fileExists(atPath: root.appendingPathComponent(relative).path)
    }

    // MARK: Names and masks

    func testSplitName() {
        XCTAssertEqual(FileItem.split("a.tar.gz").base, "a.tar")
        XCTAssertEqual(FileItem.split("a.tar.gz").ext, "gz")
        XCTAssertEqual(FileItem.split(".gitignore").ext, "")
        XCTAssertEqual(FileItem.split("Makefile").ext, "")
        XCTAssertEqual(FileItem.split("odd.").base, "odd.")
    }

    func testAttributes() {
        let item = FileItem(url: root, name: "a", isDirectory: true, mode: 0o755)
        XCTAssertEqual(item.attributes, "drwxr-xr-x")
        XCTAssertEqual(FileItem(url: root, name: "a", isDirectory: false, mode: 0o640).attributes, "-rw-r-----")
    }

    func testWildcards() {
        XCTAssertTrue(WildcardMask("*.txt;*.md").matches("README.MD"))
        XCTAssertFalse(WildcardMask("*.txt;*.md").matches("a.swift"))
        XCTAssertTrue(WildcardMask("*.*").matches("Makefile"))
        XCTAssertFalse(WildcardMask("* | *.bak").matches("old.bak"))
        XCTAssertTrue(WildcardMask("* | *.bak").matches("new.txt"))
        XCTAssertTrue(WildcardMask("port", substringIfPlain: true).matches("Report.pdf"))
        XCTAssertFalse(WildcardMask("port").matches("Report.pdf"))
    }

    // MARK: Listing

    func testListAndSort() throws {
        try write("b.txt", "12345")
        try write("a10.txt", "1")
        try write("a2.txt", "123")
        try write(".hidden")
        try write("zdir/inner.txt")
        let visible = try DirectoryLister.list(root, showHidden: false)
        XCTAssertEqual(visible.count, 4)
        XCTAssertEqual(try DirectoryLister.list(root, showHidden: true).count, 5)

        let byName = DirectoryLister.sort(visible, by: SortSpec(key: .name)).map(\.name)
        XCTAssertEqual(byName, ["zdir", "a2.txt", "a10.txt", "b.txt"])
        let bySizeDown = DirectoryLister.sort(visible, by: SortSpec(key: .size, ascending: false)).map(\.name)
        XCTAssertEqual(bySizeDown, ["zdir", "b.txt", "a2.txt", "a10.txt"])
    }

    func testListMissingDirectoryThrows() {
        XCTAssertThrowsError(try DirectoryLister.list(root.appendingPathComponent("nope"), showHidden: true))
    }

    // MARK: Copy, move, delete

    func testCopyTree() throws {
        try write("src/a.txt", "A")
        try write("src/sub/b.txt", "B")
        try fm.createDirectory(at: root.appendingPathComponent("dst"), withIntermediateDirectories: true)
        let op = FileOperation(kind: .copy, sources: [root.appendingPathComponent("src")],
                               destination: root.appendingPathComponent("dst"))
        let outcome = op.run()
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures)")
        XCTAssertEqual(read("dst/src/a.txt"), "A")
        XCTAssertEqual(read("dst/src/sub/b.txt"), "B")
        XCTAssertEqual(read("src/a.txt"), "A")
        let leftovers = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("dst/src").path)
        XCTAssertFalse(leftovers.contains { $0.hasSuffix(".tmp") })
    }

    func testCopyWithNewName() throws {
        let a = try write("a.txt", "A")
        let op = FileOperation(kind: .copy, sources: [a], destination: root.appendingPathComponent("b.txt"),
                               destinationIsDirectory: false)
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertEqual(read("b.txt"), "A")
    }

    func testConflictSkipIsTheDefault() throws {
        let a = try write("one/a.txt", "new")
        try write("two/a.txt", "old")
        let op = FileOperation(kind: .copy, sources: [a], destination: root.appendingPathComponent("two"))
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertEqual(read("two/a.txt"), "old")
    }

    func testConflictOverwriteAllAsksOnce() throws {
        let a = try write("one/a.txt", "new a")
        let b = try write("one/b.txt", "new b")
        try write("two/a.txt", "old")
        try write("two/b.txt", "old")
        let op = FileOperation(kind: .copy, sources: [a, b], destination: root.appendingPathComponent("two"))
        var asked = 0
        op.onConflict = { _, _ in asked += 1; return .overwriteAll }
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(read("two/a.txt"), "new a")
        XCTAssertEqual(read("two/b.txt"), "new b")
    }

    func testConflictCancelStopsAndKeepsTarget() throws {
        let a = try write("one/a.txt", "new a")
        let b = try write("one/b.txt", "new b")
        try write("two/a.txt", "old")
        let op = FileOperation(kind: .copy, sources: [a, b], destination: root.appendingPathComponent("two"))
        op.onConflict = { _, _ in .cancel }
        let outcome = op.run()
        XCTAssertTrue(outcome.cancelled)
        XCTAssertEqual(read("two/a.txt"), "old")
        XCTAssertFalse(exists("two/b.txt"))
    }

    func testCopyFolderIntoItselfFails() throws {
        try write("src/a.txt")
        let src = root.appendingPathComponent("src")
        let op = FileOperation(kind: .copy, sources: [src], destination: src.appendingPathComponent("sub"))
        XCTAssertEqual(op.run().failures.count, 1)
        XCTAssertFalse(exists("src/sub/src/sub"))
    }

    func testCopyOntoItselfFails() throws {
        let a = try write("a.txt", "A")
        let op = FileOperation(kind: .copy, sources: [a], destination: root)
        XCTAssertEqual(op.run().failures.count, 1)
        XCTAssertEqual(read("a.txt"), "A")
    }

    func testCopyKeepsSymlinkAsLink() throws {
        try write("src/real.txt", "R")
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("src/link").path, withDestinationPath: "real.txt")
        let op = FileOperation(kind: .copy, sources: [root.appendingPathComponent("src")],
                               destination: root.appendingPathComponent("dst"))
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: root.appendingPathComponent("dst/src/link").path),
                       "real.txt")
    }

    func testMoveTree() throws {
        try write("src/a.txt", "A")
        try write("src/sub/b.txt", "B")
        let op = FileOperation(kind: .move, sources: [root.appendingPathComponent("src")],
                               destination: root.appendingPathComponent("dst"))
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertFalse(exists("src"))
        XCTAssertEqual(read("dst/src/sub/b.txt"), "B")
    }

    func testMoveMergesIntoExistingFolderAndKeepsSkippedFiles() throws {
        try write("one/src/a.txt", "new a")
        try write("one/src/c.txt", "new c")
        try write("two/src/a.txt", "old a")
        let op = FileOperation(kind: .move, sources: [root.appendingPathComponent("one/src")],
                               destination: root.appendingPathComponent("two"))
        op.onConflict = { _, _ in .skip }
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertEqual(read("two/src/a.txt"), "old a")
        XCTAssertEqual(read("two/src/c.txt"), "new c")
        XCTAssertEqual(read("one/src/a.txt"), "new a", "a skipped file must stay where it was")
        XCTAssertFalse(exists("one/src/c.txt"))
    }

    func testMoveOverwrite() throws {
        let a = try write("one/a.txt", "new")
        try write("two/a.txt", "old")
        let op = FileOperation(kind: .move, sources: [a], destination: root.appendingPathComponent("two"))
        op.onConflict = { _, _ in .overwrite }
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertEqual(read("two/a.txt"), "new")
        XCTAssertFalse(exists("one/a.txt"))
    }

    func testMoveFolderIntoItselfFails() throws {
        try write("src/a.txt", "A")
        let src = root.appendingPathComponent("src")
        let op = FileOperation(kind: .move, sources: [src], destination: src.appendingPathComponent("inner"))
        XCTAssertFalse(op.run().failures.isEmpty)
        XCTAssertEqual(read("src/a.txt"), "A")
    }

    func testDelete() throws {
        try write("gone/a.txt")
        let op = FileOperation(kind: .delete, sources: [root.appendingPathComponent("gone")])
        XCTAssertTrue(op.run().failures.isEmpty)
        XCTAssertFalse(exists("gone"))
    }

    func testRename() throws {
        let a = try write("a.txt", "A")
        try write("taken.txt", "T")
        XCTAssertThrowsError(try FileOperation.rename(a, to: "taken.txt"))
        XCTAssertThrowsError(try FileOperation.rename(a, to: "x/y"))
        let renamed = try FileOperation.rename(a, to: "A.TXT")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).sorted(), ["A.TXT", "taken.txt"])
        XCTAssertEqual(renamed.lastPathComponent, "A.TXT")
    }

    func testMeasure() throws {
        try write("m/a.txt", "12345")
        try write("m/sub/b.txt", "123")
        let result = FileOperation.measure(root.appendingPathComponent("m"))
        XCTAssertEqual(result.bytes, 8)
        XCTAssertEqual(result.files, 2)
    }

    // MARK: Search

    func testSearchByNameAndText() throws {
        try write("s/one.txt", "Hello World")
        try write("s/deep/two.txt", "nothing here")
        try write("s/deep/three.md", "hello again")
        func find(_ mask: String, _ text: String = "", caseSensitive: Bool = false, recursive: Bool = true) -> [String] {
            let search = FileSearch(.init(root: root.appendingPathComponent("s"), mask: mask, text: text,
                                          caseSensitive: caseSensitive, recursive: recursive))
            var found: [String] = []
            search.onFound = { found += $0.map(\.lastPathComponent) }
            search.run()
            return found.sorted()
        }
        XCTAssertEqual(find("*.txt"), ["one.txt", "two.txt"])
        XCTAssertEqual(find("*.txt", recursive: false), ["one.txt"])
        XCTAssertEqual(find("*", "hello"), ["one.txt", "three.md"])
        XCTAssertEqual(find("*", "hello", caseSensitive: true), ["three.md"])
        XCTAssertEqual(find("thr"), ["three.md"])
    }

    // MARK: Archives and compare

    func testPackAndUnpack() throws {
        try write("p/a.txt", "A")
        try write("p/sub/b.txt", "B")
        for name in ["out.zip", "out.tar.gz"] {
            let archive = root.appendingPathComponent(name)
            try Archiver.pack(names: ["a.txt", "sub"], in: root.appendingPathComponent("p"), to: archive)
            let target = root.appendingPathComponent("unpacked-" + name)
            try Archiver.unpack(archive, to: target)
            XCTAssertEqual(read("unpacked-\(name)/a.txt"), "A")
            XCTAssertEqual(read("unpacked-\(name)/sub/b.txt"), "B")
        }
        XCTAssertThrowsError(try Archiver.unpack(try write("bad.zip", "not a zip"), to: root.appendingPathComponent("x")))
    }

    func testCompareDirectories() {
        let now = Date()
        func file(_ name: String, _ size: Int64, _ age: TimeInterval) -> FileItem {
            FileItem(url: root.appendingPathComponent(name), name: name, isDirectory: false, size: size,
                     modified: now.addingTimeInterval(-age))
        }
        let left = [file("same", 1, 0), file("onlyLeft", 1, 0), file("newerLeft", 1, 0), file("size", 1, 0)]
        let right = [file("same", 1, 0), file("onlyRight", 1, 0), file("newerLeft", 1, 100), file("size", 2, 0)]
        let diff = DirectoryCompare.differences(left: left, right: right)
        XCTAssertEqual(diff.left, ["onlyLeft", "newerLeft", "size"])
        XCTAssertEqual(diff.right, ["onlyRight", "size"])
    }
}
