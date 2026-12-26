import BookKit
import Foundation
import WebKit

/// Serves the book's files to the web view at book://local/<path>, straight from the EPUB in memory.
final class BookSchemeHandler: NSObject, WKURLSchemeHandler {
    /// None yet for the page kept ready for the next book, which asks only for `BookWebView.sample`.
    var book: EPUBBook?
    init(book: EPUBBook?) { self.book = book }

    /// For every web view that shows a book's files: refuses every address but theirs. A picture, a font, a redirect or
    /// even a hint to connect early would tell a server when the page is read.
    static let offline = Task { @MainActor in
        let rules = """
            [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
             {"trigger": {"url-filter": "^book:"}, "action": {"type": "ignore-previous-rules"}},
             {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}},
             {"trigger": {"url-filter": "^about:"}, "action": {"type": "ignore-previous-rules"}}]
            """
        return await withCheckedContinuation { done in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "offline", encodedContentRuleList: rules) { list, _ in
                done.resume(returning: list)
            }
        }
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.bookPath
        guard let data = book.map({ $0.data(path) }) ?? Data(BookWebView.sample.utf8) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let types = ["xhtml": "application/xhtml+xml", "html": "text/html", "htm": "text/html", "css": "text/css",
                     "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "svg": "image/svg+xml",
                     "otf": "font/otf", "ttf": "font/ttf", "woff": "font/woff", "woff2": "font/woff2", "js": "text/javascript"]
        let ext = (path as NSString).pathExtension.lowercased()
        task.didReceive(URLResponse(url: url, mimeType: book == nil ? "application/xhtml+xml" : types[ext] ?? "application/octet-stream",
                                    expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

extension URL {
    /// The file in the book a `book://local/<path>` URL names.
    var bookPath: String { String(path(percentEncoded: false).dropFirst()) }

    /// Whether a link in a book or PDF may be handed to the Mac: a web page or an email. A book is a file from
    /// anywhere, and one click on any other kind could open an app or a file on the Mac, or a share on someone's server.
    var opensOutside: Bool { ["http", "https", "mailto"].contains(scheme?.lowercased()) }
}
