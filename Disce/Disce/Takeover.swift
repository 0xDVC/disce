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

private enum Timing {
    static let frost = 0        // the book frosts over
    static let paper = 120      // paper fills in
    static let question = 220   // the question arrives
    static let field = 380      // the field and buttons rise
    static let leave = 220      // everything clears
}

private enum Frost {
    static let animation = Animation.easeOut(duration: 0.25)
}

private enum Paper {
    static let animation = Animation.easeOut(duration: 0.3)
}

private enum Question {
    static let fromScale = 1.03   // arrives from just in front of the page, as if coming towards you
    static let fromBlur = 6.0
    static let spring = Animation.spring(duration: 0.5, bounce: 0)
}

private enum Field {
    static let rise = 8.0
    static let spring = Animation.spring(duration: 0.4, bounce: 0)
}

private enum Leave {
    static let lift = 1.02
    static let animation = Animation.settling(0.22)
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
                .scaleEffect(reduce ? 1 : (stage >= 3 ? 1 : leaving ? Leave.lift : Question.fromScale))
                .blur(radius: reduce || stage >= 3 ? 0 : Question.fromBlur)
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
            withAnimation(Leave.animation) { stage = 0; recede(false) }
            Task { try? await Task.sleep(for: .milliseconds(Timing.leave)); gone() }
        }
    }

    private func arrive() async {
        Sound.arrive.play()
        let stages: [(Int, Int, Animation)] = [
            (1, Timing.frost, Frost.animation), (2, Timing.paper, Paper.animation),
            (3, Timing.question, Question.spring), (4, Timing.field, Field.spring),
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

    /// What scrolls fades into the paper above the buttons instead of running under them.
    func fadesAtFoot() -> some View {
        mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
            }
        }
    }
}

/// The one button to press next in a takeover: the tinted capsule, which \u{2318}Return presses too.
struct NextButton: View {
    let title: String
    let width: CGFloat
    let action: () -> Void

    init(_ title: String, width: CGFloat = 120, action: @escaping () -> Void) {
        self.title = title
        self.width = width
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title).frame(minWidth: width).foregroundStyle(.white) }
            .buttonStyle(.glassProminent).tint(.coralFill)
            .keyboardShortcut(.return, modifiers: .command)
    }
}

/// Anything else he can press beside it: a clear capsule.
struct QuietButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title).frame(minWidth: 72) }.buttonStyle(.glass)
    }
}

private struct Rise: ViewModifier {
    let risen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        content.offset(y: risen || reduce ? 0 : Field.rise).opacity(risen ? 1 : 0)
    }
}
