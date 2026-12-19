import Foundation

public enum SyntaxKind: Equatable {
    case comment, string, number, keyword, type, tag, attribute, key, meta, heading, added, removed
}

public struct SyntaxToken: Equatable {
    /// Range in UTF-16 units, as NSString and NSTextStorage count them.
    public let range: NSRange
    public let kind: SyntaxKind
}

/// How one language is coloured.
public struct SyntaxLanguage {
    enum Style { case code, json, markup, yaml, ini, diff, markdown, css }

    public let name: String
    let style: Style
    var lineComments: [String] = []
    var blockComments: [(String, String)] = []
    var quotes: String = "\""
    /// Quote characters whose strings may run over several lines.
    var multilineQuotes: String = ""
    var tripleQuotes = false
    var keywords: Set<String> = []
    var types: Set<String> = []
    var ignoreCase = false
    /// Lines that start with `#` are preprocessor lines (C family).
    var preprocessor = false
    /// Words that start with a capital letter are type names.
    var capitalTypes = true
    /// `$name` is a variable (shell, PHP, Perl).
    var sigils = false

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(separator: " ").map(String.init))
    }

    private static func code(_ name: String, line: [String] = ["//"], block: [(String, String)] = [("/*", "*/")],
                             quotes: String = "\"'", multiline: String = "", triple: Bool = false,
                             keywords: String, types: String = "", ignoreCase: Bool = false,
                             preprocessor: Bool = false, capitalTypes: Bool = true, sigils: Bool = false) -> SyntaxLanguage {
        SyntaxLanguage(name: name, style: .code, lineComments: line, blockComments: block, quotes: quotes,
                       multilineQuotes: multiline, tripleQuotes: triple, keywords: words(keywords), types: words(types),
                       ignoreCase: ignoreCase, preprocessor: preprocessor, capitalTypes: capitalTypes, sigils: sigils)
    }

    // MARK: Language table

    private static let cKeywords = "auto break case const continue default do else enum extern for goto if inline register "
        + "restrict return sizeof static struct switch typedef union volatile while true false NULL nullptr "
    private static let cTypes = "void char short int long float double signed unsigned bool size_t ssize_t uint8_t uint16_t "
        + "uint32_t uint64_t int8_t int16_t int32_t int64_t wchar_t "

    static let swift = code("Swift", quotes: "\"", triple: true, keywords:
        "actor any as associatedtype async await break case catch class continue convenience default defer deinit didSet do "
        + "dynamic else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init "
        + "inout internal is isolated lazy let mutating nil nonisolated nonmutating open operator optional override postfix "
        + "precedencegroup prefix private protocol public repeat required rethrows return self Self set some static struct "
        + "subscript super switch throw throws true try typealias unowned var weak where while willSet")
    static let c = code("C", keywords: cKeywords, types: cTypes, preprocessor: true, capitalTypes: false)
    static let cpp = code("C++", keywords: cKeywords
        + "alignas alignof catch class concept const_cast constexpr consteval constinit co_await co_return co_yield decltype "
        + "delete dynamic_cast explicit export final friend mutable namespace new noexcept operator override private "
        + "protected public reinterpret_cast requires static_assert static_cast template this throw try typeid typename "
        + "using virtual", types: cTypes + "string vector map set", preprocessor: true)
    static let objc = code("Objective-C", keywords: cKeywords
        + "self super nil Nil YES NO id instancetype in out inout bycopy byref oneway atomic nonatomic strong weak copy "
        + "assign readonly readwrite", types: cTypes + "BOOL SEL IMP Class NSInteger NSUInteger CGFloat", preprocessor: true)
    static let java = code("Java", keywords:
        "abstract assert break case catch class const continue default do else enum extends final finally for goto if "
        + "implements import instanceof interface native new package private protected public record return sealed static "
        + "strictfp super switch synchronized this throw throws transient try var volatile while yield true false null permits",
        types: "boolean byte char double float int long short void")
    static let kotlin = code("Kotlin", triple: true, keywords:
        "abstract actual annotation as break by catch class companion const constructor continue crossinline data do else "
        + "enum expect external false final finally for fun get if import in infix init inline inner interface internal is "
        + "lateinit noinline null object open operator out override package private protected public reified return sealed "
        + "set super suspend tailrec this throw true try typealias val var vararg when where while")
    static let javascript = code("JavaScript", quotes: "\"'`", multiline: "`", keywords:
        "async await break case catch class const continue debugger default delete do else export extends false finally "
        + "for from function get if import in instanceof let new null of return set static super switch this throw true "
        + "try typeof undefined var void while with yield")
    static let typescript = code("TypeScript", quotes: "\"'`", multiline: "`", keywords:
        "abstract any as asserts async await break case catch class const continue debugger declare default delete do else "
        + "enum export extends false finally for from function get if implements import in infer instanceof interface is "
        + "keyof let module namespace never new null of override private protected public readonly return satisfies set "
        + "static super switch this throw true try type typeof undefined unique unknown var void while with yield",
        types: "string number boolean object symbol bigint")
    static let go = code("Go", quotes: "\"'`", multiline: "`", keywords:
        "break case chan const continue default defer else fallthrough for func go goto if import interface map package "
        + "range return select struct switch type var true false nil iota",
        types: "bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 "
            + "uint16 uint32 uint64 uintptr any")
    static let rust = code("Rust", quotes: "\"", multiline: "\"", keywords:
        "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut "
        + "pub ref return self Self static struct super trait true type unsafe use where while",
        types: "bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize")
    static let python = code("Python", line: ["#"], block: [], triple: true, keywords:
        "and as assert async await break case class continue def del elif else except False finally for from global if "
        + "import in is lambda match None nonlocal not or pass raise return self True try while with yield",
        types: "bool bytes dict float frozenset int list object set str tuple")
    static let ruby = code("Ruby", line: ["#"], block: [("=begin", "=end")], multiline: "\"'", keywords:
        "alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or "
        + "redo require require_relative rescue retry return self super then true undef unless until when while yield "
        + "attr_accessor attr_reader attr_writer private protected public")
    static let php = code("PHP", line: ["//", "#"], multiline: "\"'", keywords:
        "abstract and array as break callable case catch class clone const continue declare default do echo else elseif "
        + "empty enum extends false final finally fn for foreach function global if implements include include_once "
        + "instanceof interface isset list match namespace new null or print private protected public readonly require "
        + "require_once return static switch throw trait true try unset use var while xor yield",
        types: "bool float int mixed string void iterable object", ignoreCase: true, sigils: true)
    static let csharp = code("C#", keywords:
        "abstract as async await base break case catch checked class const continue default delegate do else enum event "
        + "explicit extern false finally fixed for foreach get goto if implicit in init interface internal is lock "
        + "namespace new null operator out override params partial private protected public readonly record ref return "
        + "sealed set sizeof stackalloc static struct switch this throw true try typeof unchecked unsafe using var virtual "
        + "volatile when where while yield",
        types: "bool byte char decimal double dynamic float int long object sbyte short string uint ulong ushort void",
        preprocessor: true)
    static let shell = code("Shell", line: ["#"], block: [], multiline: "\"'", keywords:
        "if then else elif fi for while until do done case esac in function select time return exit break continue local "
        + "export readonly declare typeset unset shift source alias echo printf read cd set eval exec trap test true false",
        capitalTypes: false, sigils: true)
    static let sql = code("SQL", line: ["--"], quotes: "'\"", multiline: "'", keywords:
        "add all alter and as asc begin between by cascade case check column commit constraint create cross database "
        + "default delete desc distinct drop else end exists false foreign from full function group having if in index "
        + "inner insert intersect into is join key left like limit not null offset on or order outer primary procedure "
        + "references returning right rollback select set table then to transaction trigger true truncate union unique "
        + "update using values view when where with",
        types: "bigint bit blob boolean char date datetime decimal double float int integer json jsonb numeric real "
            + "serial smallint text time timestamp uuid varchar", ignoreCase: true, capitalTypes: false)
    static let lua = code("Lua", line: ["--"], block: [("--[[", "]]")], keywords:
        "and break do else elseif end false for function goto if in local nil not or repeat return then true until while",
        capitalTypes: false)
    static let perl = code("Perl", line: ["#"], block: [], multiline: "\"'", keywords:
        "and cmp continue do else elsif eq for foreach ge gt if last le local lt my ne next no not or our package redo "
        + "require return sub unless until use while xor print", capitalTypes: false, sigils: true)
    static let dart = code("Dart", triple: true, keywords:
        "abstract as assert async await break case catch class const continue covariant default deferred do dynamic else "
        + "enum export extends extension external factory false final finally for get if implements import in interface is "
        + "late library mixin new null on operator part required rethrow return sealed set show static super switch sync "
        + "this throw true try typedef var void when while with yield", types: "bool double int num")
    static let scala = code("Scala", triple: true, keywords:
        "abstract case catch class def do else enum export extends extension false final finally for given if implicit "
        + "import lazy match new null object override package private protected return sealed super then this throw trait "
        + "true try type using val var while with yield")
    static let groovy = code("Groovy", triple: true, keywords:
        "abstract as assert break case catch class const continue def default do else enum extends false final finally for "
        + "if implements import in instanceof interface new null package private protected public return static super "
        + "switch this throw throws trait true try var while",
        types: "boolean byte char double float int long short void")
    static let r = code("R", line: ["#"], block: [], keywords:
        "if else repeat while function for next break in TRUE FALSE NULL NA Inf NaN library require return",
        capitalTypes: false)
    static let hcl = code("Terraform", line: ["#", "//"], quotes: "\"", keywords:
        "resource variable module output provider data locals terraform backend required_providers dynamic for_each count "
        + "depends_on lifecycle for in if else true false null", types: "string number bool list map set object tuple any",
        capitalTypes: false)
    static let dockerfile = code("Dockerfile", line: ["#"], block: [], keywords:
        "FROM AS RUN CMD LABEL MAINTAINER EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL "
        + "HEALTHCHECK SHELL", capitalTypes: false, sigils: true)
    static let makefile = code("Makefile", line: ["#"], block: [], keywords:
        "include define endef ifdef ifndef ifeq ifneq else endif export unexport override vpath .PHONY",
        capitalTypes: false, sigils: true)
    static let json = SyntaxLanguage(name: "JSON", style: .json, lineComments: ["//"], blockComments: [("/*", "*/")],
                                     keywords: ["true", "false", "null"], capitalTypes: false)
    static let xml = SyntaxLanguage(name: "XML", style: .markup)
    static let html = SyntaxLanguage(name: "HTML", style: .markup)
    static let yaml = SyntaxLanguage(name: "YAML", style: .yaml)
    static let ini = SyntaxLanguage(name: "Configuration", style: .ini)
    static let diff = SyntaxLanguage(name: "Diff", style: .diff)
    static let markdown = SyntaxLanguage(name: "Markdown", style: .markdown)
    static let css = SyntaxLanguage(name: "CSS", style: .css, lineComments: ["//"], blockComments: [("/*", "*/")],
                                    quotes: "\"'")

    private static let byExtension: [String: SyntaxLanguage] = {
        var map: [String: SyntaxLanguage] = [:]
        func add(_ language: SyntaxLanguage, _ extensions: String) {
            for ext in extensions.split(separator: " ") { map[String(ext)] = language }
        }
        add(swift, "swift")
        add(c, "c h")
        add(cpp, "cpp cc cxx hpp hh hxx ino")
        add(objc, "m mm")
        add(java, "java")
        add(kotlin, "kt kts")
        add(javascript, "js mjs cjs jsx")
        add(typescript, "ts tsx mts cts")
        add(go, "go")
        add(rust, "rs")
        add(python, "py pyw pyi")
        add(ruby, "rb rake gemspec podspec")
        add(php, "php phtml")
        add(csharp, "cs csx")
        add(shell, "sh bash zsh fish ksh command")
        add(sql, "sql ddl dml psql")
        add(lua, "lua")
        add(perl, "pl pm")
        add(dart, "dart")
        add(scala, "scala sc")
        add(groovy, "groovy gradle")
        add(r, "r")
        add(hcl, "tf tfvars hcl")
        add(json, "json jsonc json5 geojson webmanifest ipynb har map resolved")
        add(xml, "xml plist svg xsd xsl xslt xib storyboard entitlements drawio rss atom pom csproj xcscheme xaml")
        add(html, "html htm xhtml vue")
        add(yaml, "yaml yml")
        add(ini, "ini cfg conf toml properties env editorconfig gitconfig desktop lock")
        add(diff, "diff patch")
        add(markdown, "md markdown mdx")
        add(css, "css scss less sass")
        return map
    }()

    private static let byFileName: [String: SyntaxLanguage] = [
        "dockerfile": dockerfile, "containerfile": dockerfile, "makefile": makefile, "gnumakefile": makefile,
        "gemfile": ruby, "rakefile": ruby, "podfile": ruby, "fastfile": ruby, "brewfile": ruby,
        "package.swift": swift, ".gitconfig": ini, ".editorconfig": ini, ".env": ini, ".npmrc": ini,
        ".zshrc": shell, ".bashrc": shell, ".bash_profile": shell, ".zprofile": shell, ".profile": shell,
        ".gitignore": shell, ".dockerignore": shell, "jenkinsfile": groovy,
    ]

    /// Chooses the language from the file name, or from a `#!` first line.
    public static func detect(fileName: String, firstLine: String = "") -> SyntaxLanguage? {
        let lower = fileName.lowercased()
        if let hit = byFileName[lower] { return hit }
        if lower.hasPrefix("dockerfile.") || lower.hasSuffix(".dockerfile") { return dockerfile }
        if lower.hasPrefix(".env.") { return ini }
        if let dot = lower.lastIndex(of: "."), let hit = byExtension[String(lower[lower.index(after: dot)...])] { return hit }
        if firstLine.hasPrefix("#!") {
            let interpreters: [(String, SyntaxLanguage)] = [
                ("python", python), ("node", javascript), ("ruby", ruby), ("perl", perl), ("php", php), ("lua", lua),
                ("swift", swift), ("sh", shell),
            ]
            return interpreters.first { firstLine.contains($0.0) }?.1
        }
        let start = firstLine.trimmingCharacters(in: .whitespaces)
        if start.hasPrefix("<?xml") || start.hasPrefix("<!DOCTYPE") || start.hasPrefix("<html") { return xml }
        if start.hasPrefix("{") || start.hasPrefix("[{") { return json }
        return nil
    }
}

