import CoreImage
import AppKit
import PDFKit
import SwiftUI
import Synchronization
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

/// The PDF page: PDFKit's own view, as the PDF was printed, under the same floating layer as an EPUB page,
/// so selecting words and clicking highlights work the same way in both.
struct PDFPageView: NSViewRepresentable {
    let model: ReaderModel
    /// The title bar's height: a scrolling PDF starts below it and passes under it.
    var top: CGFloat = 0

    final class Coordinator { var monitor: Any?; var wheel: Any?; var keys: Any?; var observers: [NSObjectProtocol] = [] }
    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ box: NSView, coordinator: Coordinator) {
        for m in [coordinator.monitor, coordinator.wheel, coordinator.keys].compactMap({ $0 }) { NSEvent.removeMonitor(m) }
        // The notification center would otherwise keep these blocks, and the book with them, until the app quits.
        for o in coordinator.observers { NotificationCenter.default.removeObserver(o) }
        coordinator.observers = []
    }

    func makeNSView(context: Context) -> NSView {
        let view = PagedPDFView()
        // PDFKit runs Vision's document recognition on every page it shows (Live Text, form fields), taking two to
        // three cores for seconds after each turn, though Disce takes no scanned books and fills no forms. The switch
        // is private, so it's set only where it exists. App Store Connect turns away builds that name a private
        // selector (ITMS-90338, guideline 2.5.1), so only the Mac app downloaded from GitHub may keep this.
        if view.responds(to: Selector(("setDocumentAnalysisEnabled:"))) {
            view.setValue(false, forKey: "documentAnalysisEnabled")
        }
        // While it draws a page, PDFKit shows a picture of it it made itself, as printed: on dark pages, white
        // paper flashed up as each page scrolled in or the layout changed. Without the pictures it shows the page's
        // colour, which `paper` sets to the theme's. Private too, so set only where it exists.
        let pictures = Selector(("enableBackgroundImages:"))
        if view.responds(to: pictures), let m = class_getInstanceMethod(PDFView.self, pictures) {
            typealias Enable = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(method_getImplementation(m), to: Enable.self)(view, pictures, false)
        }
        // The pages take the window's colours before PDFKit draws any: set later, by `tint`, a dark window first
        // showed them white.
        (model.pdf as? ThemedDocument)?.look = (model.settings.theme, model.dark)
        view.paper(model.settings.theme, dark: model.dark)
        view.document = model.pdf
        view.autoScales = true
        view.displaysPageBreaks = true
        view.model = model
        model.pdfView = view
        model.drawPDFMarks()
        if let p = model.record.position, let page = model.pdf?.page(at: p.spine) { view.go(to: page); view.opening = page }
        let center = NotificationCenter.default
        context.coordinator.observers.append(center.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.pdfPageChanged() }
        })
        context.coordinator.observers.append(center.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.pdfMoved() }
        })
        if let clip = view.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            context.coordinator.observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.pdfMoved() }
            })
        }
        model.pdfPageChanged()
        let hits = HitFrames()
        let layer = LayerHost(rootView: AnyView(PageLayer(model: model, hits: hits)))
        layer.hits = hits
        layer.model = model
        // The layer lies over the page in the page's own coordinates. A PDF runs up under the title bar, and the
        // title bar's safe area would push the layer's drawing down by its height while its hit areas stayed put.
        layer.safeAreaRegions = []
        // PDFKit's own view swallows the mouse while it selects, so the reader learns the selection is final
        // from the window: once the button comes up over the page, after PDFKit has finished with it. A click on
        // the capsule or a card belongs to them, not to the page under them.
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak view, weak layer] event in
            if let view, let layer, event.window === view.window,
               layer.hitTest(view.superview?.convert(event.locationInWindow, from: nil) ?? .zero) == nil {
                let p = view.convert(event.locationInWindow, from: nil)
                if view.bounds.contains(p) { DispatchQueue.main.async { model.pdfMouseUp(at: p) } }
            }
            return event
        }

        context.coordinator.wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view, weak layer] event in
            guard let view, event.window === view.window, view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
            // Scrolling over a card floating on the page (Ask's conversation, a note, a figure) scrolls the card,
            // never the pages under it.
            if let layer, layer.hitTest(view.superview?.convert(event.locationInWindow, from: nil) ?? .zero) != nil { return event }
            return view.swipe(event) ? nil : event
        }
        context.coordinator.keys = pageKeys(model, in: view)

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
        guard let view = model.pdfView as? PagedPDFView else { return }
        let mode: PDFDisplayMode = switch model.settings.layout {
        case .scroll: .singlePageContinuous
        case .one: .singlePage
        case .two: .twoUp
        }
        view.paged = mode != .singlePageContinuous
        // Scrolled, the PDF starts below the title bar's buttons and passes beneath them. A page starts just under
        // the window's title: the buttons fade while he reads, and the page takes the height they'd keep empty.
        // PDFKit adds its own few points below the page, so it needs none here.
        let inset = NSEdgeInsets(top: mode == .singlePageContinuous ? top : 40, left: 0, bottom: 0, right: 0)
        if let scroll = view.documentView?.enclosingScrollView, scroll.contentInsets.top != inset.top || scroll.contentInsets.bottom != inset.bottom {
            scroll.automaticallyAdjustsContentInsets = false
            scroll.contentInsets = inset
        }
        if view.displayMode != mode {
            // The new layout rescales the pages as it settles, as an opening window does, and Scroll lost the page:
            // it landed a screen back, at the foot of the page before.
            let here = view.currentPage
            view.displayMode = mode
            // Two pages make one spread, as a printed book lies open: no gap between them and no card for each.
            view.displaysPageBreaks = mode != .twoUp
            view.autoScales = true
            if let here { view.go(to: here); view.opening = here }
        }
        view.tint(model.settings.theme, dark: model.dark)
    }
}

