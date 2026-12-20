import Foundation

/// The web page that draws a draw.io diagram, for the preview panel and the viewer.
///
/// The drawing is done by draw.io's own viewer script, which comes with the app. The page may run that script
/// and nothing else, and it cannot reach the network: pictures that a diagram takes from the web stay empty.
public enum DiagramPage {
    public static func isDiagram(fileName: String) -> Bool {
        ["drawio", "dio"].contains((fileName as NSString).pathExtension.lowercased())
    }

    /// `source` is where the page itself comes from (a scheme with its colon), `script` the address of the
    /// viewer script there.
    public static func page(xml: String, title: String, source: String, script: String) -> String {
        let options: [String: Any] = [
            "xml": xml, "nav": true, "resize": true, "lightbox": false, "auto-fit": true, "center": true,
            "toolbar": "pages zoom layers", "toolbar-nohide": true, "border": 12, "dark-mode": "auto",
        ]
        let data = (try? JSONSerialization.data(withJSONObject: options)) ?? Data("{}".utf8)
        let json = Markdown.escape(String(decoding: data, as: UTF8.self))
        let policy = "default-src 'none'; script-src \(source) 'unsafe-inline'; "
            + "style-src 'unsafe-inline'; img-src \(source) data: blob:; font-src data:"
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <title>\(Markdown.escape(title))</title>
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; height: 100%; background: #ffffff; font: 13px -apple-system, sans-serif; }
        @media (prefers-color-scheme: dark) { html, body { background: #1e1e1e; } }
        .mxgraph { max-width: 100%; box-sizing: border-box; }
        </style>
        </head><body>
        <div class="mxgraph" data-mxgraph="\(json)"></div>
        <script src="\(Markdown.escape(script))"></script>
        </body></html>
        """
    }
}
