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
        layer.model = model
        web.floating = layer
        // The layer lies over the page in the page's own coordinates. A PDF runs up under the title bar, and the
        // title bar's safe area would push the layer's drawing down by its height while its hit areas stayed put.
        layer.safeAreaRegions = []
        let box = NSView()
        for v in [web, layer] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: box.leadingAnchor), v.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                                         v.topAnchor.constraint(equalTo: box.topAnchor), v.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
        }
        return box
    }

    private func makeWeb(context: Context) -> BookWeb {
        let config = WKWebViewConfiguration()
        // A book is a file from anywhere, and this view can reach the network and the reader's message handler: only
        // Disce's own script runs in it, never one the book brings.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        if let scheme = model.scheme { config.setURLSchemeHandler(scheme, forURLScheme: "book") }
        let content = config.userContentController
        content.addUserScript(WKUserScript(source: readerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        content.add(context.coordinator, name: "disce")
        let web = BookWeb(frame: .zero, configuration: config)
        web.model = model
        #if DEBUG
        web.isInspectable = true
        #endif
        web.navigationDelegate = context.coordinator
        web.underPageBackgroundColor = .clear
        web.setValue(false, forKey: "drawsBackground")
        model.web = web
        model.loadCurrent()
        context.coordinator.keys = pageKeys(model, in: web)
        return web
    }

    func updateNSView(_ box: NSView, context: Context) {}

    static func dismantleNSView(_ box: NSView, coordinator: Coordinator) {
        (box.subviews.first as? WKWebView)?.configuration.userContentController.removeScriptMessageHandler(forName: "disce")
        if let k = coordinator.keys { NSEvent.removeMonitor(k) }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let model: ReaderModel
        var keys: Any?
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

/// The EPUB web view, taking trackpad swipes over itself in the paged layouts: it reads the fingers' own phases,
/// so the page script can follow them one to one and spring when they lift. Mouse wheels and the scroll layout
/// go to the page as usual.
final class BookWeb: WKWebView {
    weak var model: ReaderModel?
    weak var floating: LayerHost?
    private enum Axis { case none, across, down }
    private var axis = Axis.none
    private var moved = CGSize.zero
    private var turned = false
    private var samples: [(t: TimeInterval, dx: CGFloat)] = []

    // A click on a card's plain parts, its padding or the gap above its buttons, is one SwiftUI has no use for, and
    // AppKit hands it on to the page beneath, which took it as a click away and closed the card. It belongs to the card.
    override func mouseDown(with e: NSEvent) {
        if !clicks.down(count: e.clickCount, at: e.timestamp), !onLayer(e) { super.mouseDown(with: e) }
    }
    override func mouseDragged(with e: NSEvent) { if !clicks.stray { super.mouseDragged(with: e) } }
    override func mouseUp(with e: NSEvent) { if !clicks.stray, !onLayer(e) { super.mouseUp(with: e) } }
    private var clicks = Clicks()
    private func onLayer(_ e: NSEvent) -> Bool {
        guard let floating, let box = floating.superview else { return false }
        return floating.hitTest(box.convert(e.locationInWindow, from: nil)) != nil
    }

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

    // MARK: From one chapter into the next

    /// The page as it was, held over the web view while the next chapter loads under it.
    private var cover: NSView?

    /// Turning past a chapter's last page: a picture of the page stays put while the next chapter loads, so there's
    /// never a blank or half-laid-out page, then `slideAway` moves it off as the new page comes in.
    func handOff(background: NSColor, then load: @escaping () -> Void) {
        cover?.removeFromSuperview()
        cover = nil
        takeSnapshot(with: nil) { [weak self] image, _ in
            guard let self else { return load() }
            if let image, let box = superview {
                // A window the size of the page, clipping, so the picture never slides over the margins or sidebar.
                let clip = NSView(frame: frame)
                clip.wantsLayer = true
                clip.layer?.masksToBounds = true
                let pic = NSView(frame: clip.bounds)
                pic.wantsLayer = true
                pic.layer?.backgroundColor = background.cgColor
                pic.layer?.contents = image
                pic.layer?.contentsGravity = .resize
                clip.addSubview(pic)
                box.addSubview(clip, positioned: .above, relativeTo: self)
                cover = clip
                // Should the chapter never arrive, the picture doesn't stay.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak clip] in
                    guard let clip, self?.cover === clip else { return }
                    clip.removeFromSuperview()
                    self?.cover = nil
                }
            }
            load()
        }
    }

    /// The new chapter is laid out and coming in from the side the reader is heading: the old page leaves the other
    /// way on the same spring (critically damped, response 0.3 s), a page and a gap apart, as two pages of one strip.
    func slideAway(dir: Int) {
        guard let clip = cover, let layer = clip.subviews.first?.layer else { return }
        let k = 2 * Double.pi / 0.3
        let a = CASpringAnimation(keyPath: "transform.translation.x")
        a.mass = 1
        a.stiffness = k * k
        a.damping = 2 * k
        a.fromValue = 0
        a.toValue = -CGFloat(dir) * (bounds.width + 64)
        a.duration = a.settlingDuration
        a.fillMode = .forwards
        a.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak clip] in
            clip?.removeFromSuperview()
            if let self, cover === clip { cover = nil }
        }
        layer.add(a, forKey: "away")
        CATransaction.commit()
    }
}
