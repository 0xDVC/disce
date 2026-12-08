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
        let web = BookWeb(frame: .zero, configuration: config)
        web.model = model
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

/// The PDF page: PDFKit's own view, as the PDF was printed, under the same floating layer as an EPUB page,
/// so selecting words and clicking highlights work the same way in both.
struct PDFPageView: NSViewRepresentable {
    let model: ReaderModel

    final class Coordinator { var monitor: Any? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ box: NSView, coordinator: Coordinator) {
        if let m = coordinator.monitor { NSEvent.removeMonitor(m) }
    }

    func makeNSView(context: Context) -> NSView {
        let view = PDFView()
        view.document = model.pdf
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        model.pdfView = view
        model.drawPDFMarks()
        if let p = model.record.position, let page = model.pdf?.page(at: p.spine) { view.go(to: page) }
        NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { _ in
            MainActor.assumeIsolated { model.pdfPageChanged() }
        }
        NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { _ in
            MainActor.assumeIsolated { model.pdfMoved() }
        }
        if let clip = view.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { _ in
                MainActor.assumeIsolated { model.pdfMoved() }
            }
        }
        model.pdfPageChanged()
        // PDFKit's own view swallows the mouse while it selects, so the reader learns the selection is final
        // from the window: once the button comes up over the page, after PDFKit has finished with it.
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak view] event in
            if let view, event.window === view.window {
                let p = view.convert(event.locationInWindow, from: nil)
                if view.bounds.contains(p) { DispatchQueue.main.async { model.pdfMouseUp(at: p) } }
            }
            return event
        }

        let hits = HitFrames()
        let layer = LayerHost(rootView: AnyView(PageLayer(model: model, hits: hits)))
        layer.hits = hits
        let box = NSView()
        for v in [view, layer] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: box.leadingAnchor), v.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                                         v.topAnchor.constraint(equalTo: box.topAnchor), v.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
        }
        return box
    }

    func updateNSView(_ box: NSView, context: Context) {
        guard let view = model.pdfView else { return }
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


/// The EPUB web view, taking trackpad swipes over itself in the paged layouts: it reads the fingers' own phases,
/// so the page script can follow them one to one and spring when they lift. Mouse wheels and the scroll layout
/// go to the page as usual.
final class BookWeb: WKWebView {
    weak var model: ReaderModel?
    private enum Axis { case none, across, down }
    private var axis = Axis.none
    private var moved = CGSize.zero
    private var turned = false
    private var samples: [(t: TimeInterval, dx: CGFloat)] = []

    override func scrollWheel(with e: NSEvent) {
        guard let model, model.settings.layout != .scroll, e.hasPreciseScrollingDeltas,
              !(e.phase.isEmpty && e.momentumPhase.isEmpty) else { return super.scrollWheel(with: e) }
        // After the fingers lift, the spring owns the page; the trackpad's momentum events are not more swiping.
        guard e.momentumPhase.isEmpty else { return }
        // Deltas that follow the fingers, whichever scroll direction the Mac is set to.
        let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
        let dx = e.scrollingDeltaX * sign, dy = e.scrollingDeltaY * sign
        if e.phase.contains(.began) {
            axis = .none; moved = .zero; turned = false; samples = []
            run("swipeBegin()")
        }
        if e.phase.contains(.changed) {
            moved.width += dx; moved.height += dy
            // Wait for 6 points of movement before deciding which way the fingers mean (hysteresis).
            if axis == .none, max(abs(moved.width), abs(moved.height)) > 6 {
                axis = abs(moved.width) >= abs(moved.height) ? .across : .down
                if axis == .across { run("swipeMove(\(moved.width))") }
                return
            }
            switch axis {
            case .across:
                run("swipeMove(\(dx))")
                samples.append((e.timestamp, dx))
                samples.removeAll { e.timestamp - $0.t > 0.1 }
            case .down:
                // An up or down swipe turns one page, as before.
                if !turned, abs(moved.height) > 40 { turned = true; moved.height < 0 ? model.next() : model.previous() }
            case .none: break
            }
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            var v: CGFloat = 0
            if let first = samples.first, let last = samples.last, last.t > first.t {
                v = samples.dropFirst().reduce(0) { $0 + $1.dx } / CGFloat(last.t - first.t)
            }
            run(axis == .across ? "swipeEnd(\(v))" : "swipeEnd(0)")
            axis = .none
        }
    }

    private func run(_ js: String) { evaluateJavaScript("window.disce && disce.\(js)") }
}
