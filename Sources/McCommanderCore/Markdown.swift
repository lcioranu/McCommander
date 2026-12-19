import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Turns Markdown into a web page, for the preview panel and the viewer.
///
/// The Markdown is the GitHub kind: tables, task lists, strikethrough, footnotes and links written as plain
/// addresses. HTML inside the Markdown is kept, except the tags that could run code or load other pages.
public enum Markdown {
    public static func isMarkdown(fileName: String) -> Bool {
        ["md", "markdown", "mdown", "mkd"].contains((fileName as NSString).pathExtension.lowercased())
    }

    /// The Markdown as HTML, without the surrounding page.
    public static func html(_ text: String) -> String {
        cmark_gfm_core_extensions_ensure_registered()
        let options = CMARK_OPT_UNSAFE | CMARK_OPT_FOOTNOTES
        guard let parser = cmark_parser_new(options) else { return "" }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist", "tagfilter"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        var text = text
        text.withUTF8 { bytes in
            bytes.withMemoryRebound(to: CChar.self) { cmark_parser_feed(parser, $0.baseAddress, $0.count) }
        }
        guard let document = cmark_parser_finish(parser) else { return "" }
        defer { cmark_node_free(document) }
        guard let rendered = cmark_render_html(document, options, cmark_parser_get_syntax_extensions(parser)) else {
            return ""
        }
        defer { free(rendered) }
        return withHeadingAnchors(String(cString: rendered))
    }

    /// A complete page that follows the light or dark appearance. It loads nothing from the network and runs
    /// no scripts: pictures come only from where the page itself comes from.
    public static func page(_ text: String, title: String, pictureSource: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src \(pictureSource) data:; style-src 'unsafe-inline'">
        <title>\(escape(title))</title>
        <style>\(style)</style>
        </head><body>
        \(html(text))
        </body></html>
        """
    }

    /// Gives every heading the id GitHub gives it, so links such as `#using-it` in a table of contents work.
    static func withHeadingAnchors(_ html: String) -> String {
        guard let pattern = try? NSRegularExpression(pattern: "<h([1-6])>(.*?)</h\\1>", options: [.dotMatchesLineSeparators]) else {
            return html
        }
        let source = html as NSString
        var result = ""
        var position = 0
        var used: [String: Int] = [:]
        for match in pattern.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: position, length: match.range.location - position))
            let level = source.substring(with: match.range(at: 1))
            let inner = source.substring(with: match.range(at: 2))
            var id = slug(inner)
            if let count = used[id] {
                used[id] = count + 1
                id += "-\(count)"
            } else {
                used[id] = 1
            }
            result += "<h\(level) id=\"\(id)\">\(inner)</h\(level)>"
            position = match.range.location + match.range.length
        }
        return result + source.substring(from: position)
    }

    /// "Using <code>it</code> &amp; more!" -> "using-it--more"
    static func slug(_ headingHTML: String) -> String {
        var text = headingHTML.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\""] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        let kept = text.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" || $0 == "_"
        }
        return String(String.UnicodeScalarView(kept)).replacingOccurrences(of: " ", with: "-")
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static let style = """
    :root { color-scheme: light dark; --text: #1f2328; --dim: #59636e; --back: #ffffff; --soft: #f6f8fa;
            --line: #d1d9e0; --link: #0969da; }
    @media (prefers-color-scheme: dark) {
      :root { --text: #e6e6e6; --dim: #9198a1; --back: #1e1e1e; --soft: #2a2a2c; --line: #3d444d; --link: #4493f8; }
    }
    html { background: var(--back); }
    body { font: 14px/1.55 -apple-system, BlinkMacSystemFont, sans-serif; color: var(--text);
           max-width: 880px; margin: 0 auto; padding: 20px 28px 40px; word-wrap: break-word; }
    h1, h2, h3, h4, h5, h6 { margin: 1.4em 0 0.6em; line-height: 1.25; font-weight: 600; }
    h1 { font-size: 1.9em; } h2 { font-size: 1.45em; } h3 { font-size: 1.2em; } h4 { font-size: 1em; }
    h5 { font-size: 0.9em; } h6 { font-size: 0.85em; color: var(--dim); }
    h1, h2 { padding-bottom: 0.3em; border-bottom: 1px solid var(--line); }
    body > :first-child { margin-top: 0; }
    p, ul, ol, blockquote, pre, table, dl { margin: 0 0 1em; }
    a { color: var(--link); text-decoration: none; } a:hover { text-decoration: underline; }
    ul, ol { padding-left: 2em; } li + li { margin-top: 0.2em; } li > p { margin-bottom: 0.4em; }
    li > ul, li > ol { margin-bottom: 0; }
    ul.contains-task-list { list-style: none; padding-left: 1.2em; }
    li.task-list-item input, li > input[type=checkbox] { margin: 0 0.5em 0 0; vertical-align: middle; }
    code, pre { font: 12.5px/1.45 ui-monospace, SFMono-Regular, Menlo, monospace; }
    code { background: var(--soft); padding: 0.15em 0.4em; border-radius: 5px; }
    pre { background: var(--soft); padding: 12px 14px; border-radius: 7px; overflow-x: auto; }
    pre code { background: none; padding: 0; }
    blockquote { padding: 0 1em; color: var(--dim); border-left: 4px solid var(--line); margin-left: 0; }
    table { border-collapse: collapse; display: block; overflow-x: auto; max-width: 100%; }
    th, td { border: 1px solid var(--line); padding: 6px 12px; } th { background: var(--soft); font-weight: 600; }
    img { max-width: 100%; height: auto; }
    hr { border: 0; border-top: 1px solid var(--line); margin: 1.6em 0; }
    kbd { font: 11.5px ui-monospace, Menlo, monospace; padding: 2px 5px; border: 1px solid var(--line);
          border-bottom-width: 2px; border-radius: 5px; background: var(--soft); }
    del { color: var(--dim); }
    .footnotes { font-size: 0.9em; color: var(--dim); border-top: 1px solid var(--line); margin-top: 2em; }
    """
}
