import AppKit
import WebKit

/// Runs a figure's script before anyone sees it, in a web view of its own: the same engine the pane uses, with no
/// network, in a process of its own, so a script that never ends is dropped instead of hanging Disce. The kit's check
/// (`assets/check.js`) runs it through every phase at the pane's narrowest and widest and lists what is wrong: a
/// missing field, a hint at the right answer, a drawing that throws, writes NaN, doesn't parse or never moves, values
/// on top of each other, a name with no clear spot, or words over their length. An empty list passes.
@MainActor
final class FigureCheck: NSObject, WKNavigationDelegate {
    private var loaded: CheckedContinuation<Void, Never>?

    static func problems(_ script: String, limit: TimeInterval = 10) async -> [String] {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        guard let rules = await BookSchemeHandler.offline.value else { return ["The check couldn\u{2019}t start."] }
        config.userContentController.add(rules)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
        let check = FigureCheck()
        web.navigationDelegate = check
        await withCheckedContinuation { c in
            check.loaded = c
            web.loadHTMLString(FigureKit.checkPage, baseURL: nil)
        }
        return await withCheckedContinuation { c in
            let once = Once(c)
            web.callAsyncJavaScript("return DisceCheck(script)", arguments: ["script": script], in: nil, in: .page) { result in
                switch result {
                case .success(let v): once.resume(v as? [String] ?? ["The check returned nothing."])
                case .failure(let e): once.resume(["The script fails: \(e.localizedDescription)"])
                }
            }
            // The web view goes with this closure, and its process with it.
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [web] in
                once.resume(["The script runs past \(Int(limit)) seconds."])
                web.stopLoading()
            }
        }
    }

    private func finished() { loaded?.resume(); loaded = nil }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        FigureKit.ownPage(action)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finished() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finished() }

    /// Resumes its continuation once: with the check's answer or the timeout, whichever comes first.
    private final class Once {
        private var c: CheckedContinuation<[String], Never>?
        init(_ c: CheckedContinuation<[String], Never>) { self.c = c }
        func resume(_ v: [String]) { c?.resume(returning: v); c = nil }
    }
}

/// A figure as a reader sees it at its question and at its end, for the look-back to hold its captions against. It's
/// drawn in a web view with no window, which gets no animation frames, so the page plays as it does with Reduce Motion
/// on: the answer runs straight to the end, each step lands at once, and nothing fades in.
@MainActor
final class FigureShots: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    nonisolated struct Shots: Sendable {
        let ask: String
        /// The captions in between: the run's own and each moment it holds on, or each step's.
        let run: [String]
        let done: String
        /// PNGs at the question and at the end.
        let pictures: [Data]
    }

    private static let still = """
        const media = window.matchMedia.bind(window)
        window.matchMedia = (q) => q.includes('prefers-reduced-motion')
            ? { matches: true, media: q, onchange: null, addListener() {}, removeListener() {}, addEventListener() {}, removeEventListener() {} }
            : media(q)
        document.addEventListener('DOMContentLoaded', () => document.head.append(Object.assign(document.createElement('style'),
            { textContent: '*, *::before, *::after { animation: none !important; transition: none !important; }' })))
        """

    private var loaded: CheckedContinuation<Void, Never>?

    static func take(_ s: ShowMe) async -> Shots? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        guard let rules = await BookSchemeHandler.offline.value else { return nil }
        config.userContentController.add(rules)
        let shots = FigureShots()
        config.userContentController.add(shots, name: "showMe")
        config.userContentController.addUserScript(WKUserScript(source: still, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // The pane's width, and short, so each picture is as tall as the panel and no taller.
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 440, height: 300), configuration: config)
        web.navigationDelegate = shots
        await withCheckedContinuation { c in
            shots.loaded = c
            web.loadHTMLString(FigureKit.page(s, theme: "paper"), baseURL: nil)
        }
        struct Asked: Decodable { let ask: String; let run: [String]; let right: Int }
        let read = """
            const f = (new Function('P', script))(DisceParts)
            return JSON.stringify({ ask: document.querySelector('.fig-caption')?.innerText.trim() ?? '', right: f.right,
              run: (Array.isArray(f.steps) ? f.steps.map((s) => s.say) : [f.runSay, ...f.holds.map((h) => h.say)]).filter((s) => s) })
            """
        let play = """
            const q = (s) => document.querySelector(s)
            q(`.fig-choice[data-i="${right}"]`).click()
            q('[data-act=check]').click()
            for (let i = 0; i < 12 && !q('[data-act=continue]'); i++) q('[data-act=next]')?.click()
            return q('.fig-caption')?.innerText.trim() ?? ''
            """
        guard let json = try? await web.callAsyncJavaScript(read, arguments: ["script": s.script], contentWorld: .page) as? String,
              let asked = try? JSONDecoder().decode(Asked.self, from: Data(json.utf8)),
              let first = await picture(web),
              let done = try? await web.callAsyncJavaScript(play, arguments: ["right": asked.right], contentWorld: .page) as? String,
              let last = await picture(web)
        else { return nil }
        return Shots(ask: asked.ask, run: asked.run, done: done, pictures: [first, last])
    }

    /// The whole panel, however tall it has grown.
    private static func picture(_ web: WKWebView) async -> Data? {
        let h = (try? await web.evaluateJavaScript("document.documentElement.scrollHeight")) as? Double ?? 300
        web.frame.size.height = h
        try? await Task.sleep(for: .milliseconds(200))
        let image = try? await web.takeSnapshot(configuration: nil)
        return image?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?.resume(); loaded = nil }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        FigureKit.ownPage(action)
    }
    /// The page tells its host about each answer; nobody here needs them.
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {}
}