public enum SyntaxHighlighter {
    public static func tokens(_ text: String, language: SyntaxLanguage) -> [SyntaxToken] {
        var lexer = Lexer(Array(text.utf16), language)
        switch language.style {
        case .code, .json: lexer.code()
        case .markup: lexer.markup()
        case .yaml: lexer.yaml()
        case .ini: lexer.ini()
        case .diff: lexer.diff()
        case .markdown: lexer.markdown()
        case .css: lexer.css()
        }
        return lexer.tokens
    }
}

// MARK: - Lexer

private struct Lexer {
    let u: [UInt16]
    let n: Int
    let language: SyntaxLanguage
    var tokens: [SyntaxToken] = []

    private let lineComments: [[UInt16]]
    private let blockComments: [([UInt16], [UInt16])]
    private let quotes: Set<UInt16>
    private let multilineQuotes: Set<UInt16>

    init(_ units: [UInt16], _ language: SyntaxLanguage) {
        u = units
        n = units.count
        self.language = language
        lineComments = language.lineComments.map { Array($0.utf16) }
        blockComments = language.blockComments.map { (Array($0.0.utf16), Array($0.1.utf16)) }
        quotes = Set(language.quotes.utf16)
        multilineQuotes = Set(language.multilineQuotes.utf16)
        tokens.reserveCapacity(n / 12)
    }

