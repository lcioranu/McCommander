import AppKit
import McCommanderCore
import UniformTypeIdentifiers
import WebKit

/// Shows a file as a formatted page instead of as its source: a Markdown file with headings, lists, tables,
/// code blocks and pictures, or a draw.io diagram as the drawing.
///
/// The page loads nothing from the network. A Markdown page runs no scripts; a diagram page runs only the
/// draw.io viewer that comes with the app. Pictures are read from the Mac only, through `PageSource`. A link
/// to a web page opens in the browser; a link to another Markdown file opens here.
final class PageView: NSView, WKNavigationDelegate {
    /// Larger files are cut off here; the text mode of the viewer shows more.
    static let limit = 4 * 1024 * 1024

    private let source = PageSource()
    private let webView: WKWebView
    private(set) var url: URL?
    /// True when the file was larger than `limit` and only its start is shown.
    private(set) var isCutOff = false
    /// Called with every file that is shown, also one reached through a link in the page.
    var onShow: ((URL) -> Void)?

    /// "Markdown" or "Diagram" when this view can show the file, nil when it cannot.
    static func kind(of url: URL) -> String? {
        guard url.isFileURL else { return nil }
        if Markdown.isMarkdown(fileName: url.lastPathComponent) { return "Markdown" }
        if DiagramPage.isDiagram(fileName: url.lastPathComponent), PageSource.diagramViewer != nil { return "Diagram" }
        return nil
    }

    override init(frame: NSRect) {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(source, forURLScheme: PageSource.scheme)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: configuration)
        super.init(frame: frame)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.width, .height]
        // No white flash before the page is drawn in dark appearance.
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = true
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
        let from = PageSource.scheme + ":"
        let page: String
        if Self.kind(of: url) == "Diagram" {
            source.runsViewer = true
            page = DiagramPage.page(xml: text, title: url.lastPathComponent, source: from, script: PageSource.viewerPath)
        } else {
            source.runsViewer = false
            page = Markdown.page(text, title: url.lastPathComponent, pictureSource: from)
        }
        source.path = url.path
        source.page = Data(page.utf8)
        webView.magnification = 1
        webView.load(URLRequest(url: PageSource.address(of: url.path)))
        onShow?(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        // Scripts run only in a diagram page, where the one script is the viewer from the app itself.
        preferences.allowsContentJavaScript = source.runsViewer
        guard let target = navigationAction.request.url else { return decisionHandler(.cancel, preferences) }
        let opensThisPage = target.scheme == PageSource.scheme && target.path == source.path
        if navigationAction.navigationType != .linkActivated {
            // The page itself, or a jump inside it. A script cannot send the view anywhere else.
            return decisionHandler(opensThisPage ? .allow : .cancel, preferences)
        }
        if opensThisPage { return decisionHandler(.allow, preferences) }
        decisionHandler(.cancel, preferences)
        if target.scheme == PageSource.scheme {
            let file = URL(fileURLWithPath: target.path)
            if Self.kind(of: file) != nil, FileManager.default.fileExists(atPath: file.path) {
                show(file)
            } else {
                NSSound.beep()
            }
        } else if ["http", "https", "mailto"].contains(target.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(target)
        }
    }
}

/// Gives the web view the page, the pictures next to it and the diagram viewer, so that nothing is written
/// to disk and the web view needs no access to the Mac's files itself.
final class PageSource: NSObject, WKURLSchemeHandler {
    static let scheme = "mcc-page"
    /// The address of the diagram viewer inside a page. No file on a Mac has this path.
    static let viewerPath = "/.mccommander/drawio-viewer.min.js"
    var path = ""
    var page = Data()
    var runsViewer = false

    /// draw.io's viewer script: in the app, or in the source folder when the program is run from a build folder.
    static let diagramViewer: URL? = {
        let name = "drawio-viewer.min.js"
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL { candidates.append(resources.appendingPathComponent(name)) }
        var folder = Bundle.main.bundleURL
        for _ in 0..<4 {
            folder = folder.deletingLastPathComponent()
            candidates.append(folder.appendingPathComponent("App/Resources/" + name))
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }()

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
        if url.path == Self.viewerPath {
            guard runsViewer, let viewer = Self.diagramViewer, let script = try? Data(contentsOf: viewer) else {
                return task.didFailWithError(URLError(.fileDoesNotExist))
            }
            data = script
            type = "text/javascript"
        } else if url.path != path {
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
                                    textEncodingName: type == "text/html" || type == "text/javascript" ? "utf-8" : nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