/// The page keys, wherever focus is in the reader window (the page, the Contents list, a toolbar button): ← and →
/// turn a page in every layout; Space, ↑ ↓ and Page Up/Down turn one in the paged layouts and scroll in Scroll; Esc
/// closes an open figure or the Show Me pane. Typing in a field, a held modifier, the practice space and the Show Me
/// pane keep their keys.
func pageKeys(_ model: ReaderModel, in view: NSView) -> Any? {
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view, weak model] e in
        guard let view, let model, let w = view.window, e.window === w, !model.covered,
              !(w.firstResponder is NSText) else { return e }
        // ⇧ and an arrow change the words selected on a PDF page, with their capsule showing or closed by a scroll; the
        // page script does it for a book.
        if e.modifierFlags.intersection([.command, .option, .control, .shift]) == .shift, (123...126).contains(e.keyCode),
           model.pdf != nil {
            return model.pdfExtend(e.keyCode) ? nil : e
        }
        guard e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
        // Esc puts away an open note, an open figure, then the Show Me pane.
        if e.keyCode == 53, model.openMark != nil { model.openMark = nil; return nil }
        if e.keyCode == 53, model.figure != nil { model.closeFigure(); return nil }
        if e.keyCode == 53, model.showing != nil { model.closeShowMe(); return nil }
        // In the Show Me pane, the arrow keys step through the figure.
        var v = w.firstResponder as? NSView
        while let x = v { if x is FigureWeb { return e }; v = x.superview }
        let paged = model.settings.layout != .scroll
        // A list keeps ↑ and ↓ for moving through its rows.
        let list = w.firstResponder is NSTableView
        // Scrolled, Space and Page Up/Down are the page's own; from the Contents list or a button they went nowhere,
        // so they take the page in front first.
        if !paged, [49, 116, 121].contains(e.keyCode) {
            var v = w.firstResponder as? NSView
            while let x = v, x !== view { v = x.superview }
            if v == nil { w.makeFirstResponder(view) }
            return e
        }
        let dir: Int? = switch e.keyCode {
        case 124: 1
        case 123: -1
        case 49, 121: paged ? 1 : nil
        case 116: paged ? -1 : nil
        case 125: paged && !list ? 1 : nil
        case 126: paged && !list ? -1 : nil
        default: nil
        }
        guard let dir else { return e }
        dir > 0 ? model.next() : model.previous()
        return nil
    }
}

/// Hosts the floating layer; clicks outside the capsule and card fall through to the page.
final class LayerHost: NSHostingView<AnyView> {
    var hits = HitFrames()
    weak var model: ReaderModel?