    // Character codes
    private static let newline: UInt16 = 10, space: UInt16 = 32, tab: UInt16 = 9, cr: UInt16 = 13
    private static let hash: UInt16 = 35, backslash: UInt16 = 92, colon: UInt16 = 58, dollar: UInt16 = 36
    private static let dquote: UInt16 = 34, squote: UInt16 = 39, lt: UInt16 = 60, gt: UInt16 = 62, slash: UInt16 = 47

    private mutating func add(_ from: Int, _ to: Int, _ kind: SyntaxKind) {
        let end = min(to, n)
        if end > from { tokens.append(SyntaxToken(range: NSRange(location: from, length: end - from), kind: kind)) }
    }

    private func isSpace(_ c: UInt16) -> Bool { c == Self.space || c == Self.tab || c == Self.cr }
    private func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
    private func isLetter(_ c: UInt16) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c > 127 }
    private func isWord(_ c: UInt16) -> Bool { isLetter(c) || isDigit(c) }

    private func starts(_ i: Int, _ pattern: [UInt16]) -> Bool {
        guard !pattern.isEmpty, i + pattern.count <= n else { return false }
        for k in 0..<pattern.count where u[i + k] != pattern[k] { return false }
        return true
    }

    private func starts(_ i: Int, _ text: String) -> Bool { starts(i, Array(text.utf16)) }

    private func endOfLine(_ i: Int) -> Int {
        var j = i
        while j < n && u[j] != Self.newline { j += 1 }
        return j
    }

    private func find(_ pattern: [UInt16], from i: Int) -> Int? {
        var j = i
        while j + pattern.count <= n {
            if u[j] == pattern[0] && starts(j, pattern) { return j }
            j += 1
        }
        return nil
    }

    private func word(_ from: Int, _ to: Int) -> String {
        String(utf16CodeUnits: Array(u[from..<to]), count: to - from)
    }

    /// End of the string that opens at `i` with the quote `u[i]`.
    private func endOfString(_ i: Int, multiline: Bool) -> Int {
        let quote = u[i]
        var j = i + 1
        while j < n {
            let c = u[j]
            if c == Self.backslash { j += 2; continue }
            if c == quote { return j + 1 }
            if c == Self.newline && !multiline { return j }
            j += 1
        }
        return n
    }

    private func endOfNumber(_ i: Int) -> Int {
        var j = i
        while j < n, isWord(u[j]) || (u[j] == 46 && j + 1 < n && isDigit(u[j + 1])) { j += 1 }
        return j
    }

    private func skipSpaces(_ i: Int, _ end: Int) -> Int {
        var j = i
        while j < end && isSpace(u[j]) { j += 1 }
        return j
    }

    /// Calls `body` with the bounds of every line, without its line break.
    private mutating func eachLine(_ body: (inout Lexer, Int, Int) -> Void) {
        var start = 0
        while start <= n {
            let end = endOfLine(start)
            if end > start { body(&self, start, end) }
            start = end + 1
        }
    }

    // MARK: Programming languages and JSON

    mutating func code() {
        var i = 0
        var lineStart = true
        let triple: [[UInt16]] = language.tripleQuotes ? [Array("\"\"\"".utf16), Array("'''".utf16)] : []
        scan: while i < n {
            let c = u[i]
            if c == Self.newline { lineStart = true; i += 1; continue }
            if isSpace(c) { i += 1; continue }
            let first = lineStart
            lineStart = false

            if first && language.preprocessor && c == Self.hash {
                let end = endOfLine(i)
                add(i, end, .meta)
                i = end
                continue
            }
            for (open, close) in blockComments where starts(i, open) {
                let end = find(close, from: i + open.count).map { $0 + close.count } ?? n
                add(i, end, .comment)
                i = end
                continue scan
            }
            for marker in lineComments where starts(i, marker) {
                // A lone # counts only at the start of a word, so `$#` and `a#b` stay untouched.
                if marker.count == 1, marker[0] == Self.hash, i > 0, !isSpace(u[i - 1]), u[i - 1] != Self.newline { break }
                let end = endOfLine(i)
                add(i, end, .comment)
                i = end
                continue scan
            }
            for marker in triple where starts(i, marker) {
                let end = find(marker, from: i + 3).map { $0 + 3 } ?? n
                add(i, end, .string)
                i = end
                continue scan
            }
            if quotes.contains(c) {
                let end = endOfString(i, multiline: multilineQuotes.contains(c))
                var kind = SyntaxKind.string
                if language.style == .json {
                    let next = skipSpaces(end, n)
                    if next < n && u[next] == Self.colon { kind = .key }
                }
                add(i, end, kind)
                i = end
                continue
            }
            if isDigit(c) {
                let end = endOfNumber(i)
                add(i, end, .number)
                i = end
                continue
            }
            if language.sigils && c == Self.dollar && i + 1 < n {
                var j = i + 1
                if u[j] == 123 || u[j] == 40 {  // ${name} or $(name)
                    let close: UInt16 = u[j] == 123 ? 125 : 41
                    while j < n && u[j] != close && u[j] != Self.newline { j += 1 }
                    j = min(j + 1, n)
                } else {
                    while j < n && isWord(u[j]) { j += 1 }
                }
                if j > i + 1 { add(i, j, .type) }
                i = max(j, i + 1)
                continue
            }
            if c == 64 && language.style == .code && i + 1 < n && isLetter(u[i + 1]) {  // @annotation
                var j = i + 1
                while j < n && isWord(u[j]) { j += 1 }
                add(i, j, .meta)
                i = j
                continue
            }
            if isLetter(c) {
                var j = i + 1
                while j < n && isWord(u[j]) { j += 1 }
                if c < 128 {
                    let text = word(i, j)
                    let lookup = language.ignoreCase ? text.lowercased() : text
                    if language.keywords.contains(lookup) {
                        add(i, j, .keyword)
                    } else if language.types.contains(lookup) {
                        add(i, j, .type)
                    } else if language.capitalTypes, c >= 65, c <= 90, j - i > 1,
                              u[(i + 1)..<j].contains(where: { $0 >= 97 && $0 <= 122 }) {
                        add(i, j, .type)
                    }
                }
                i = j
                continue
            }
            i += 1
        }
    }

    // MARK: XML and HTML

    mutating func markup() {
        var i = 0
        func nameEnd(_ from: Int, _ lexer: Lexer) -> Int {
            var j = from
            while j < lexer.n, lexer.isWord(lexer.u[j]) || lexer.u[j] == 58 || lexer.u[j] == 45 || lexer.u[j] == 46 { j += 1 }
            return j
        }
        while i < n {
            let c = u[i]
            if c == 38 {  // &entity;
                var j = i + 1
                while j < n && j - i < 12 && (isWord(u[j]) || u[j] == Self.hash) { j += 1 }
                if j < n && u[j] == 59 && j > i + 1 { add(i, j + 1, .number); i = j + 1 } else { i += 1 }
                continue
            }
            guard c == Self.lt else { i += 1; continue }
            if starts(i, "<!--") {
                let end = find(Array("-->".utf16), from: i + 4).map { $0 + 3 } ?? n
                add(i, end, .comment)
                i = end
            } else if starts(i, "<![CDATA[") {
                let end = find(Array("]]>".utf16), from: i + 9).map { $0 + 3 } ?? n
                add(i, end, .string)
                i = end
            } else if starts(i, "<?") {
                let end = find(Array("?>".utf16), from: i + 2).map { $0 + 2 } ?? n
                add(i, end, .meta)
                i = end
            } else if starts(i, "<!") {
                let end = find([Self.gt], from: i + 2).map { $0 + 1 } ?? n
                add(i, end, .meta)
                i = end
            } else {
                var j = i + 1
                if j < n && u[j] == Self.slash { j += 1 }
                let end = nameEnd(j, self)
                guard end > j else { i += 1; continue }
                add(i, end, .tag)
                j = end
                while j < n && u[j] != Self.gt && u[j] != Self.lt {
                    if u[j] == Self.dquote || u[j] == Self.squote {
                        let close = endOfString(j, multiline: true)
                        add(j, close, .string)
                        j = close
                    } else if isLetter(u[j]) {
                        let close = nameEnd(j, self)
                        add(j, close, .attribute)
                        j = close
                    } else {
                        j += 1
                    }
                }
                if j < n && u[j] == Self.gt {
                    let from = j > 0 && u[j - 1] == Self.slash ? j - 1 : j
                    add(from, j + 1, .tag)
                    j += 1
                }
                i = j
            }
        }
    }

    // MARK: Line-based formats

    /// Colours a value: quoted strings, a comment after ` #`, numbers and true/false/null.
    private mutating func value(_ from: Int, _ end: Int, comments: Set<UInt16>) {
        var i = skipSpaces(from, end)
        let start = i
        var plain = true
        while i < end {
            let c = u[i]
            if c == Self.dquote || c == Self.squote {
                let close = min(endOfString(i, multiline: false), end)
                add(i, close, .string)
                i = close
                plain = false
            } else if comments.contains(c) && (i == start || isSpace(u[i - 1])) {
                add(i, end, .comment)
                break
            } else {
                i += 1
            }
        }
        guard plain else { return }
        var last = min(i, end)
        while last > start && isSpace(u[last - 1]) { last -= 1 }
        guard last > start else { return }
        let text = word(start, last)
        if ["true", "false", "null", "yes", "no", "on", "off", "~"].contains(text.lowercased()) {
            add(start, last, .keyword)
        } else if Double(text) != nil {
            add(start, last, .number)
        }
    }

    mutating func yaml() {
        eachLine { lexer, start, end in
            var i = lexer.skipSpaces(start, end)
            if i == end { return }
            if lexer.u[i] == Self.hash { lexer.add(i, end, .comment); return }
            if lexer.starts(i, "---") || lexer.starts(i, "...") { lexer.add(i, end, .meta); return }
            while i + 1 < end && lexer.u[i] == 45 && lexer.isSpace(lexer.u[i + 1]) {  // "- " list markers
                i = lexer.skipSpaces(i + 1, end)
            }
            if i < end, lexer.u[i] != Self.dquote, lexer.u[i] != Self.squote {
                var j = i
                while j < end {
                    let c = lexer.u[j]
                    if c == Self.colon && (j + 1 == end || lexer.isSpace(lexer.u[j + 1])) {
                        lexer.add(i, j, .key)
                        i = j + 1
                        break
                    }
                    if c == Self.hash && j > i && lexer.isSpace(lexer.u[j - 1]) { break }
                    if c == Self.dquote || c == Self.squote || c == 123 || c == 91 { break }
                    j += 1
                }
            }
            lexer.value(i, end, comments: [Self.hash])
        }
    }

    mutating func ini() {
        eachLine { lexer, start, end in
            let i = lexer.skipSpaces(start, end)
            if i == end { return }
            let c = lexer.u[i]
            if c == Self.hash || c == 59 { lexer.add(i, end, .comment); return }
            if c == 91 { lexer.add(i, end, .tag); return }  // [section]
            var j = i
            while j < end && lexer.u[j] != 61 && lexer.u[j] != Self.colon { j += 1 }
            guard j < end else { return }
            var keyEnd = j
            while keyEnd > i && lexer.isSpace(lexer.u[keyEnd - 1]) { keyEnd -= 1 }
            lexer.add(i, keyEnd, .key)
            lexer.value(j + 1, end, comments: [Self.hash])
        }
    }

    mutating func diff() {
        eachLine { lexer, start, end in
            if lexer.starts(start, "+++") || lexer.starts(start, "---") || lexer.starts(start, "diff ")
                || lexer.starts(start, "index ") {
                lexer.add(start, end, .meta)
            } else if lexer.starts(start, "@@") {
                lexer.add(start, end, .keyword)
            } else if lexer.u[start] == 43 {
                lexer.add(start, end, .added)
            } else if lexer.u[start] == 45 {
                lexer.add(start, end, .removed)
            }
        }
    }

    mutating func markdown() {
        var inFence = false
        eachLine { lexer, start, end in
            let i = lexer.skipSpaces(start, end)
            if i == end { return }
            if lexer.starts(i, "```") || lexer.starts(i, "~~~") {
                inFence.toggle()
                lexer.add(start, end, .string)
                return
            }
            if inFence { lexer.add(start, end, .string); return }
            let c = lexer.u[i]
            if c == Self.hash { lexer.add(i, end, .heading); return }
            if c == Self.gt { lexer.add(i, end, .comment); return }
            var j = i
            if (c == 45 || c == 42 || c == 43) && i + 1 < end && lexer.isSpace(lexer.u[i + 1]) {
                lexer.add(i, i + 1, .keyword)
                j = i + 1
            } else if lexer.isDigit(c) {
                var k = i
                while k < end && lexer.isDigit(lexer.u[k]) { k += 1 }
                if k < end && lexer.u[k] == 46 { lexer.add(i, k + 1, .keyword); j = k + 1 }
            }
            while j < end {
                if lexer.u[j] == 96 {  // `inline code`
                    var k = j + 1
                    while k < end && lexer.u[k] != 96 { k += 1 }
                    if k < end { lexer.add(j, k + 1, .string); j = k + 1; continue }
                } else if lexer.u[j] == 93 && j + 1 < end && lexer.u[j + 1] == 40 {  // ](link)
                    var k = j + 2
                    while k < end && lexer.u[k] != 41 { k += 1 }
                    lexer.add(j + 2, k, .attribute)
                    j = k
                    continue
                }
                j += 1
            }
        }
    }

    // MARK: CSS

    mutating func css() {
        var i = 0
        var depth = 0
        let open = Array("/*".utf16), close = Array("*/".utf16)
        func nameEnd(_ from: Int, _ lexer: Lexer) -> Int {
            var j = from
            while j < lexer.n, lexer.isWord(lexer.u[j]) || lexer.u[j] == 45 { j += 1 }
            return j
        }
        while i < n {
            let c = u[i]
            if starts(i, open) {
                let end = find(close, from: i + 2).map { $0 + 2 } ?? n
                add(i, end, .comment)
                i = end
            } else if c == Self.slash && i + 1 < n && u[i + 1] == Self.slash && (i == 0 || u[i - 1] != Self.colon) {
                let end = endOfLine(i)
                add(i, end, .comment)
                i = end
            } else if c == Self.dquote || c == Self.squote {
                let end = endOfString(i, multiline: false)
                add(i, end, .string)
                i = end
            } else if c == 123 {
                depth += 1; i += 1
            } else if c == 125 {
                depth = max(depth - 1, 0); i += 1
            } else if c == 64 || c == Self.dollar {  // @media, $variable
                let end = nameEnd(i + 1, self)
                add(i, end, c == 64 ? .keyword : .type)
                i = max(end, i + 1)
            } else if c == Self.hash && depth > 0 {
                let end = nameEnd(i + 1, self)
                add(i, end, .number)
                i = max(end, i + 1)
            } else if isDigit(c) && (i == 0 || !isWord(u[i - 1])) {
                var end = endOfNumber(i)
                if end < n && u[end] == 37 { end += 1 }
                add(i, end, .number)
                i = end
            } else if isLetter(c) || c == 45 || c == 46 || c == Self.hash {
                let end = nameEnd(i + 1, self)
                let next = skipSpaces(end, n)
                if depth == 0 {
                    add(i, end, .tag)
                } else if next < n && u[next] == Self.colon && (isLetter(c) || c == 45) {
                    add(i, end, .key)
                }
                i = max(end, i + 1)
            } else {
                i += 1
            }
        }
    }
}
