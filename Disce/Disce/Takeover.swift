import SwiftUI

/* ─────────────────────────────────────────────────────────
 * TAKEOVER STORYBOARD (practice, at a chapter's end or from ⇧⌘P)
 *
 * Read top-to-bottom. Each value is ms after the chapter ends.
 *
 *    0ms   the book frosts over                material 0 → 1
 *          and falls back behind it            page scale 1 → 0.96, blur 0 → 8
 *  120ms   paper fills in over the frost       paper 0 → 1 (the book is gone)
 *  220ms   the question arrives                scale 1.03 → 1, blur 6 → 0, opacity 0 → 1
 *  380ms   the field and buttons rise          y 8 → 0, opacity 0 → 1, caret in the field
 *
 * Leaving (Later, Done): everything at once in 220ms; the space lifts
 * (scale → 1.02) and clears, the paper and frost go, and the page comes
 * forward to meet you (scale 0.96 → 1, blur 8 → 0).
 * Reduce Motion keeps only the fades.
 * ───────────────────────────────────────────────────────── */

private enum TIMING {
    static let frost = 0        // the book frosts over
    static let paper = 120      // paper fills in
    static let question = 220   // the question arrives
    static let field = 380      // the field and buttons rise
    static let leave = 220      // everything clears
}

private enum FROST {
    static let animation = Animation.easeOut(duration: 0.25)
}

private enum PAPER {
    static let animation = Animation.easeOut(duration: 0.3)
}

private enum QUESTION {
    static let fromScale = 1.03   // arrives from just in front of the page, as if coming towards you
    static let fromBlur = 6.0
    static let spring = Animation.spring(duration: 0.5, bounce: 0)
}

private enum FIELD {
    static let rise = 8.0
    static let spring = Animation.spring(duration: 0.4, bounce: 0)
}

private enum LEAVE {
    static let lift = 1.02
    static let animation = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
}

/// The practice space's arrival over the book and its departure, shared by every takeover. The content gets whether
/// its controls have risen yet; `leaving` clears it all, and `gone` runs once the page is back.
struct Takeover<Content: View>: View {
    let background: Color
    let dark: Bool
    let leaving: Bool
    /// Moves the page behind the takeover back and forth.
    let recede: (Bool) -> Void
    var arrived: () -> Void = {}
    let gone: () -> Void
    @ViewBuilder let content: (_ risen: Bool) -> Content

    @State private var stage = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ZStack {
            // The frost and paper reach under the sidebar; the content stays beside it.
            Rectangle().fill(.regularMaterial).opacity(stage >= 1 ? 1 : 0).ignoresSafeArea()
            background.opacity(stage >= 2 ? 1 : 0).ignoresSafeArea()
            content(stage >= 4)
                .scaleEffect(reduce ? 1 : (stage >= 3 ? 1 : leaving ? LEAVE.lift : QUESTION.fromScale))
                .blur(radius: reduce || stage >= 3 ? 0 : QUESTION.fromBlur)
                .opacity(stage >= 3 ? 1 : 0)
        }
        .ignoresSafeArea(edges: .vertical)
        .preferredColorScheme(dark ? .dark : .light)
        .task { await arrive() }
        // However it goes (Later, Done, or a place chosen in Contents), the page is never left behind.
        .onDisappear { recede(false) }
        .onChange(of: leaving) {
            guard leaving else { return }
            Sound.leave.play()
            withAnimation(LEAVE.animation) { stage = 0; recede(false) }
            Task { try? await Task.sleep(for: .milliseconds(TIMING.leave)); gone() }
        }
    }

    private func arrive() async {
        Sound.arrive.play()
        let stages: [(Int, Int, Animation)] = [
            (1, TIMING.frost, FROST.animation), (2, TIMING.paper, PAPER.animation),
            (3, TIMING.question, QUESTION.spring), (4, TIMING.field, FIELD.spring),
        ]
        var at = 0
        for (s, when, animation) in stages {
            try? await Task.sleep(for: .milliseconds(when - at))
            at = when
            withAnimation(animation) {
                stage = s
                if s == 1 && !reduce { recede(true) }
            }
        }
        arrived()
    }
}

extension View {
    /// The takeover's field and buttons rise into place once the question has arrived.
    func rises(_ risen: Bool) -> some View { modifier(Rise(risen: risen)) }
}

private struct Rise: ViewModifier {
    let risen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        content.offset(y: risen || reduce ? 0 : FIELD.rise).opacity(risen ? 1 : 0)
    }
}
