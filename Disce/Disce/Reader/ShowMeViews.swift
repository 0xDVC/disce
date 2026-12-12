import SwiftUI
import WebKit

/// The pane beside the page that holds an open Show Me figure: a web view with no network, running the figure's
/// script with the kit, in the page's theme. Continue or Esc puts it away; the figure's page link lights the book's
/// sentence; each answer goes in the log.
struct ShowMePane: NSViewRepresentable {
    let model: ReaderModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> FigureWeb {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "showMe")
        let web = FigureWeb(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isInspectable = true
        web.underPageBackgroundColor = .clear
        return web
    }

    func updateNSView(_ web: FigureWeb, context: Context) {
        guard let s = model.showing else { return }
        let c = context.coordinator, theme = model.figureTheme
        if c.shown != s.id {
            c.shown = s.id
            c.theme = theme
            web.loadHTMLString(FigureKit.page(s, theme: theme), baseURL: nil)
        } else if c.theme != theme {
            c.theme = theme
            web.evaluateJavaScript("document.documentElement.dataset.theme = \(FigureKit.js(theme))")
        }
    }

    static func dismantleNSView(_ web: FigureWeb, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "showMe")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let model: ReaderModel
        var shown: String?
        var theme = ""
        init(model: ReaderModel) { self.model = model }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let m = message.body as? [String: Any] else { return }
            switch m["type"] as? String {
            case "continue": model.closeShowMe()
            case "answered": model.figureAnswered(first: m["first"] as? Bool ?? false, right: m["right"] as? Bool ?? false)
            case "page": model.goToShowMeQuote()
            default: break
            }
        }

        /// Only the figure's own page loads here.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.scheme == "about" ? .allow : .cancel
        }
    }
}

/// The Show Me pane's web view, so the page keys know to leave its keys to the figure.
final class FigureWeb: WKWebView {}

/// A figure's mark in a PDF page's margin: the coral disc with a play glyph that an EPUB page draws after its
/// sentence. It grows in with one ring when its page comes up, and opens the figure in the pane.
struct ShowMeMark: View {
    let mark: ShowMark
    let paper: Color
    let open: () -> Void
    @State private var hover = false
    @State private var ring = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Button(action: open) {
            ZStack {
                Circle().stroke(Color.coralText, lineWidth: 1.5)
                    .scaleEffect(ring ? 2.2 : 1).opacity(ring ? 0 : reduce ? 0 : 0.7)
                Circle().fill(Color.coralText)
                Image(systemName: "play.fill").font(.system(size: 8, weight: .black)).foregroundStyle(paper).offset(x: 0.7)
            }
            .frame(width: 18, height: 18)
            .scaleEffect(hover ? 1.12 : 1)
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(MarkPress())
        .onHover { h in withAnimation(h ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2)) { hover = h } }
        .help("Show Me: \(mark.title)")
        .accessibilityLabel("Show Me: \(mark.title)")
        .onAppear {
            guard !reduce else { return }
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 1.1).delay(0.26)) { ring = true }
        }
    }

    private struct MarkPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .animation(.spring(duration: 0.2, bounce: 0), value: configuration.isPressed)
        }
    }
}
