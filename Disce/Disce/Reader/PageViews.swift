import AppKit
import PDFKit
import SwiftUI
import WebKit

/// The EPUB page: a web view that only ever shows one spine file, laid out by `readerScript`.
struct BookWebView: NSViewRepresentable {
    let model: ReaderModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    /// The web view and the floating layer share one AppKit container, so the layer is reliably above the page.
    /// (SwiftUI drawn over a WKWebView never gets the click; AppKit hit-tests the web view first.)
    func makeNSView(context: Context) -> NSView {
        let web = makeWeb(context: context)
        let hits = HitFrames()
        let layer = LayerHost(rootView: AnyView(PageLayer(model: model, hits: hits)))
        layer.hits = hits
        let box = NSView()
        for v in [web, layer] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: box.leadingAnchor), v.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                                         v.topAnchor.constraint(equalTo: box.topAnchor), v.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
        }
        return box
    }

    private func makeWeb(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        if let scheme = model.scheme { config.setURLSchemeHandler(scheme, forURLScheme: "book") }
        let content = config.userContentController
        content.addUserScript(WKUserScript(source: readerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        content.add(context.coordinator, name: "disce")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isInspectable = true
        web.navigationDelegate = context.coordinator
        web.underPageBackgroundColor = .clear
        web.setValue(false, forKey: "drawsBackground")
        model.web = web
        model.loadCurrent()
        return web
    }

    func updateNSView(_ box: NSView, context: Context) {}

    static func dismantleNSView(_ box: NSView, coordinator: Coordinator) {
        (box.subviews.first as? WKWebView)?.configuration.userContentController.removeScriptMessageHandler(forName: "disce")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let model: ReaderModel
        init(model: ReaderModel) { self.model = model }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any] { model.receive(body) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            if url.scheme == "book" { model.follow(url) } else { NSWorkspace.shared.open(url) }
            return .cancel
        }
    }
}

/// The PDF page: PDFKit's own view, as the PDF was printed.
struct PDFPageView: NSViewRepresentable {
    let model: ReaderModel

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = model.pdf
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        model.pdfView = view
        if let p = model.record.position, let page = model.pdf?.page(at: p.spine) { view.go(to: page) }
        NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { _ in
            MainActor.assumeIsolated { model.pdfPageChanged() }
        }
        model.pdfPageChanged()
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let mode: PDFDisplayMode = switch model.settings.layout {
        case .scroll: .singlePageContinuous
        case .one: .singlePage
        case .two: .twoUp
        }
        if view.displayMode != mode { view.displayMode = mode; view.autoScales = true }
    }
}

/// Hosts the floating layer; clicks outside the capsule and card fall through to the page.
final class LayerHost: NSHostingView<AnyView> {
    var hits = HitFrames()

    override func hitTest(_ point: NSPoint) -> NSView? {
        var p = convert(point, from: superview)
        if !isFlipped { p.y = bounds.height - p.y }  // SwiftUI frames are measured from the top
        guard hits.frames.values.contains(where: { $0.insetBy(dx: -2, dy: -2).contains(p) }) else { return nil }
        return super.hitTest(point)
    }
}
