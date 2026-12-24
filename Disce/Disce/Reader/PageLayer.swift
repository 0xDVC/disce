import SwiftUI

/// A note opened in place: its words in the book's type, the marker in link blue, and a quiet way to the notes.
struct FootnoteCard: View {
    let model: ReaderModel
    let note: Footnote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                (Text(note.marker).foregroundStyle(Color.coral).fontWeight(.medium) + Text("  ") + Text(note.text))
                    .font(.system(size: 14, design: .serif))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 240)
            .fixedSize(horizontal: false, vertical: true)
            if note.spine != nil {
                HStack {
                    Spacer()
                    Button("Go to Note") { model.goTo(note) }
                        .buttonStyle(.coralLink).font(.system(size: 12))
                        .focusEffectDisabled()
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
        .frame(width: 320)
    }
}

/// What floats over the page: the selection capsule and a highlight's card, in the page's own coordinates.
struct PageLayer: View {
    let model: ReaderModel
    /// Where the controls are, for the AppKit view this is in.
    let hits = HitFrames()

    var body: some View {
        GeometryReader { g in layer(g.size) }
            .coordinateSpace(.named("layer"))
            // Hosted by AppKit, so it doesn't inherit the reader's color scheme; it takes the reader's own.
            .environment(\.colorScheme, model.dark ? .dark : .light)
            .animation(.smooth(duration: 0.22), value: model.openMark)
            .animation(.smooth(duration: 0.24), value: model.asking)
    }

    @ViewBuilder func layer(_ size: CGSize) -> some View {
        if let s = model.selection {
            // Above the words unless that would put it in the title bar, as over a PDF page's first line.
            let h = SelectionCapsule.height, above = s.rect.minY - 8 - h > PageArea.bar
            // It grows a little out of the words (above them or below) and fades in; it leaves with a plain fade.
            // Kept barely there, as it shows on every selection. A new selection is a new capsule, not a slide; words
            // growing or shrinking under the arrow keys keep the one they have.
            SelectionCapsule(model: model, selection: s)
                .hitFrame(hits, .capsule)
                // The glass arrives as a material: growing out of the words, coming into focus as it does.
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.92, anchor: above ? .bottom : .top).combined(with: .opacity)
                        .combined(with: .modifier(active: Blurred(radius: 4), identity: Blurred(radius: 0)))
                        .animation(.spring(duration: 0.22, bounce: 0)),
                    removal: .scale(scale: 0.97, anchor: above ? .bottom : .top).combined(with: .opacity)
                        .animation(.easeOut(duration: 0.1))))
                .id(PageSelectionKey(s))
                // Kept inside the layer: past its edge it would still draw, but take no clicks. Words that fill the
                // page from top to foot get it over their last line.
                .position(x: clamp(model.capsuleX, 150, size.width - 150),
                          y: above ? s.rect.minY - 8 - h / 2 : min(s.rect.maxY + 8 + h / 2, size.height - h / 2 - 4))
        }
        if let ref = model.openMark, let h = model.mark(ref.id) {
            let r = model.markRect
            let w: CGFloat = model.asking ? 400 : 364, need: CGFloat = model.asking ? 320 : 250
            // Below the words when the card fits there, else on whichever side has more room; Ask and the note fit
            // themselves to it.
            // Above, it stops short of the title bar, which would cover its first lines.
            // Words that run from near the top to near the foot, as across two pages of a spread, leave room on
            // neither side: then the card stands at the foot of the page, over the words, rather than past the window.
            let under = size.height - r.maxY - 20, over = r.minY - 20 - PageArea.bar
            let fits = under >= need || over >= need
            let below = fits && (under >= need || under >= over)
            let room = fits ? (below ? under : over) : size.height - PageArea.bar - 20
            Group {
                if model.asking { AskCard(model: model, mark: h, room: room) } else { NoteCard(model: model, mark: h, room: room) }
            }
                .frame(width: w)
                .fixedSize(horizontal: false, vertical: true)
                .hitFrame(hits, .card)
                .id(h.id)
                .offset(x: clamp(r.midX, w / 2, size.width - w / 2) - w / 2,
                        y: below ? r.maxY + 10 : fits ? -(size.height - r.minY + 10) : -10)
                .frame(width: size.width, height: size.height, alignment: below ? .topLeading : .bottomLeading)
                .transition(.scale(scale: 0.96, anchor: below ? .top : .bottom).combined(with: .opacity))
        }
        // A note is a system popover pointing at its marker, as in Books: it grows from the marker, flips above
        // when there's no room below, and closes on Esc or a click anywhere else.
        let r = model.footnoteRect
        Color.clear
            .frame(width: max(r.width, 1), height: max(r.height, 1))
            .popover(isPresented: Binding(get: { model.footnote != nil }, set: { if !$0 { model.footnote = nil } }),
                     arrowEdge: .bottom) {
                if let note = model.footnote { FootnoteCard(model: model, note: note) }
            }
            .allowsHitTesting(false)
            .position(x: r.midX, y: r.midY)
        if let a = model.noteArrival {
            NoteArrivalMark(arrival: a).id(a.id)
        }
        // Show Me marks in a PDF page's margin, out of the way while a swipe slides pictures of the pages.
        if !model.sliding {
            ForEach(model.showMarks) { m in
                ShowMeMark(mark: m, paper: model.paper) { model.openShowMe(m.id) }
                    .hitFrame(hits, .showMe(m.id))
                    .position(m.at)
                    .transition(.scale(scale: 0.5).combined(with: .opacity).animation(.spring(duration: 0.32, bounce: 0.2)))
            }
        }
        if let f = model.figure {
            FigureZoom(model: model, figure: f, size: size)
                .hitFrame(hits, .figure)
                .id(f.id)
        }
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// A note's mark growing into a PDF page's margin with the note's first letter, drawn as the page paints it
/// (`MarkAnnotation.paint`).
private struct NoteArrivalMark: View {
    let arrival: ReaderModel.NoteArrival
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let w = arrival.rect.width
        Circle().fill(arrival.color)
            .overlay { RoundedRectangle(cornerRadius: w * 0.1).fill(.white).frame(width: w * 0.32, height: w * 0.32) }
            .frame(width: w, height: w)
            .scaleEffect(here || reduce ? 1 : 0.6)
            .opacity(here ? 1 : 0)
            .position(x: arrival.rect.midX, y: arrival.rect.midY)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)) { here = true } }
    }
}