    // A figure opened large has the menu it has on the page. SwiftUI let the click through to the page under it.
    override func rightMouseDown(with e: NSEvent) {
        if !figureMenu(e) { super.rightMouseDown(with: e) }
    }
    override func mouseDown(with e: NSEvent) {
        if !e.modifierFlags.contains(.control) || !figureMenu(e) { super.mouseDown(with: e) }
    }
    private func figureMenu(_ e: NSEvent) -> Bool {
        guard let menu = model?.openFigureMenu else { return false }
        NSMenu.popUpContextMenu(menu, with: e, for: self)
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        var p = convert(point, from: superview)
        if !isFlipped { p.y = bounds.height - p.y }  // SwiftUI frames are measured from the top
        guard hits.frames.values.contains(where: { $0.insetBy(dx: -2, dy: -2).contains(p) }) else { return nil }
        return super.hitTest(point)
    }

    /// A scroll an open card has no use for, over its passage or its field, stays with the card. AppKit handed it on to
    /// the page, which moved in the Scroll layout and closed the card.
    override func scrollWheel(with e: NSEvent) {
        var p = convert(e.locationInWindow, from: nil)
        if !isFlipped { p.y = bounds.height - p.y }
        if hits.frames["card"]?.contains(p) != true { super.scrollWheel(with: e) }
    }
}


/// The clicks a page has had, to tell its own double-click from one whose first click went to another window: a cover
/// in the Library opens its book on one click, and the second click of a reader's habitual double-click landed on the
/// page that came forward, which took it as a double-click and selected the word under it.
struct Clicks {
    /// When the page last had a single click: the first click of any double- or triple-click of its own.
    private var first: TimeInterval?
    /// Whether the press under way, from its mouse-down to its mouse-up, is one the page leaves alone.
    private(set) var stray = false

