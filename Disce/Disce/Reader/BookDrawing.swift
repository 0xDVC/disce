import AppKit
import WebKit

/// Draws one of a book's SVG files with WebKit, off screen, into a picture sharp at any size.
final class BookDrawing: NSObject, WKNavigationDelegate {
    static func isDrawing(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "svg" }
    private var loaded: CheckedContinuation<Bool, Never>?

    func draw(_ path: String, scheme: BookSchemeHandler) async -> NSImage? {
        var at = URLComponents()
        (at.scheme, at.host, at.path) = ("book", "local", "/" + path)
        guard let url = at.url else { return nil }
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(scheme, forURLScheme: "book")
        // As on the page, nothing the book brings runs, or reaches the network.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        guard let rules = await BookSchemeHandler.offline.value else { return nil }
        config.userContentController.add(rules)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 800), configuration: config)
        web.navigationDelegate = self
        // Its ink only, to lie on a page of any colour.
        web.setValue(false, forKey: "drawsBackground")
        // One that never finishes loading doesn't keep the figure's menu, or a question about it, waiting.
        let limit = Task { try? await Task.sleep(for: .seconds(3)); finish(false) }
        defer { limit.cancel() }
        guard await withCheckedContinuation({ loaded = $0; web.load(URLRequest(url: url)) }) else { return nil }
        let size = try? await web.callAsyncJavaScript("""
            const r = document.documentElement, b = r.viewBox && r.viewBox.baseVal, q = r.getBoundingClientRect();
            return b && b.width && b.height ? [b.width, b.height] : [q.width, q.height];
            """, contentWorld: .defaultClient) as? [Double]
        guard let size, size[0] > 0, size[1] > 0 else { return nil }
        web.frame.size = CGSize(width: size[0], height: size[1])
        let page = WKPDFConfiguration()
        page.rect = web.bounds
        return try? await NSImage(data: web.pdf(configuration: page))
    }

    private func finish(_ ok: Bool) { loaded?.resume(returning: ok); loaded = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }
}

extension NSImage {
    /// Made of lines rather than pixels, as `BookDrawing` draws.
    var isDrawing: Bool { representations.first is NSPDFImageRep }
}
