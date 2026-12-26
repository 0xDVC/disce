import BookKit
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
    let pointer = Pointer()
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { g in layer(g.size) }
            .coordinateSpace(.named("layer"))
            .environment(pointer)
            // Hosted by AppKit, so it doesn't inherit the reader's color scheme; it takes the reader's own.
            .environment(\.colorScheme, model.dark ? .dark : .light)
            .animation(.smooth(duration: 0.22), value: model.openMark)
    }

    @ViewBuilder func layer(_ size: CGSize) -> some View {
        // Light on the book's lines, under the glass: the words he asked about while the book reads them, and the
        // words a page link under the answer rests on.
        if !model.readingLines.isEmpty {
            PageLight(lines: model.readingLines, kind: .reading).transition(.opacity.animation(.easeOut(duration: 0.25)))
        }
        PageLight(lines: model.litLines, kind: .quote)
            .opacity(model.quoteLit ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: model.quoteLit)
        // One piece of glass for asking, from the words selected to the answer, always there to move between them.
        AskGlass(model: model, size: size, hits: hits)
            .task(id: model.askStage) { await model.lightReading() }
        if let ref = model.openMark, !model.asking, let h = model.mark(ref.id) {
            let r = model.markRect
            let w = NoteCard.width, need: CGFloat = 190
            // Below the words when the card fits there, else on whichever side has more room; the note fits itself to it.
            // Above, it stops short of the title bar, which would cover its first lines.
            // Words that run from near the top to near the foot, as across two pages of a spread, leave room on
            // neither side: then the card stands at the foot of the page, over the words, rather than past the window.
            let under = size.height - r.maxY - 20, over = r.minY - 20 - PageArea.bar
            let fits = under >= need || over >= need
            let below = fits && (under >= need || under >= over)
            let room = fits ? (below ? under : over) : size.height - PageArea.bar - 20
            NoteCard(model: model, mark: h, room: room, hits: hits)
                .frame(width: w)
                .fixedSize(horizontal: false, vertical: true)
                .id(h.id)
                .offset(x: clamp(r.midX, w / 2, size.width - w / 2) - w / 2,
                        y: below ? r.maxY + 10 : fits ? -(size.height - r.minY + 10) : -10)
                .frame(width: size.width, height: size.height, alignment: below ? .topLeading : .bottomLeading)
                // It arrives as the glass does, on one spring, from a little smaller and soft beside the words.
                .transition(reduce ? .opacity : .modifier(active: Arriving(on: false, from: below ? .top : .bottom),
                                                          identity: Arriving(on: true, from: below ? .top : .bottom))
                    .animation(.spring(duration: 0.36 * AskTiming.k, bounce: 0)))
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
        if let f = model.figure {
            FigureZoom(model: model, figure: f, size: size)
                .hitFrame(hits, .figure)
                .id(f.id)
        }
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// A note card on its way in or out: soft and clear, a little towards the words it opens from. No scale: the card
/// is placed inside a frame the size of the page, which would scale about the page's middle, not the words.
private struct Arriving: ViewModifier {
    let on: Bool
    let from: UnitPoint
    func body(content: Content) -> some View {
        content
            .offset(y: on ? 0 : from == .top ? -10 : 10)
            .blur(radius: on ? 0 : 6)
            .opacity(on ? 1 : 0)
    }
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
            .onAppear { withAnimation(.settling(0.18)) { here = true } }
    }
}

/// Where the pointer is over the page layer, in its coordinates; nil when it's elsewhere.
@Observable final class Pointer {
    var at: CGPoint?
}

/// Hover for a view on the page layer, worked out from its frame and the pointer `LayerHost` passes on.
private struct PointerHover: ViewModifier {
    let action: (Bool) -> Void
    @Environment(Pointer.self) private var pointer: Pointer?
    @State private var frame: CGRect = .null
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("layer")) } action: { frame = $0; update() }
            .onChange(of: pointer?.at) { update() }
            .onDisappear { if over { over = false; action(false) } }
    }

    private func update() {
        let now = pointer?.at.map(frame.contains) ?? false
        if now != over { over = now; action(now) }
    }
}

extension View {
    /// `onHover` for views on the page layer.
    func onPointer(_ action: @escaping (Bool) -> Void) -> some View { modifier(PointerHover(action: action)) }
}

/// Frames of the floating controls, so the layer above the web view takes clicks only on them.
final class HitFrames {
    enum Control: Hashable { case glass, pebbles, card, cardPebble, figure }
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
    /// Only the controls showing now. A card put away with its highlight (Remove Highlight in its ⋯ menu) left its frame
    /// behind as it faded, and words under where it had been could no longer be selected.
    var frames: [HitFrames.Control: CGRect] {
        let m = rootView.model
        return rootView.hits.frames.filter { c, _ in
            switch c {
            case .glass, .pebbles: m.askStage != .hidden
            case .card, .cardPebble: m.openMark != nil && !m.asking
            case .figure: m.figure != nil
            }
        }
    }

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
    // SwiftUI's own hover never reaches the views on the glass, so the pointer is passed to them from here.
    override func mouseMoved(with e: NSEvent) { point(e); super.mouseMoved(with: e) }
    override func mouseEntered(with e: NSEvent) { point(e); super.mouseEntered(with: e) }
    override func mouseExited(with e: NSEvent) { rootView.pointer.at = nil; super.mouseExited(with: e) }
    private func point(_ e: NSEvent) {
        var p = convert(e.locationInWindow, from: nil)
        if !isFlipped { p.y = bounds.height - p.y }
        rootView.pointer.at = p
    }
    override func scrollWheel(with e: NSEvent) {
        var p = convert(e.locationInWindow, from: nil)
        if !isFlipped { p.y = bounds.height - p.y }
        let held = frames.filter { [.card, .cardPebble, .glass, .pebbles].contains($0.key) }.values
        if !held.contains(where: { $0.contains(p) }) { super.scrollWheel(with: e) }
    }
}