    /// Notes a mouse-down, and says whether it is stray: a second or later click whose first click the page never had.
    /// Only the first is asked for, as WebKit takes a triple-click's second click before the view sees it.
    mutating func down(count: Int, at time: TimeInterval) -> Bool {
        if count == 1 { first = time }
        stray = count > 1 && !(first.map { time - $0 <= NSEvent.doubleClickInterval * Double(count - 1) } ?? false)
        return stray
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

/// PDFKit's view for a PDF. In the one- and two-page layouts a trackpad swipe slides the spreads under the fingers:
/// PDFKit only pages in steps, so for the length of a swipe the page is a strip of three spreads drawn from the PDF
/// (the one before, this one, the one after), sharp at the screen's scale. The strip follows the fingers one to one,
/// resists past the first and last spread, and when they lift springs (critically damped, about 0.3 s) at their speed
/// to the spread they were heading for, or back; then PDFKit turns to it and the strip goes. A new swipe can catch
/// the strip mid-spring. Keys, the mouse wheel, zoomed pages and the scroll layout are PDFKit's own.
final class PagedPDFView: PDFView {
    var paged = false
    weak var model: ReaderModel?

    // ⌘+ and ⌘− step Disce's zoom, which stops at the pages fitting the window. With View › Zoom Out greyed at
    // fit, PDFKit took ⌘− for its own zoom and shrank the pages to a stamp in the middle of the window.
    override func zoomIn(_ sender: Any?) { model?.zoomPDF(1) }
    override func zoomOut(_ sender: Any?) { model?.zoomPDF(-1) }

    // A double-click whose first click opened the book from the Library would select the word under it.
    override func mouseDown(with e: NSEvent) { if !clicks.down(count: e.clickCount, at: e.timestamp) { super.mouseDown(with: e) } }
    override func mouseDragged(with e: NSEvent) { if !clicks.stray { super.mouseDragged(with: e) } }
    override func mouseUp(with e: NSEvent) { if !clicks.stray { super.mouseUp(with: e) } }
    private var clicks = Clicks()

    /// The theme's colours on the pages: each page draws itself in its document's (`ThemedDocument`), so a change
    /// redraws them. The strip's pictures were drawn in the old colours, so they go too, and the next turn would
    /// otherwise slide in a light page that turns dark as it lands.
    func tint(_ theme: ReaderSettings.Theme, dark: Bool) {
        guard let doc = document as? ThemedDocument, doc.look.theme != theme || doc.look.dark != dark else { return }
        doc.look = (theme, dark)
        paper(theme, dark: dark)
        repaint()
    }

    /// The theme's paper around the pages, and in each page until its drawing comes. With a clear background,
    /// PDFKit's scroll view painted its own grey above and below the spread instead.
    func paper(_ theme: ReaderSettings.Theme, dark: Bool) {
        let colour = NSColor(theme.background(dark: dark))
        backgroundColor = colour
        guard responds(to: Selector(("setPageColor:"))) else { return }
        setValue(colour, forKey: "pageColor")
    }

    /// Draws the pages again, and the strip's pictures of them: after a theme change, or highlights coming or going,
    /// which PDFKit doesn't notice since it shows none of them itself.
    func repaint() {
        drawn = [:]
        DispatchQueue.main.async { [weak self] in self?.drawAhead() }
        func redraw(_ v: NSView) { v.needsDisplay = true; v.layer?.setNeedsDisplay(); v.subviews.forEach(redraw) }
        redraw(self)
        layoutDocumentView()
    }

    private enum Axis { case none, across, down }
    private var axis = Axis.none
    private var moved = CGSize.zero
    private var turned = false
    private var samples: [(t: TimeInterval, dx: CGFloat)] = []

    private var stage: NSView?
    private var strip: CALayer?
    private var startFirst = 0
    private var raw: CGFloat = 0
    private var x: CGFloat = 0
    private var turn = 0

    private var link: CADisplayLink?
    private var springV: CGFloat = 0
    private var springLast: CFTimeInterval = 0
    private var target: CGFloat = 0
    /// Whether the model has been told the spread this slide lands on.
    private var told = false

    private var perSpread: Int { displayMode == .twoUp || displayMode == .twoUpContinuous ? 2 : 1 }
    private var content: NSView? { subviews.first { $0 !== stage } }

    private func firstOfCurrent() -> Int {
        guard let doc = document, let p = currentPage else { return 0 }
        let i = doc.index(for: p)
        return i - i % perSpread
    }

    // MARK: The strip

    /// Pages already drawn for the strip, by index, at one size: a turn reuses the spread it just showed and the
    /// neighbours drawn ahead, so the slide starts on the press instead of after six pages are drawn.
    private var drawn: [Int: CGImage] = [:]
    private var drawnSize = CGSize.zero

    private func image(_ page: PDFPage, _ size: CGSize, scale: CGFloat) -> CGImage? {
        guard let i = document?.index(for: page) else { return render(page, size, scale: scale) }
        let px = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        if px != drawnSize { drawn = [:]; drawnSize = px }
        if let img = drawn[i] { return img }
        let img = render(page, size, scale: scale)
        drawn[i] = img
        // Only the pages around here are worth keeping.
        if drawn.count > 16, let far = drawn.keys.max(by: { abs($0 - i) < abs($1 - i) }) { drawn[far] = nil }
        return img
    }

    /// After a turn lands, the spreads either side are drawn ahead while the reader reads.
    private func drawAhead() {
        guard let doc = document, drawnSize != .zero else { return }
        let shown = firstOfCurrent(), scale = window?.backingScaleFactor ?? 2
        let size = CGSize(width: drawnSize.width / scale, height: drawnSize.height / scale)
        // At the last spread there's none after it: a lone last page of a two-page spread would otherwise ask for
        // the pages from one past the end.
        for f in [shown + perSpread, shown - perSpread] where f >= 0 && f < doc.pageCount {
            for i in f..<min(f + perSpread, doc.pageCount) where drawn[i] == nil {
                guard let page = doc.page(at: i) else { continue }
                // Each page keeps its own shape at the shared height.
                let b = page.bounds(for: displayBox)
                let w = b.height > 0 ? size.height * b.width / b.height : size.width
                _ = image(page, CGSize(width: w, height: size.height), scale: scale)
            }
        }
    }

    /// A page drawn at the size it has on screen, on white, at the screen's scale.
    private func render(_ page: PDFPage, _ size: CGSize, scale: CGFloat) -> CGImage? {
        let w = max(1, Int(size.width * scale)), h = max(1, Int(size.height * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let b = page.bounds(for: displayBox)
        ctx.scaleBy(x: CGFloat(w) / b.width, y: CGFloat(h) / b.height)
        // PDFKit draws from the box's corner itself. Moved there again, a page that doesn't start at (0, 0) slid in
        // off its place and jumped as it landed.
        page.draw(with: displayBox, to: ctx)
        return ctx.makeImage()
    }

    /// Builds the strip around a spread (the one on screen unless given), laid out where PDFKit has its pages now.
    private func buildStage(from first: Int? = nil) -> Bool {
        guard let doc = document, doc.pageCount > 0 else { return false }
        let shown = firstOfCurrent()
        startFirst = first ?? shown
        let template = (shown..<min(shown + perSpread, doc.pageCount)).compactMap { doc.page(at: $0) }
            .map { convert($0.bounds(for: displayBox), from: $0) }
        guard let left = template.first else { return false }
        let scale = window?.backingScaleFactor ?? 2
        let w = bounds.width

        let view = NSView(frame: bounds)
        view.wantsLayer = true
        view.autoresizingMask = [.width, .height]
        let container = CALayer()
        container.frame = view.bounds
        view.layer?.addSublayer(container)

        for k in -1...1 {
            let f = startFirst + k * perSpread
            guard f >= 0, f < doc.pageCount else { continue }
            for slot in 0..<perSpread where f + slot < doc.pageCount {
                guard let page = doc.page(at: f + slot) else { continue }
                // Each page keeps the height its slot has now, and its own shape.
                let t = slot < template.count ? template[slot] : left.offsetBy(dx: left.width + (displaysPageBreaks ? 8 : 0), dy: 0)
                let b = page.bounds(for: displayBox)
                let pw = b.height > 0 ? t.height * b.width / b.height : t.width
                var r = CGRect(x: t.midX - pw / 2, y: t.minY, width: pw, height: t.height)
                // A lone last page of a two-page spread sits on the left, as PDFKit puts it.
                r.origin.x += CGFloat(k) * w
                let l = CALayer()
                l.frame = r
                l.contentsScale = scale
                l.contents = image(page, r.size, scale: scale)
                l.shadowOpacity = displaysPageBreaks ? 0.12 : 0
                l.shadowRadius = 3
                l.shadowOffset = CGSize(width: 0, height: -1)
                container.addSublayer(l)
            }
        }
        addSubview(view)
        content?.alphaValue = 0
        model?.sliding = true
        stage = view
        strip = container
        x = 0
        return true
    }

    private func place(_ nx: CGFloat) {
        x = nx
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip?.setAffineTransform(CGAffineTransform(translationX: nx, y: 0))
        CATransaction.commit()
    }

    private func removeStage() {
        stage?.removeFromSuperview()
        stage = nil
        strip = nil
        model?.sliding = false
        content?.alphaValue = 1
        x = 0
        turn = 0
    }

    /// One to one inside the spreads; past the first or last, the strip gives less the further it's pulled.
    private func limit(_ r: CGFloat) -> CGFloat {
        let w = bounds.width, last = (document?.pageCount ?? 1) - 1
        let atStart = startFirst == 0, atEnd = startFirst + perSpread > last
        if (r > 0 && atStart) || (r < 0 && atEnd) { return (r * w * 0.55) / (w + 0.55 * abs(r)) }
        return max(-w, min(w, r))
    }

    // MARK: The spring

    private func springTo(_ t: CGFloat, velocity: CGFloat) {
        link?.invalidate()
        target = t
        springV = velocity
        told = false
        springLast = CACurrentMediaTime()
        link = displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func step(_ l: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = CGFloat(min(0.032, now - springLast))
        springLast = now
        let k = 2 * CGFloat.pi / 0.3
        var d = x - target
        springV += (-k * k * d - 2 * k * springV) * dt
        d += springV * dt
        if abs(d) < 0.5, abs(springV) < 8 { link?.invalidate(); link = nil; place(target); land(); return }
        place(target + d)
        // The contents marker moves once the new spread is more than halfway in, while it is still arriving: the
        // spring's last half second is too slight to see, and waiting for PDFKit to land would make the marker lag.
        if turn != 0, !told, abs(d) < bounds.width / 2 { told = true; model?.pdfPageChanged(to: startFirst + turn * perSpread) }
    }

    /// The strip has stopped: PDFKit turns to the spread it stopped on, and the strip goes once PDFKit has drawn it.
    private func land() {
        guard turn != 0, let doc = document, let p = doc.page(at: startFirst + turn * perSpread) else {
            // A swipe that caught a turn and took it back: the marker returns to the spread still showing.
            if told { model?.pdfPageChanged() }
            removeStage(); return
        }
        super.go(to: p)
        let s = stage
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self, stage === s, link == nil else { return }
            removeStage()
            DispatchQueue.main.async { [weak self] in self?.drawAhead() }
        }
    }

    // MARK: Keys

    /// A page turned by a key or a click: the spreads slide a whole width, as a swipe that let go would, so every
    /// way of turning moves the page the same way. A key pressed mid-slide lands that turn and starts the next.
    func turn(_ dir: Int) {
        opening = nil
        guard paged, scaleFactor <= scaleFactorForSizeToFit * 1.01,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            if dir > 0, !canGoToNextPage { model?.reachedEnd() }
            dir > 0 ? goToNextPage(nil) : goToPreviousPage(nil)
            return
        }
        // PDFKit takes a moment to move its current page, so a turn caught mid-slide is counted from where it was going.
        var from = firstOfCurrent()
        if stage != nil {
            link?.invalidate(); link = nil
            from = startFirst + turn * perSpread
            if turn != 0, let p = document?.page(at: from) { super.go(to: p) }
            removeStage()
        }
        guard let doc = document else { return }
        let next = from + dir * perSpread
        if dir > 0, next >= doc.pageCount { model?.reachedEnd(); return }
        guard next >= 0, next < doc.pageCount, buildStage(from: from) else { return }
        turn = dir
        springTo(-CGFloat(dir) * bounds.width, velocity: 0)
    }

    // MARK: Swipes

    /// A trackpad swipe over the pages, caught at the window, since PDFKit's inner scroll view takes scroll events
    /// before this view sees them. False hands the event on to PDFKit as usual.
    func swipe(_ e: NSEvent) -> Bool {
        opening = nil
        guard paged, e.hasPreciseScrollingDeltas, !(e.phase.isEmpty && e.momentumPhase.isEmpty),
              scaleFactor <= scaleFactorForSizeToFit * 1.01 else { return false }
        // After the fingers lift, the spring owns the page; the trackpad's momentum is not more swiping.
        guard e.momentumPhase.isEmpty else { return true }
        // Deltas that follow the fingers, whichever scroll direction the Mac is set to.
        let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
        let dx = e.scrollingDeltaX * sign, dy = e.scrollingDeltaY * sign
        if e.phase.contains(.began) {
            axis = .none; moved = .zero; turned = false; samples = []
            // Caught mid-spring: carry on from where the strip is, still measured from its spread.
            if stage != nil {
                link?.invalidate(); link = nil
                if turn != 0, link == nil, x == target { removeStage() }
            }
            raw = x
        }
        if e.phase.contains(.changed) {
            moved.width += dx; moved.height += dy
            // Wait for 6 points of movement before deciding which way the fingers mean (hysteresis).
            if axis == .none, max(abs(moved.width), abs(moved.height)) > 6 {
                axis = abs(moved.width) >= abs(moved.height) ? .across : .down
                if axis == .across {
                    if stage == nil, !buildStage() { axis = .none; return true }
                    raw += moved.width
                    place(limit(raw))
                }
                return true
            }
            switch axis {
            case .across:
                raw += dx
                place(limit(raw))
                samples.append((e.timestamp, dx))
                samples.removeAll { e.timestamp - $0.t > 0.1 }
            case .down:
                // An up or down swipe turns one spread, as in an EPUB.
                if !turned, abs(moved.height) > 40 { turned = true; moved.height < 0 ? goToNextPage(nil) : goToPreviousPage(nil) }
            case .none: break
            }
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            if axis == .across, stage != nil {
                var v: CGFloat = 0
                if let a = samples.first, let b = samples.last, b.t > a.t { v = samples.dropFirst().reduce(0) { $0 + $1.dx } / CGFloat(b.t - a.t) }
                // Where the fingers were heading (Apple's projection, rate 0.99), measured against a quarter page.
                let w = bounds.width, aim = x + v * 0.1, count = document?.pageCount ?? 1
                // An eighth of a page is enough, and so is a flick the way they were already moving, however short.
                let flick = abs(v) > 300 && (v < 0) == (x < 0)
                var dir = aim < -w * 0.12 || (flick && x < 0) ? 1 : aim > w * 0.12 || (flick && x > 0) ? -1 : 0
                let next = startFirst + dir * perSpread
                if next < 0 || next >= count { dir = 0 }
                turn = dir
                springTo(-CGFloat(dir) * w, velocity: v)
            }
            axis = .none
        }
        return true
    }

    /// A right click opens Disce's own menu on a highlight, a selection or a figure, and nothing anywhere else: PDFKit's zoom
    /// and display items already live in the View menu and the sidebar button.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let model else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        // Words selected inside a highlight come before the highlight around them.
        if model.selection != nil, model.pdfSelected(at: p) { return model.contextMenu(mark: nil, at: nil) }
        if let (id, r) = model.pdfMark(at: p) { return model.contextMenu(mark: id, at: r) }
        // Words selected elsewhere don't matter to a figure under the pointer; words selected in it do.
        if !model.pdfSelected(at: p), let menu = model.pdfFigureMenu(at: p) { return menu }
        if currentSelection == nil, model.pdfSelectListing(at: p) { return model.contextMenu(mark: nil, at: model.selection?.rect) }
        return model.contextMenu(mark: nil, at: nil)
    }

    override func setFrameSize(_ size: NSSize) {
        // A resize mid-swipe lays the pages out again, so the strip gives way to them.
        if stage != nil { link?.invalidate(); link = nil; removeStage() }
        super.setFrameSize(size)
    }

    /// The page the book opens on, or was on when the layout changed. The window grows from nothing as it opens, a new
    /// layout rescales the pages, and PDFKit, which scales them to fit, loses the page as they settle: Scroll landed a
    /// screen back, at the foot of the page before. So the view goes there again each time it's laid out, until the
    /// reader moves the page or the pages have settled.
    var opening: PDFPage? {
        didSet { if opening != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.opening = nil } } }
    }

