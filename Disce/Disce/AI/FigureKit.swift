import Foundation
import WebKit

/// The figure kit, the figure skill and its hand-made figures, bundled from `.agents/skills/drawing-disce-figures`:
/// the same files an agent draws figures with are the model's instructions here.
nonisolated enum FigureKit {
    static let folder = Bundle.main.url(forResource: "drawing-disce-figures", withExtension: nil)

    static func read(_ path: String) -> String {
        folder.flatMap { try? String(contentsOf: $0.appending(path: path), encoding: .utf8) } ?? ""
    }

    static let css = read("assets/figure.css")
    static let parts = read("assets/parts.js")
    static let runtime = read("assets/figure.js")
    /// The check every written figure passes before it is kept: `DisceCheck(script)` lists what is wrong.
    static let check = read("assets/check.js")

    /// A hand-made figure's script, in the form the model writes: the body of the function in `examples/NAME.html`.
    static func example(_ name: String) -> String {
        let html = read("examples/\(name).html")
        guard let a = html.range(of: "((P) => {\n"), let b = html.range(of: "\n\t})(DisceParts))", range: a.upperBound..<html.endIndex) else { return "" }
        return html[a.upperBound..<b.lowerBound].split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix("\t") ? String($0.dropFirst()) : String($0) }.joined(separator: "\n")
    }

    static let planRules = read("prompts/plan.md")
    static let lookRules = read("prompts/look.md")

    /// What the model writes a figure with: its brief, the skill without its front matter and its checking steps
    /// (Disce checks the figure itself), the parts library, and a timed and a stepped figure to copy the form of.
    static let writeRules: String = {
        var skill = read("SKILL.md")
        if let end = skill.range(of: "\n---\n", range: skill.index(skill.startIndex, offsetBy: min(3, skill.count))..<skill.endIndex) {
            skill = String(skill[end.upperBound...])
        }
        if let check = skill.range(of: "\n## Check it") { skill = String(skill[..<check.lowerBound]) }
        return """
            \(read("prompts/write.md"))
            # The figure skill
            \(skill.replacingOccurrences(of: "\n#", with: "\n##"))

            # The parts library, `P`

            ```js
            \(parts)
            ```

            # Example: a timed figure, the caravan (Kurose and Ross, section 1.4.1)

            ```js
            \(example("caravan"))
            ```

            # Example: a stepped figure, the Diffie-Hellman key exchange (Kurose and Ross, section 8.2.2)

            ```js
            \(example("diffie-hellman"))
            ```
            """
    }()

    /// Only the figure's own page loads in a view that draws one. The page's policy stops it fetching anything, but not
    /// going to another address, which a script the model wrote, maybe at a book's bidding, could do to tell a server
    /// when and where the book is read.
    @MainActor static func ownPage(_ action: WKNavigationAction) -> WKNavigationActionPolicy {
        action.request.url?.scheme == "about" ? .allow : .cancel
    }

    /// Nothing a figure's page holds can reach the network or another file: its script and the kit are all inline.
    private static let sealed = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline' 'unsafe-eval'; img-src data:">"#

    /// JSON for a value in a page's script. JSONSerialization writes `/` as `\/`, so `</script>` can't close the tag.
    static func js(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    /// The page the pane shows: the kit, and the figure's script run and mounted in the reader's theme. It has no
    /// source line, since the book's page is right beside it. Continue, each answer and the page link go to Disce as
    /// `showMe` messages. The panel eases in with `enter`, when it replaces another in the open pane; a pane that is
    /// opening brings it in with its own slide.
    static func page(_ s: ShowMe, theme: String, enter: Bool = true) -> String {
        let book: [String: Any] = ["source": "", "quote": s.quote, "page": s.page ?? NSNull()]
        return """
            <!doctype html><html lang="en" data-theme="\(theme)"><head><meta charset="utf-8">\(sealed)
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>\(css)
            .fig { max-width: none; margin: 0 auto; }
            /* The pane runs up under the title bar: the panel starts below its buttons, and what scrolls into view
               stops below the fade beneath them. */
            body { padding-top: \(Int(PageArea.bar))px; }
            .fig-stage { scroll-margin-top: \(Int(PageArea.bar) + 32)px; }
            \(enter ? "" : "#figure.fig-enter { animation: none; }")</style>
            <script>\(parts)</script><script>\(runtime)</script></head>
            <body><article id="figure"></article><script>
            {
                const send = (m) => webkit.messageHandlers.showMe.postMessage(m)
                const root = document.getElementById('figure')
                const figure = Object.assign((new Function('P', \(js(s.script))))(DisceParts), \(js(book)))
                root.addEventListener('figure:continue', () => send({ type: 'continue' }))
                root.addEventListener('figure:answered', (e) => send({ type: 'answered', first: e.detail.first, right: e.detail.right }))
                root.addEventListener('click', (e) => { if (e.target.closest('.fig-page')) { e.preventDefault(); send({ type: 'page' }) } }, true)
                DisceFigure.mount(root, figure)
            }
            </script></body></html>
            """
    }

    /// The page a figure's script is checked on: the kit and its check, laid out the way the pane lays them out.
    static let checkPage = """
        <!doctype html><html data-theme="paper"><head><meta charset="utf-8">\(sealed)<style>\(css)
        .fig { max-width: none; }</style><script>\(parts)</script><script>\(runtime)</script><script>\(check)</script></head><body></body></html>
        """
}
