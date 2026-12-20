import XCTest
@testable import McCommanderCore

final class ToolsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("mcc-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ path: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func items(_ folder: String = "") throws -> [FileItem] {
        try DirectoryLister.list(folder.isEmpty ? root : root.appendingPathComponent(folder), showHidden: false)
            .sorted { $0.name < $1.name }
    }

    // MARK: Multi-rename

    func testRenamePatterns() {
        var rule = MultiRename.Rule()
        rule.name = "Trip-[C]"
        rule.counterStart = 5
        rule.counterStep = 5
        rule.counterDigits = 3
        XCTAssertEqual(MultiRename.newName(for: "IMG_1.JPG", index: 0, rule: rule), "Trip-005.JPG")
        XCTAssertEqual(MultiRename.newName(for: "IMG_2.JPG", index: 2, rule: rule), "Trip-015.JPG")

        rule = MultiRename.Rule()
        rule.name = "[N1-3]_[N5-]"
        rule.ext = "txt"
        XCTAssertEqual(MultiRename.newName(for: "abcdefg.md", index: 0, rule: rule), "abc_efg.txt")

        rule = MultiRename.Rule()
        rule.search = "draft"
        rule.replace = "final"
        rule.letterCase = .upper
        XCTAssertEqual(MultiRename.newName(for: "Draft one.txt", index: 0, rule: rule), "FINAL ONE.TXT")

        rule = MultiRename.Rule()
        rule.search = "(\\d+)-(\\d+)"
        rule.replace = "$2-$1"
        rule.regex = true
        XCTAssertEqual(MultiRename.newName(for: "12-34.txt", index: 0, rule: rule), "34-12.txt")

        rule = MultiRename.Rule()
        rule.name = "[Y]-[M]-[D] [N]"
        let date = Calendar.current.date(from: DateComponents(year: 2024, month: 3, day: 9, hour: 12))!
        XCTAssertEqual(MultiRename.newName(for: "a.txt", modified: date, index: 0, rule: rule), "2024-03-09 a.txt")
        // A folder keeps the dot in its name.
        XCTAssertEqual(MultiRename.newName(for: "v1.2", isFolder: true, index: 0, rule: MultiRename.Rule()), "v1.2")
    }

    func testRenamePlanFindsClashes() throws {
        try write("a.txt", "a")
        try write("b.txt", "b")
        try write("taken.txt", "t")
        var rule = MultiRename.Rule()
        rule.name = "same"
        let two = try items().filter { $0.name != "taken.txt" }
        XCTAssertEqual(MultiRename.plan(two, rule: rule).compactMap(\.problem).count, 2)
        rule.name = "taken"
        let plan = MultiRename.plan([two[0]], rule: rule)
        XCTAssertEqual(plan[0].problem, "A file with this name already exists.")
    }

    func testRenameSwapsNamesAndUndoes() throws {
        try write("a.txt", "A")
        try write("b.txt", "B")
        let list = try items()
        let changes = [
            MultiRename.Change(url: list[0].url, oldName: "a.txt", newName: "b.txt"),
            MultiRename.Change(url: list[1].url, oldName: "b.txt", newName: "a.txt"),
        ]
        let result = MultiRename.apply(changes)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt")), "B")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("b.txt")), "A")
        XCTAssertTrue(MultiRename.undo(result.done).isEmpty)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt")), "A")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["a.txt", "b.txt"])
    }

    // MARK: Checksums

    func testChecksumsOfKnownText() throws {
        let file = try write("abc.txt", "abc")
        XCTAssertEqual(try Checksum.hash(of: file, with: .md5), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(try Checksum.hash(of: file, with: .sha1), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(try Checksum.hash(of: file, with: .sha256),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testChecksumFileRoundTrip() throws {
        try write("docs/one.txt", "one")
        try write("docs/deep/two.txt", "two")
        try write("top.txt", "top")
        let files = Checksum.files(of: try items())
        XCTAssertEqual(Set(files.map(\.path)), ["docs/one.txt", "docs/deep/two.txt", "top.txt"])
        let lines = try files.map { Checksum.Line(hash: try Checksum.hash(of: $0.url, with: .sha256), path: $0.path) }
        let sums = try write("all.sha256", Checksum.text(lines))
        XCTAssertEqual(Checksum.Algorithm(fileName: "all.sha256"), .sha256)
        XCTAssertEqual(Checksum.Algorithm(fileName: "SHA256SUMS"), .sha256)
        XCTAssertNil(Checksum.Algorithm(fileName: "notes.txt"))
        XCTAssertTrue(try Checksum.verify(sums, algorithm: .sha256).allSatisfy { $0.verdict == .ok })

        try write("top.txt", "changed")
        try FileManager.default.removeItem(at: root.appendingPathComponent("docs/one.txt"))
        let verdicts = Dictionary(uniqueKeysWithValues: try Checksum.verify(sums, algorithm: .sha256).map { ($0.line.path, $0.verdict) })
        XCTAssertEqual(verdicts["top.txt"], .different)
        XCTAssertEqual(verdicts["docs/one.txt"], .missing)
        XCTAssertEqual(verdicts["docs/deep/two.txt"], .ok)
    }

    func testChecksumFileForms() {
        let lines = Checksum.parse("# comment\nABCDEF12  a b.txt\nabcdef12 *bin.dat\nSHA256 (c (1).txt) = 00ff\nnot a line\n")
        XCTAssertEqual(lines, [
            Checksum.Line(hash: "abcdef12", path: "a b.txt"),
            Checksum.Line(hash: "abcdef12", path: "bin.dat"),
            Checksum.Line(hash: "00ff", path: "c (1).txt"),
        ])
    }

    // MARK: Large files

    func testLargeFileLinesAndSearch() throws {
        var text = ""
        for index in 1...1000 { text += "line \(index)\r\n" }
        text += "last without end"
        let file = try LargeFile(url: try write("big.log", text))
        file.indexLines()
        XCTAssertEqual(file.lineCount, 1001)
        XCTAssertEqual(file.line(0), "line 1")
        XCTAssertEqual(file.line(499), "line 500")
        XCTAssertEqual(file.line(1000), "last without end")
        let hit = try XCTUnwrap(file.find(Array("LINE 777".utf8), from: 0, caseSensitive: false))
        XCTAssertEqual(file.line(containing: hit), 776)
        XCTAssertNil(file.find(Array("LINE 777".utf8), from: 0, caseSensitive: true))
        XCTAssertNil(file.find(Array("line 777".utf8), from: hit + 1, caseSensitive: true))
        XCTAssertEqual(file.offset(ofLine: 1), 8)
        XCTAssertTrue(file.hexRow(0).hasPrefix("0000000000  6C 69 6E 65 20 31 0D 0A"))
        XCTAssertTrue(file.hexRow(0).hasSuffix("line 1..line 2.."))
    }

    func testLargeFileEndingWithNewlineAndEmpty() throws {
        let file = try LargeFile(url: try write("two.txt", "a\nb\n"))
        file.indexLines()
        XCTAssertEqual(file.lineCount, 2)
        XCTAssertEqual(file.line(1), "b")
        let empty = try LargeFile(url: try write("empty.txt", ""))
        empty.indexLines()
        XCTAssertEqual(empty.lineCount, 1)
        XCTAssertEqual(empty.line(0), "")
    }

    // MARK: Zip archives that can be changed

    func testAddToAndDeleteFromZip() throws {
        try write("src/a.txt", "A")
        try write("src/folder/b.txt", "B")
        try write("first.txt", "first")
        let archive = root.appendingPathComponent("pack.zip")
        try Archiver.pack(names: ["first.txt"], in: root, to: archive)
        try Archiver.add([root.appendingPathComponent("src/a.txt"), root.appendingPathComponent("src/folder")], to: archive, inner: "")
        try Archiver.add([root.appendingPathComponent("src/a.txt")], to: archive, inner: "sub/deeper")
        var top = try VirtualLister.list(archive, showHidden: false).map(\.name).sorted()
        XCTAssertEqual(top, ["a.txt", "first.txt", "folder", "sub"])
        XCTAssertEqual(try VirtualLister.list(archive.appendingPathComponent("sub/deeper"), showHidden: false).map(\.name), ["a.txt"])
        XCTAssertEqual(try VirtualLister.list(archive.appendingPathComponent("folder"), showHidden: false).map(\.name), ["b.txt"])

        try Archiver.remove([("folder", true), ("first.txt", false)], from: archive)
        top = try VirtualLister.list(archive, showHidden: false).map(\.name).sorted()
        XCTAssertEqual(top, ["a.txt", "sub"])
    }

    // MARK: Folder compare with an archive on one side

    func testCompareFolderWithArchiveAndCopyOut() throws {
        try write("data/same.txt", "same")
        try write("data/sub/only-in-zip.txt", "zip")
        let archive = root.appendingPathComponent("data.zip")
        try Archiver.pack(names: ["data"], in: root, to: archive)
        try FileManager.default.removeItem(at: root.appendingPathComponent("data/sub"))
        try write("data/new.txt", "new")

        let local = root.appendingPathComponent("data")
        let packed = archive.appendingPathComponent("data")
        var seen = 0
        let entries = FolderSync.compare(left: local, right: packed, options: .init(coarseDates: true),
                                         progress: { files, _ in seen = files })
        XCTAssertEqual(seen, 3)
        let states = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.state) })
        XCTAssertEqual(states, ["same.txt": .equal, "new.txt": .leftOnly, "sub/only-in-zip.txt": .rightOnly])

        let failures = FolderSync.apply(entries.filter { $0.state == .rightOnly }, left: local, right: packed)
        XCTAssertTrue(failures.isEmpty, "\(failures)")
        XCTAssertEqual(try String(contentsOf: local.appendingPathComponent("sub/only-in-zip.txt")), "zip")
        // Copying into the archive is refused, not done half.
        XCTAssertEqual(FolderSync.apply(entries.filter { $0.state == .leftOnly }, left: local, right: packed).count, 1)
    }

    func testCompareStopsEarly() throws {
        for index in 0..<20 { try write("l/d\(index)/f.txt", "x") }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("r"), withIntermediateDirectories: true)
        var calls = 0
        let entries = FolderSync.compare(left: root.appendingPathComponent("l"), right: root.appendingPathComponent("r"),
                                         isCancelled: { calls += 1; return calls > 6 })
        XCTAssertLessThan(entries.count, 20)
    }

    func testPauseHoldsACopy() throws {
        let source = try write("in/file.bin", String(repeating: "x", count: 100_000))
        let target = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let operation = FileOperation(kind: .copy, sources: [source], destination: target)
        operation.isPaused = true
        let finished = expectation(description: "copy ends")
        var done = false
        DispatchQueue.global().async {
            _ = operation.run()
            done = true
            finished.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertFalse(done)
        operation.isPaused = false
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("file.bin").path))
    }

    func testMarkdownToHTML() {
        let html = Markdown.html("""
        # Using *it*

        | A | B |
        |---|---|
        | 1 | ~~2~~ |

        - [x] done
        - [ ] open

        ## Using it

        <script>alert(1)</script>

        ```swift
        let a = 1 < 2
        ```
        """)
        XCTAssertTrue(html.contains("<h1 id=\"using-it\">Using <em>it</em></h1>"), html)
        XCTAssertTrue(html.contains("<h2 id=\"using-it-1\">"), html)
        XCTAssertTrue(html.contains("<table>") && html.contains("<del>2</del>"), html)
        XCTAssertTrue(html.contains("type=\"checkbox\""), html)
        XCTAssertFalse(html.contains("<script>"), html)
        XCTAssertTrue(html.contains("language-swift") && html.contains("1 &lt; 2"), html)

        XCTAssertEqual(Markdown.slug("What&#39;s <code>new</code> &amp; old?"), "what39s-new--old")
        XCTAssertTrue(Markdown.isMarkdown(fileName: "README.MD"))
        XCTAssertFalse(Markdown.isMarkdown(fileName: "notes.txt"))
        let page = Markdown.page("hi", title: "a<b>.md", pictureSource: "mcc-md:")
        XCTAssertTrue(page.contains("<title>a&lt;b&gt;.md</title>") && page.contains("img-src mcc-md: data:"))
    }

    func testFoldingByIndentation() {
        let code = """
        func a() {
            if x {
                y()
            }

            z()
        }

        let b = 1
        """.components(separatedBy: "\n")
        XCTAssertEqual(Folding.regions(lines: code), [FoldRegion(start: 0, end: 5), FoldRegion(start: 1, end: 2)])

        let yaml = """
        services:
          web:
            image: nginx
          api:
            image: api
        ports:
        - name: http
          port: 80
        - name: https
        last: 1
        """.components(separatedBy: "\n")
        XCTAssertEqual(Folding.regions(lines: yaml, dashItemsNest: true), [
            FoldRegion(start: 0, end: 4), FoldRegion(start: 1, end: 2), FoldRegion(start: 3, end: 4),
            FoldRegion(start: 5, end: 8), FoldRegion(start: 6, end: 7),
        ])
        XCTAssertEqual(Folding.regions(lines: yaml).map(\.start), [0, 1, 3, 6])
        XCTAssertEqual(Folding.regions(lines: ["a", "", "b"]), [])
        XCTAssertEqual(Folding.regions(lines: ["a", "\tb", "", ""]), [FoldRegion(start: 0, end: 1)])
    }

    func testDiagramPage() {
        XCTAssertTrue(DiagramPage.isDiagram(fileName: "Plan.DRAWIO"))
        XCTAssertFalse(DiagramPage.isDiagram(fileName: "plan.xml"))
        let page = DiagramPage.page(xml: "<mxfile a=\"1\"><x>'&</x></mxfile>", title: "p.drawio", source: "mcc-page:",
                                    script: "/viewer.js")
        // The diagram sits in an attribute as JSON: nothing of it may end the attribute or start a tag.
        XCTAssertTrue(page.contains("&lt;mxfile a=\\&quot;1\\&quot;&gt;"), page)
        XCTAssertFalse(page.contains("<mxfile"), page)
        XCTAssertTrue(page.contains("default-src 'none'") && page.contains("<script src=\"/viewer.js\">"), page)
    }
}