    override func layout() {
        super.layout()
        if let p = opening, bounds.width > 0 { super.go(to: p) }
    }

    override func go(to page: PDFPage) { opening = nil; super.go(to: page) }
    override func go(to selection: PDFSelection) { opening = nil; super.go(to: selection) }
    override func go(to destination: PDFDestination) { opening = nil; super.go(to: destination) }
}

/// A PDF page drawn in the reader's theme. A PDF can't be restyled, so each piece of page PDFKit draws is drawn
/// as printed into a picture at the screen's own resolution, tinted (`Theme.pdfFilters`), and put in its place:
/// sharp at any size, in every layout, and in the pictures a page turn slides.
nonisolated final class ThemedPage: PDFPage {
    private static let images = CIContext()

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let clip = context.boundingBoxOfClipPath
        let area = (clip.isNull || clip.isInfinite || clip.width > 1e6 ? bounds(for: box) : clip).integral
        let look = (document as? ThemedDocument)?.look
        let tinted = look.map { drawTinted(box, $0.theme.pdfFilters(dark: $0.dark), area: area, to: context) } ?? false
        if !tinted { super.draw(with: box, to: context) }
        // The highlights go on last, in their own colours: on a tinted page, as they lie over the EPUB page's dark
        // paper. PDFKit doesn't show them itself (see `MarkAnnotation`).
        let dark = tinted && (look?.dark == true || look?.theme == .night)
        // PDFKit draws a page from its box's corner, but a highlight's bounds are in the page's own space: a book
        // whose pages start at (28, 28) had every highlight painted that far up and right of its words, where a
        // click couldn't find it.
        let corner = bounds(for: box).origin
        context.saveGState()
        context.translateBy(x: -corner.x, y: -corner.y)
        for case let a as MarkAnnotation in annotations where a.bounds.intersects(area.offsetBy(dx: corner.x, dy: corner.y)) {
            a.paint(in: context, dark: dark)
        }
        context.restoreGState()
    }

    /// The page as printed, tinted in the theme's colours; false, having drawn nothing, when the theme has no tint or
    /// the picture would be too big to make.
    private func drawTinted(_ box: PDFDisplayBox, _ filters: [CIFilter], area: CGRect, to context: CGContext) -> Bool {
        guard !filters.isEmpty else { return false }
        let t = context.userSpaceToDeviceSpaceTransform
        let scale = max(hypot(t.a, t.b), hypot(t.c, t.d), 1)
        let w = Int((area.width * scale).rounded(.up)), h = Int((area.height * scale).rounded(.up))
        guard w > 0, h > 0, w * h < 80_000_000,
              let bmp = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        bmp.setFillColor(.white)
        bmp.fill(CGRect(x: 0, y: 0, width: w, height: h))
        bmp.scaleBy(x: scale, y: scale)
        bmp.translateBy(x: -area.minX, y: -area.minY)
        super.draw(with: box, to: bmp)
        guard let drawn = bmp.makeImage() else { return true }
        var image = CIImage(cgImage: drawn)
        for f in filters { f.setValue(image, forKey: kCIInputImageKey); image = f.outputImage ?? image }
        guard let out = Self.images.createCGImage(image, from: CGRect(x: 0, y: 0, width: w, height: h)) else { return true }
        context.draw(out, in: CGRect(x: area.minX, y: area.minY, width: CGFloat(w) / scale, height: CGFloat(h) / scale))
        return true
    }
}

