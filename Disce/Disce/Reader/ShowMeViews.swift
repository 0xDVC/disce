import SwiftUI
import WebKit

/// The pane beside the page that holds an open Show Me figure: the window's figure view, which already has the figure
/// on it when the pane slides in.
struct ShowMePane: NSViewRepresentable {
    let model: ReaderModel

    func makeNSView(context: Context) -> FigureWeb { model.stage.web }

    func updateNSView(_ web: FigureWeb, context: Context) {
        model.stage.theme(model.figureTheme)
    }
}

/// A book window's web view for its Show Me figures, with no network, running a figure's script with the kit in the
/// page's theme. Made when the book has a figure and kept while the window is open, so a figure loads before the pane
/// opens and the pane slides in with it already drawn, not blank. Continue or Esc puts the figure away; its page link
/// lights the book's sentence; each answer goes in the log.
final class FigureStage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let web: FigureWeb
    private weak var model: ReaderModel?
    private var shown: String?
    private var shownTheme = ""
    /// The figure's page being loaded, and what to do once it's on the view.
    private var waiting: (load: WKNavigation?, then: () -> Void)?
    /// The pane's size when it was last open, so a figure is laid out at it before the pane opens again.
    private var size = CGSize(width: 460, height: 760)
    /// The rules that keep the page off the network are on the view. A figure's page has no address to reach, but a hint
    /// such as `<link rel=preconnect>` still looked up any server the script named; only these rules stop that.
    private var sealed = false

    init(model: ReaderModel) {
        self.model = model
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = FigureWeb(frame: CGRect(origin: .zero, size: size), configuration: config)
        super.init()
        config.userContentController.add(self, name: "showMe")
        web.navigationDelegate = self
        #if DEBUG
        web.isInspectable = true
        #endif
        web.underPageBackgroundColor = .clear
        Task { [weak self] in
            // An empty page starts the view's process now, while he reads, instead of when he first opens a figure.
            if await self?.seal() == true { self?.web.loadHTMLString("", baseURL: nil) }
        }
    }

    private func seal() async -> Bool {
        guard !sealed, let rules = await BookSchemeHandler.offline.value else { return sealed }
        if !sealed { web.configuration.userContentController.add(rules) }
        sealed = true
        return true
    }

    /// Puts a figure on the view, laid out at the pane's size, and calls `then` once it's there (or after half a
    /// second, so a slow load never leaves the click unanswered). Only the latest figure asked for calls back.
    func load(_ s: ShowMe, theme: String, then: @escaping () -> Void) {
        guard sealed else {
            Task { [weak self] in if await self?.seal() == true { self?.load(s, theme: theme, then: then) } }
            return
        }
        shown = s.id
        shownTheme = theme
        // The figure eases in only when it replaces another in the open pane; opening, the pane's slide is its entrance.
        let swap = model?.showing != nil
        web.setFrameSize(size)
        let load = web.loadHTMLString(FigureKit.page(s, theme: theme, enter: swap), baseURL: nil)
        waiting = (load, then)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.ready(load)
        }
    }

    func theme(_ theme: String) {
        guard shown != nil, theme != shownTheme else { return }
        shownTheme = theme
        web.evaluateJavaScript("document.documentElement.dataset.theme = \(FigureKit.js(theme))")
    }

    /// The pane's size as it opens or is dragged, for the next figure to be laid out at.
    func fit(_ size: CGSize) {
        if size.width > 0, size.height > 0 { self.size = size }
    }

    /// The window is closing: the view's controller holds this stage, so it lets go here.
    func end() {
        waiting = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "showMe")
    }

    private func ready(_ load: WKNavigation?) {
        guard let w = waiting, w.load === load else { return }
        waiting = nil
        w.then()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let model, let m = message.body as? [String: Any] else { return }
        switch m["type"] as? String {
        case "continue": model.closeShowMe()
        case "answered": model.figureAnswered(first: m["first"] as? Bool ?? false, right: m["right"] as? Bool ?? false)
        case "page": model.goToShowMeQuote()
        default: break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready(navigation) }

    /// Only the figure's own page loads here.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        FigureKit.ownPage(action)
    }
}

/// The Show Me pane's web view, so the page keys know to leave its keys to the figure.
final class FigureWeb: WKWebView {}

/// A figure's mark in a PDF page's margin: the coral disc with a play glyph that an EPUB page draws after its
/// sentence. It grows in with one ring when its page comes up, and opens the figure in the pane. Its host, a
/// `MarkHost`, takes the pointer: drawn inside the pages' magnified view, SwiftUI looked for a click in the wrong place,
/// so a click on the disc did nothing until the page scrolled to where the two lined up.
struct ShowMeMark: View {
    let mark: ShowMark
    let paper: Color
    var hover = false
    var pressed = false
    let open: () -> Void
    @State private var ring = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ZStack {
            if !mark.coming {
                Circle().stroke(Color.coralText, lineWidth: 1.5)
                    .scaleEffect(ring ? 2.2 : 1).opacity(ring ? 0 : reduce ? 0 : 0.7)
            }
            Circle().fill(mark.coming ? Color.secondary : Color.coralText)
            Image(systemName: "play.fill").font(.system(size: 8, weight: .black)).foregroundStyle(paper).offset(x: 0.7)
        }
        .frame(width: 18, height: 18)
        .opacity(mark.coming ? 0.4 : 1)
        .scaleEffect(mark.coming ? 1 : pressed ? 0.92 : hover ? 1.12 : 1)
        .animation(pressed ? .spring(duration: 0.2, bounce: 0) : hover ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2), value: pressed || hover)
        .frame(width: 30, height: 30)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(mark.coming ? "Show Me is drawing this" : "Show Me: \(mark.title)")
        .accessibilityAction { if !mark.coming { open() } }
        .animation(.easeOut(duration: 0.25), value: mark.coming)
        // The ring says a figure is here, so it waits until one is.
        .onChange(of: mark.coming, initial: true) {
            guard !reduce, !mark.coming else { return }
            withAnimation(.settling(1.1).delay(0.26)) { ring = true }
        }
    }
}

/// Hosts a Show Me mark and answers the pointer itself, by the mark's frame: anywhere on the disc as drawn, at
/// any zoom, a click opens the figure. A figure still being drawn takes the click and does nothing.
final class MarkHost: NSHostingView<ShowMeMark> {
    private var tracking: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.contains(point) ? self : nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with e: NSEvent) { rootView.hover = true }
    override func mouseExited(with e: NSEvent) { rootView.hover = false; rootView.pressed = false }
    override func mouseDown(with e: NSEvent) { if !rootView.mark.coming { rootView.pressed = true } }
    override func mouseDragged(with e: NSEvent) { rootView.pressed = !rootView.mark.coming && inside(e) }
    override func mouseUp(with e: NSEvent) {
        let go = rootView.pressed && inside(e)
        rootView.pressed = false
        if go { rootView.open() }
    }
    private func inside(_ e: NSEvent) -> Bool { bounds.contains(convert(e.locationInWindow, from: nil)) }
}
