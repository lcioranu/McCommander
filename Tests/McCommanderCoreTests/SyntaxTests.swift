import XCTest
@testable import McCommanderCore

final class SyntaxTests: XCTestCase {
    /// The highlighted pieces of `text`, as "kind:piece".
    private func pieces(_ text: String, _ fileName: String) -> [String] {
        guard let language = SyntaxLanguage.detect(fileName: fileName, firstLine: String(text.prefix(80))) else { return ["?"] }
        return SyntaxHighlighter.tokens(text, language: language).map {
            "\($0.kind):\((text as NSString).substring(with: $0.range))"
        }
    }

    func testDetect() {
        XCTAssertEqual(SyntaxLanguage.detect(fileName: "Main.SWIFT")?.name, "Swift")
        XCTAssertEqual(SyntaxLanguage.detect(fileName: "Dockerfile")?.name, "Dockerfile")
        XCTAssertEqual(SyntaxLanguage.detect(fileName: "run", firstLine: "#!/usr/bin/env python3")?.name, "Python")
        XCTAssertEqual(SyntaxLanguage.detect(fileName: "data", firstLine: "<?xml version=\"1.0\"?>")?.name, "XML")
        XCTAssertNil(SyntaxLanguage.detect(fileName: "notes.txt", firstLine: "hello"))
    }

    func testSwift() {
        let found = pieces("let x = 42 // answer\nfunc f() -> String { \"a\\\"b\" }\n/* block\n */ @objc", "a.swift")
        XCTAssertEqual(found, ["keyword:let", "number:42", "comment:// answer", "keyword:func", "type:String",
                               "string:\"a\\\"b\"", "comment:/* block\n */", "meta:@objc"])
    }

    func testPythonTripleQuotesAndHash() {
        let found = pieces("def f():\n    '''doc\n    more'''\n    return x # c\n", "a.py")
        XCTAssertEqual(found, ["keyword:def", "string:'''doc\n    more'''", "keyword:return", "comment:# c"])
    }

    func testCPreprocessor() {
        XCTAssertEqual(pieces("#include <a.h>\nint x = 0x1F;", "a.c"), ["meta:#include <a.h>", "type:int", "number:0x1F"])
    }

    func testShell() {
        XCTAssertEqual(pieces("echo \"$HOME\" $# ${x} # note", "a.sh"),
                       ["keyword:echo", "string:\"$HOME\"", "type:${x}", "comment:# note"])
    }

    func testSQLIgnoresCase() {
        XCTAssertEqual(pieces("select 1 FROM t -- c", "q.sql"), ["keyword:select", "number:1", "keyword:FROM", "comment:-- c"])
    }

    func testJSON() {
        XCTAssertEqual(pieces("{\"a\": \"b\", \"n\" : -1.5, \"t\": true}", "a.json"),
                       ["key:\"a\"", "string:\"b\"", "key:\"n\"", "number:1.5", "key:\"t\"", "keyword:true"])
    }

    func testXML() {
        let found = pieces("<?xml version=\"1.0\"?>\n<!-- c -->\n<a href=\"x\" b='y'>t &amp; u</a><br/>", "a.xml")
        XCTAssertEqual(found, ["meta:<?xml version=\"1.0\"?>", "comment:<!-- c -->", "tag:<a", "attribute:href",
                               "string:\"x\"", "attribute:b", "string:'y'", "tag:>", "number:&amp;", "tag:</a", "tag:>",
                               "tag:<br", "tag:/>"])
    }

    func testYAML() {
        let found = pieces("# top\nname: demo\n- port: 8080 # c\nurl: \"http://x\"\non: true\n---", "a.yml")
        XCTAssertEqual(found, ["comment:# top", "key:name", "key:port", "comment:# c", "number:8080", "key:url", "string:\"http://x\"",
                               "key:on", "keyword:true", "meta:---"])
    }

    func testIni() {
        XCTAssertEqual(pieces("; c\n[core]\nname = \"x\"\ncount=3", "a.ini"),
                       ["comment:; c", "tag:[core]", "key:name", "string:\"x\"", "key:count", "number:3"])
    }

    func testDiff() {
        XCTAssertEqual(pieces("--- a\n+++ b\n@@ -1 +1 @@\n-old\n+new\n same", "a.diff"),
                       ["meta:--- a", "meta:+++ b", "keyword:@@ -1 +1 @@", "removed:-old", "added:+new"])
    }

    func testMarkdown() {
        XCTAssertEqual(pieces("# Title\n- use `code` [x](http://y)\n```\nlet a\n```", "a.md"),
                       ["heading:# Title", "keyword:-", "string:`code`", "attribute:http://y", "string:```",
                        "string:let a", "string:```"])
    }

    func testCSS() {
        XCTAssertEqual(pieces("a.b { color: #fff; margin: 10px } /* c */", "a.css"),
                       ["tag:a", "tag:.b", "key:color", "number:#fff", "key:margin", "number:10px", "comment:/* c */"])
    }

    func testUnterminatedConstructsReachTheEnd() {
        XCTAssertEqual(pieces("x = \"open", "a.py"), ["string:\"open"])
        XCTAssertEqual(pieces("/* open", "a.c"), ["comment:/* open"])
        XCTAssertEqual(pieces("<a b=\"open", "a.xml"), ["tag:<a", "attribute:b", "string:\"open"])
        XCTAssertEqual(pieces("\"k\\", "a.json"), ["string:\"k\\"])
    }

    func testRangesStayInsideTextWithEmoji() {
        let text = "let s = \"😀\" // 😀\nlet t = 1"
        let language = SyntaxLanguage.detect(fileName: "a.swift")!
        let length = (text as NSString).length
        for token in SyntaxHighlighter.tokens(text, language: language) {
            XCTAssertLessThanOrEqual(token.range.location + token.range.length, length)
        }
        XCTAssertEqual(pieces(text, "a.swift").last, "number:1")
    }
}