/// A highlight Disce drew on a PDF page, there to be found under a click. The page paints it (`ThemedPage`): PDFKit's
/// view lays a highlight on itself, a square multiplied over the words even on a dark page, without asking this
/// class, so it isn't shown.
nonisolated final class MarkAnnotation: PDFAnnotation {
    /// A line of a highlight, a note's marker beside it, or the frame round a figure highlighted itself.
    enum Shape { case line, marker, frame }
    private(set) var shape = Shape.line
    /// A marker still growing into place, drawn over the page meanwhile (`ReaderModel.bringInNoteMark`).
    var waits = false

    convenience init(_ bounds: CGRect, color: NSColor, shape: Shape = .line) {
        self.init(bounds: bounds, forType: .highlight, withProperties: nil)
        self.color = color
        self.shape = shape
        shouldDisplay = false
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {}

    /// One line of a highlight, as on a book's page: a band rounded at its ends, multiplied onto a light page as
    /// PDFKit lays a highlight on, and screened onto a dark one, which multiplying can't lighten. A marker is a disc in
    /// its meaning's colour with a note in it, as Books marks a highlight that has one.
    func paint(in ctx: CGContext, dark: Bool) {
        if waits { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(color.cgColor)
        if shape == .marker {
            ctx.fillEllipse(in: bounds)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.15))
            ctx.setLineWidth(0.4)
            ctx.strokeEllipse(in: bounds.insetBy(dx: 0.2, dy: 0.2))
            let s = bounds.width * 0.32
            ctx.setFillColor(.white)
            ctx.addPath(CGPath(roundedRect: CGRect(x: bounds.midX - s / 2, y: bounds.midY - s / 2, width: s, height: s),
                               cornerWidth: s * 0.3, cornerHeight: s * 0.3, transform: nil))
            ctx.fillPath()
            return
        }
        ctx.setBlendMode(dark ? .screen : .multiply)
        if shape == .frame {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(3)
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.strokePath()
            return
        }
        let r = min(2, bounds.height / 4)
        ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
    }
}

/// A PDF the reader opens. Its pages are `ThemedPage`s, drawn in the colours of the window showing it, since each
/// window can have its own theme. Being its own delegate, it makes its pages itself.
nonisolated final class ThemedDocument: PDFDocument, PDFDocumentDelegate {
    typealias Look = (theme: ReaderSettings.Theme, dark: Bool)

    /// PDFKit draws pages on its own threads while the window changes the colours.
    private let held = Mutex<Look>((.paper, false))
    var look: Look {
        get { held.withLock { $0 } }
        set { held.withLock { $0 = newValue } }
    }

    func classForPage() -> AnyClass { ThemedPage.self }
}