/// Frames of the floating controls, so the layer above the web view takes clicks only on them.
final class HitFrames {
    enum Control: Hashable { case capsule, card, figure, showMe(String) }
    var frames: [Control: CGRect] = [:]
}

extension View {
    func hitFrame(_ hits: HitFrames, _ control: HitFrames.Control) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("layer")) } action: { hits.frames[control] = $0 }
            .onDisappear { hits.frames[control] = nil }
    }
}

/// Hosts the floating layer; clicks outside the capsule and card fall through to the page.
final class LayerHost: NSHostingView<PageLayer> {
    private var frames: [HitFrames.Control: CGRect] { rootView.hits.frames }

    /// The page with this layer over it, in one AppKit container that keeps the two the same size.
    func over(_ page: NSView) -> NSView {
        // The layer lies over the page in the page's own coordinates. A PDF runs up under the title bar, and the
        // title bar's safe area would push the layer's drawing down by its height while its hit areas stayed put.
        safeAreaRegions = []
        let box = NSView()
        for v in [page, self] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: box.leadingAnchor), v.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                                         v.topAnchor.constraint(equalTo: box.topAnchor), v.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
        }
        return box
    }

    /// Whether a click or a scroll is on one of the layer's controls, and so not the page's.
    func takes(_ e: NSEvent) -> Bool {
        guard let superview else { return false }
        return hitTest(superview.convert(e.locationInWindow, from: nil)) != nil
    }

    // A figure opened large has the menu it has on the page. SwiftUI let the click through to the page under it.
    override func rightMouseDown(with e: NSEvent) {
        if !figureMenu(e) { super.rightMouseDown(with: e) }
    }
    override func mouseDown(with e: NSEvent) {
        if !e.modifierFlags.contains(.control) || !figureMenu(e) { super.mouseDown(with: e) }
    }
    private func figureMenu(_ e: NSEvent) -> Bool {
        guard let menu = rootView.model.openFigureMenu else { return false }
        NSMenu.popUpContextMenu(menu, with: e, for: self)
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        var p = convert(point, from: superview)
        if !isFlipped { p.y = bounds.height - p.y }  // SwiftUI frames are measured from the top
        guard frames.values.contains(where: { $0.insetBy(dx: -2, dy: -2).contains(p) }) else { return nil }
        return super.hitTest(point)
    }

    /// A scroll an open card has no use for, over its passage or its field, stays with the card. AppKit handed it on to
    /// the page, which moved in the Scroll layout and closed the card.
    override func scrollWheel(with e: NSEvent) {
        var p = convert(e.locationInWindow, from: nil)
        if !isFlipped { p.y = bounds.height - p.y }
        if frames[.card]?.contains(p) != true { super.scrollWheel(with: e) }
    }
}
