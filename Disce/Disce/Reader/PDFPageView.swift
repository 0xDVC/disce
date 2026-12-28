import PDFKit
import SwiftUI

/// The PDF page: PDFKit's own view, as the PDF was printed, under the same floating layer as an EPUB page,
/// so selecting words and clicking highlights work the same way in both.
struct PDFPageView: NSViewRepresentable {
    let model: ReaderModel
    /// The title bar's height: a scrolling PDF starts below it and passes under it.
    let top: CGFloat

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
        view.delegate = LinkGate.shared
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
        let layer = LayerHost(rootView: PageLayer(model: model))
        // PDFKit's own view swallows the mouse while it selects, so the reader learns the selection is final
        // from the window: once the button comes up over the page, after PDFKit has finished with it. A click on
        // the capsule or a card belongs to them, not to the page under them.
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak view, weak layer] event in
            if let view, let layer, event.window === view.window, !layer.takes(event), !view.onShowMark(event) {
                let p = view.convert(event.locationInWindow, from: nil)
                let opens = !view.draggedOffFigure
                if view.bounds.contains(p) { DispatchQueue.main.async { model.pdfMouseUp(at: p, opens: opens) } }
            }
            return event
        }

        context.coordinator.wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view, weak layer] event in
            guard let view, event.window === view.window, view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
            // Scrolling over a card floating on the page (Ask's conversation, a note, a figure) scrolls the card,
            // never the pages under it.
            if layer?.takes(event) == true { return event }
            return view.swipe(event) ? nil : event
        }
        context.coordinator.keys = pageKeys(model, in: view)
        return layer.over(view)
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

/// Which of a PDF's links may open: left to PDFKit, a link of any kind would. An object of its own, since PDFKit passes
/// the view's own delegate calls on to its delegate, and a view that was its own delegate looped until it crashed.
final class LinkGate: NSObject, PDFViewDelegate {
    static let shared = LinkGate()
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        if url.opensOutside { NSWorkspace.shared.open(url) }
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
    // A press on a figure is the figure's, as a picture's is in a book: PDFKit started selecting at the label nearest
    // it, and a drag that began on a chart took the rest of the page with it, Ask's field opening over the lot.
    // A click there opens the figure; a drag selects nothing. ⇧ still carries words selected on into a figure.
    override func mouseDown(with e: NSEvent) {
        figurePress = nil
        draggedOffFigure = false
        if clicks.down(count: e.clickCount, at: e.timestamp) { return }
        if !e.modifierFlags.contains(.shift), model?.pdfFigureFound(at: convert(e.locationInWindow, from: nil)) != nil {
            figurePress = e.locationInWindow
            window?.makeFirstResponder(self)
            clearSelection()
            return
        }
        super.mouseDown(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        if let at = figurePress {
            if hypot(e.locationInWindow.x - at.x, e.locationInWindow.y - at.y) > 4 { draggedOffFigure = true }
            return
        }
        if !clicks.stray { super.mouseDragged(with: e) }
    }
    override func mouseUp(with e: NSEvent) { if !clicks.stray, figurePress == nil { super.mouseUp(with: e) } }
    private var clicks = Clicks()
    /// Where a press on a figure went down, until the next press.
    private var figurePress: NSPoint?
    /// Whether the press on a figure moved: a drag there opens nothing.
    private(set) var draggedOffFigure = false

    /// The Show Me marks, in the pages' own scrolling view, so a mark moves with its page in the same frame: laid over
    /// the view, they were placed again after each step of a scroll, and trailed the page by a line or more.
    private var marks: [String: (view: MarkHost, mark: ShowMark)] = [:]
    private var markPaper: Color?

    func showMarks(_ list: [ShowMark], paper: Color, open: @escaping (String) -> Void) {
        guard let doc = documentView, let pdf = document else { return }
        for (id, m) in marks where !list.contains(where: { $0.id == id }) { m.view.removeFromSuperview(); marks[id] = nil }
        let recolour = paper != markPaper
        markPaper = paper
        for m in list {
            guard let pg = pdf.page(at: m.page) else { continue }
            let old = marks[m.id]?.view
            let mark = ShowMeMark(mark: m, paper: paper, hover: old?.rootView.hover ?? false) { open(m.id) }
            let view = old ?? MarkHost(rootView: mark)
            view.sizingOptions = []
            view.toolTip = m.coming ? "Show Me is drawing this" : "Show Me: \(m.title)"
            if recolour || marks[m.id].map({ $0.mark != m }) == true { view.rootView = mark }
            if view.superview !== doc { doc.addSubview(view) }
            let at = doc.convert(convert(m.at, from: pg), from: self)
            view.frame = CGRect(x: at.x - 15, y: at.y - 15, width: 30, height: 30)
            marks[m.id] = (view, m)
        }
    }

    /// A click on a Show Me mark is the mark's, not the page's.
    func onShowMark(_ e: NSEvent) -> Bool {
        marks.values.contains { m in
            guard let doc = m.view.superview else { return false }
            return m.view.frame.contains(doc.convert(e.locationInWindow, from: nil))
        }
    }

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

    private var fingers = TrackpadSwipe()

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

    var perSpread: Int { displayMode == .twoUp || displayMode == .twoUpContinuous ? 2 : 1 }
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
        let delta = TrackpadSwipe.delta(e)
        if e.phase.contains(.began) {
            fingers = TrackpadSwipe()
            // Caught mid-spring: carry on from where the strip is, still measured from its spread.
            if stage != nil {
                link?.invalidate(); link = nil
                if turn != 0, x == target { removeStage() }
            }
            raw = x
        }
        if e.phase.contains(.changed) {
            if fingers.move(delta) {
                if fingers.axis == .across {
                    if stage == nil, !buildStage() { fingers.rest(); return true }
                    raw += fingers.moved.width
                    place(limit(raw))
                }
                return true
            }
            switch fingers.axis {
            case .across:
                raw += delta.width
                place(limit(raw))
                fingers.sample(delta.width, at: e.timestamp)
            case .down:
                // An up or down swipe turns one spread, as in an EPUB.
                if let dir = fingers.turn() { dir > 0 ? goToNextPage(nil) : goToPreviousPage(nil) }
            case .none: break
            }
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
            if fingers.axis == .across, stage != nil {
                let v = fingers.velocity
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
            fingers.rest()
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
        if let (id, r, _) = model.pdfMark(at: p) { return model.contextMenu(mark: id, at: r) }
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
    /// Disce goes to pages and selections; only a link on the page goes to a destination. Back returns from it, as from
    /// a link in a book: it went back past the page the link was on, to wherever the last jump had started.
    override func go(to destination: PDFDestination) {
        opening = nil
        model?.rememberForBack()
        super.go(to: destination)
    }
}
