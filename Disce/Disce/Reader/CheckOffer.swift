import SwiftUI

/* ─────────────────────────────────────────────────────────
 * CHECK OFFER STORYBOARD (the page's foot, after a section)
 *
 * Read top-to-bottom. Each value is ms after the offer is made.
 *
 *    0ms   the page lands; the page number gives way
 *  250ms   the pill arrives                     y 10 → 0, scale 0.96 → 1, opacity 0 → 1
 *  330ms   Later buds out of its right end      the glass morphs out of the pill
 *  400ms   the speech bubble bounces once
 *
 * Hover   the pill takes the reader's hover fill and its bubble turns coral;
 *         Later's × darkens from grey and fills (in 120ms, out 200ms)
 * Press   the pill gives to 0.97 and Later to 0.9, as the reader's buttons do
 * Later   the × dissolves into its glass; 140ms on, the pill sinks 8 and fades
 * Check   the pill lifts 6 and grows to 1.04 as it fades, coming forward as
 *         the page falls back behind practice
 * Reduce Motion keeps only the fades.
 *
 * It stays mounted and plays its own way out before it goes: Liquid Glass
 * taken out of the view tree vanishes in a frame, whatever its transition.
 * ───────────────────────────────────────────────────────── */

/// The offer to check what he just read: easy to see arrive, easy to read past, and plainly taken or put off.
struct CheckOffer: View {
    let model: ReaderModel

    private enum Timing {
        static let pill = 250     // the pill arrives
        static let later = 330    // Later buds out of it
        static let bounce = 400   // the bubble bounces once
        static let melt = 140     // Later dissolves before the pill goes
        static let leave = 220    // the way out has played
    }

    private enum Pill {
        static let rise = 10.0
        static let fromScale = 0.96
        static let spring = Animation.spring(duration: 0.4, bounce: 0.15)
        static let pressed = 0.97
    }

    private enum Later {
        static let melt = Animation.spring(duration: 0.25, bounce: 0)
    }

    private enum Hover {
        static let fill = 0.06
        static let into = Animation.easeOut(duration: 0.12)
        static let out = Animation.easeOut(duration: 0.2)
    }

    private enum Leave {
        static let sink = 8.0     // Later: down and away
        static let lift = -6.0    // Check: up and towards him
        static let grow = 1.04
        static let animation = Animation.settling(0.2)
    }

    /// Where the offer is in its life on the page, in order.
    private enum Phase { case away, pill, whole, melted, sunk, taken }
    nonisolated private enum Part { case pill, later }

    /// The offer on screen, kept through its way out after the model has let it go.
    @State private var shown: Practice.Stretch?
    @State private var phase = Phase.away
    @State private var bounce = 0
    @State private var overPill = false
    @State private var overLater = false
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// The offer the page has now: none while Highlight Removed holds the page's foot, or while a highlight's card is
    /// open, which can reach down over the foot: the pill sat on Ask's question field. It comes back when it closes.
    private var offer: Practice.Stretch? { model.removed == nil && model.openMark == nil ? model.invite : nil }

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if let shown { capsule(shown) }
        }
        .task(id: offer) {
            if let offer { await arrive(offer) } else if shown != nil { await leave() }
        }
    }

    private func capsule(_ offer: Practice.Stretch) -> some View {
        let moving = !reduce
        return GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button { model.acceptCheck() } label: { pill(offer) }
                    .buttonStyle(Pressed(scale: Pill.pressed))
                    .onHover { on in withAnimation(on ? Hover.into : Hover.out) { overPill = on } }
                // Later's place is kept while it's away, so the pill stays where it arrived. Taken out of the
                // container, its glass dissolves, as it budded out of the pill's on the way in.
                ZStack {
                    if phase == .whole || phase == .taken || (reduce && phase == .sunk) { later }
                }
                .frame(width: 40, height: 40)
            }
        }
        .opacity([.pill, .whole, .melted].contains(phase) ? 1 : 0)
        .offset(y: !moving ? 0 : phase == .away ? Pill.rise : phase == .sunk ? Leave.sink : phase == .taken ? Leave.lift : 0)
        .scaleEffect(!moving ? 1 : phase == .away ? Pill.fromScale : phase == .taken ? Leave.grow : 1)
        .allowsHitTesting(phase == .pill || phase == .whole)
    }

    private func pill(_ offer: Practice.Stretch) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "text.bubble")
                // Named colours, not .primary: SwiftUI can't blend coral into .primary and fades through clear.
                .foregroundStyle(overPill ? Color.coral : Color(nsColor: .labelColor))
                .symbolEffect(.bounce, value: bounce)
            Text(offer.again ? "Answer what you missed" : offer.latest ? "Recall where you left off" : "Check what you just read")
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 18).frame(height: 40)
        .background(Capsule().fill(Color.primary.opacity(overPill ? Hover.fill : 0)))
        .contentShape(Capsule())
        .glassEffect(.regular, in: .capsule)
        .glassEffectID(Part.pill, in: glass)
    }

    private var later: some View {
        Button { model.declineCheck() } label: {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: overLater ? .labelColor : .secondaryLabelColor))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.primary.opacity(overLater ? Hover.fill : 0)))
                .contentShape(Circle())
                .glassEffect(.regular, in: .circle)
                .glassEffectID(Part.later, in: glass)
        }
        .buttonStyle(Pressed())
        .onHover { on in withAnimation(on ? Hover.into : Hover.out) { overLater = on } }
        .help("Later")
        .accessibilityLabel("Later")
    }

    private func arrive(_ offer: Practice.Stretch) async {
        // Already on the page, or on its way out: it comes straight back rather than starting over.
        if shown != nil {
            shown = offer
            withAnimation(Pill.spring) { phase = .whole }
            return
        }
        shown = offer
        guard await wait(Timing.pill) else { return }
        guard !reduce else { withAnimation(.easeOut(duration: 0.2)) { phase = .whole }; return }
        withAnimation(Pill.spring) { phase = .pill }
        guard await wait(Timing.later - Timing.pill) else { return }
        withAnimation(Pill.spring) { phase = .whole }
        guard await wait(Timing.bounce - Timing.later) else { return }
        bounce += 1
    }

    /// Taken, it comes forward as practice takes the page; otherwise Later dissolves and it sinks away.
    private func leave() async {
        if reduce {
            withAnimation(.easeOut(duration: 0.2)) { phase = .sunk }
        } else if model.practicing {
            withAnimation(Leave.animation) { phase = .taken }
        } else {
            withAnimation(Later.melt) { phase = .melted }
            guard await wait(Timing.melt) else { return }
            withAnimation(Leave.animation) { phase = .sunk }
        }
        guard await wait(Timing.leave) else { return }
        shown = nil
        phase = .away
    }

    private func wait(_ ms: Int) async -> Bool { (try? await Task.sleep(for: .milliseconds(ms))) != nil }
}
