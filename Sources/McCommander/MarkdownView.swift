import AppKit
import McCommanderCore
import UniformTypeIdentifiers
import WebKit

/// Shows a Markdown file the way it is meant to be read: headings, lists, tables, code blocks and pictures.
///
/// The page runs no scripts and loads nothing from the network. Pictures are read from the Mac only, through
/// `MarkdownSource`. A link to a web page opens in the browser; a link to another Markdown file opens here.
final class MarkdownView: NSView, WKNavigationDelegate {
    /// Larger files are cut off here; the text mode of the viewer shows more.
    static let limit = 4 * 1024 * 1024

    private let source = MarkdownSource()
    private let webView: WKWebView
    private(set) var url: URL?
    /// True when the file was larger than `limit` and only its start is shown.
    private(set) var isCutOff = false

    override init(frame: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(source, forURLScheme: MarkdownSource.scheme)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: configuration)
        super.init(frame: frame)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.width, .height]
        // No white flash before the page is drawn in dark appearance.
        webView.setValue(false, forKey: "drawsBackground")
        addSubview(webView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The view that takes the keyboard, for scrolling with the arrow keys.
    var keyView: NSView { webView }

    func show(_ url: URL) {
        self.url = url
        var data = Data()
        if let handle = try? FileHandle(forReadingFrom: url) {
            data = (try? handle.read(upToCount: Self.limit + 1)) ?? Data()
            try? handle.close()
        }
        isCutOff = data.count > Self.limit
        let text = String(decoding: data.prefix(Self.limit), as: UTF8.self)
        let page = Markdown.page(text, title: url.lastPathComponent, pictureSource: MarkdownSource.scheme + ":")
        source.path = url.path
        source.page = Data(page.utf8)
        webView.load(URLRequest(url: MarkdownSource.address(of: url.path)))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.navigationType == .linkActivated, let target = navigationAction.request.url else {
            return decisionHandler(.allow)
        }
        if target.scheme == MarkdownSource.scheme {
            // A link inside this page, such as an entry of the table of contents.
            if target.path == source.path { return decisionHandler(.allow) }
            decisionHandler(.cancel)
            let file = URL(fileURLWithPath: target.path)
            if Markdown.isMarkdown(fileName: file.lastPathComponent), FileManager.default.fileExists(atPath: file.path) {
                show(file)
            } else {
                NSSound.beep()
            }
            return
        }
        decisionHandler(.cancel)
        if ["http", "https", "mailto"].contains(target.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(target) }
    }
}

/// Gives the web view the page and the pictures next to it, so that nothing is written to disk and the web
/// view needs no access to the Mac's files itself.
final class MarkdownSource: NSObject, WKURLSchemeHandler {
    static let scheme = "mcc-md"
    var path = ""
    var page = Data()

    static func address(of path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "local"
        parts.path = path
        return parts.url ?? URL(string: scheme + "://local/")!
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        var data = page
        var type = "text/html"
        if url.path != path {
            // Anything else the page asks for is a picture; other files are not handed out.
            let file = URL(fileURLWithPath: url.path)
            guard let kind = UTType(filenameExtension: file.pathExtension), kind.conforms(to: .image),
                  let content = try? Data(contentsOf: file) else {
                return task.didFailWithError(URLError(.fileDoesNotExist))
            }
            data = content
            type = kind.preferredMIMEType ?? "application/octet-stream"
        }
        task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count,
                                    textEncodingName: type == "text/html" ? "utf-8" : nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
