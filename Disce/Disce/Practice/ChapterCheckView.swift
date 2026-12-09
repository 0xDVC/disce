import SwiftUI

/* ─────────────────────────────────────────────────────────
 * TAKEOVER STORYBOARD (a chapter's end, Check This Chapter, or Practice)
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

/// The practice space that takes over the book: first \u{201C}What do you understand?\u{201D} in his own words, with the book
/// gone; then the chapter's key ideas in the author's words, ticked off by whether he had them.
struct ChapterCheckView: View {
    let model: ReaderModel
    let check: ChapterCheck

    private enum Step { case recall, compare }

    @State private var leaving = false
    /// What leaving records: his words when he finished, nil when he put it off.
    @State private var result: String?
    @State private var step = Step.recall
    @State private var words = ""
    @State private var got: Set<String> = []
    @FocusState private var typing: Bool

    var body: some View {
        Takeover(background: model.settings.theme.background, dark: model.settings.theme == .night, leaving: leaving,
                 recede: { model.receded = $0 }, arrived: { typing = true }, gone: { model.closeCheck(words: result, got: got) }) { risen in
            GeometryReader { g in
                VStack(spacing: 0) {
                    ScrollView {
                        Group { step == .recall ? AnyView(recall(risen)) : AnyView(compare) }
                            .frame(maxWidth: 560, alignment: .leading)
                            .padding(.horizontal, 48)
                            .padding(.top, max(72, g.size.height * 0.16))
                            .padding(.bottom, 32)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // The words fade into the paper above the buttons instead of running under them.
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                        }
                    }
                    controls
                        .padding(.top, 6)
                        .padding(.bottom, 28)
                        .rises(risen)
                }
            }
        }
    }

    // MARK: Steps

    private func recall(_ risen: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("End of \(check.title)")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
            Text("What do you understand?")
                .font(.system(size: 30, design: .serif)).tracking(-0.4)
                .padding(.top, 10)
            Text("Say it in your own words, before looking back. A few sentences is enough.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .padding(.top, 10)
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                TextEditor(text: $words)
                    .font(.system(size: 15))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .focused($typing)
                    .frame(minHeight: 150, alignment: .topLeading)
                    .overlay(alignment: .topLeading) {
                        if words.isEmpty {
                            Text("The chapter, as you\u{2019}d explain it to a friend\u{2026}")
                                .font(.system(size: 15)).foregroundStyle(.tertiary)
                                .padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 28)
            .rises(risen)
        }
    }

    private var compare: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("End of \(check.title)")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
            Text(check.ideas.isEmpty ? "Nothing to check yet" : "Which of these did you have?")
                .font(.system(size: 30, design: .serif)).tracking(-0.4)
                .padding(.top, 10)
            Text(check.ideas.isEmpty
                 ? "Mark the passages that matter as Key Idea while you read, and they\u{2019}ll be here next time."
                 : "The chapter\u{2019}s key ideas, in the author\u{2019}s words. Tick the ones you said, even roughly. The rest come back tomorrow.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .padding(.top, 10)
            let mine = words.trimmingCharacters(in: .whitespacesAndNewlines)
            if !mine.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                    Text(mine).font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(2)
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 24)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(check.ideas) { idea in
                    IdeaRow(idea: idea, on: got.contains(idea.id)) {
                        if got.contains(idea.id) { got.remove(idea.id) } else { got.insert(idea.id) }
                    }
                }
            }
            .padding(.top, 20)
            .padding(.horizontal, -10)
        }
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 10) {
        HStack(spacing: 10) {
            Button { leave(finished: false) } label: { Text("Later").frame(minWidth: 72) }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
            Button {
                if step == .recall, !check.ideas.isEmpty || !words.isEmpty { step = .compare; typing = false } else { leave(finished: true) }
            } label: {
                Text(step == .recall && !(check.ideas.isEmpty && words.isEmpty) ? "Compare with the Book" : "Done").frame(minWidth: 72).foregroundStyle(.background)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.glassProminent).tint(.primary)
        }
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }

    private func leave(finished: Bool) {
        guard !leaving else { return }
        typing = false
        result = finished ? words.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        leaving = true
    }
}

/// One of the chapter's ideas: a circle that fills when he had it, and the author's words with their bold lead.
private struct IdeaRow: View {
    let idea: Card
    let on: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                words.lineSpacing(3).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressRow())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var words: Text {
        let book = Font.system(size: 16, design: .serif)
        guard let lead = idea.lead, idea.answer.hasPrefix(lead) else { return Text(idea.answer).font(book) }
        return Text(lead).font(.system(size: 16, weight: .semibold, design: .serif)) + Text(idea.answer.dropFirst(lead.count)).font(book)
    }
}

/// A row that darkens the moment it's pressed, as a Mac list row does.
private struct PressRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(configuration.isPressed ? 0.06 : 0)))
    }
}
