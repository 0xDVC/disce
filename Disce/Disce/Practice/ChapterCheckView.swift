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

/// A chapter's connecting case as he answered it, and what the grader read in his answer.
struct Connected {
    let connection: Connection
    let answer: String
    let graded: Graded

    /// What the chapter's `recalled` event keeps of it, under \u{201C}connect\u{201D}: what the practice screen lists.
    var logged: [String: Any] {
        var d: [String: Any] = ["ideas": connection.ideas.map(\.id), "names": connection.ideas.map { $0.concept ?? $0.cue },
                                "case": connection.question, "answer": answer]
        if case .model(let v, let model, let retention) = graded {
            d["label"] = v.showed.rawValue
            d["missing"] = v.missing
            d["model"] = model
            d["retention"] = retention
        }
        return d
    }
}

/// Practice's opening step after a chapter read to its end: first \u{201C}What do you understand?\u{201D} in his own
/// words, with the book gone; then the chapter's key ideas in the author's words, ticked off by whether he had them;
/// last, a case where two of the ideas he read are at work together, as the socratic-tutor skill's final check ends
/// on one integrative problem. A check is a test, so the case gets no tutor: what he missed is in the cards.
/// `done` gets his words, the ideas he had and the case he answered when he finished, or nil words when he put it
/// off for the cards.
struct ChapterCheckStep: View {
    let check: ChapterCheck
    let risen: Bool
    @FocusState.Binding var typing: Bool
    let done: (_ words: String?, _ got: Set<String>, _ connected: Connected?) -> Void

    private enum Step { case recall, compare, connect }

    @State private var step = Step.recall
    @State private var words = ""
    @State private var got: Set<String> = []
    /// The case, written while he ticks his ideas off: nil until then, or when none passed the checks.
    @State private var connection: Connection?
    @State private var writing = false
    @State private var reply = ""
    @State private var graded: Graded?
    @State private var reading = false
    /// The two ideas are up in the book's words: after his answer is read, or at once when he wrote nothing.
    @State private var shown = false

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                ScrollView {
                    Group {
                        switch step {
                        case .recall: AnyView(recall)
                        case .compare: AnyView(compare)
                        case .connect: AnyView(connect)
                        }
                    }
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(.horizontal, 48)
                        .padding(.top, max(72, g.size.height * 0.16))
                        .padding(.bottom, 32)
                        .frame(maxWidth: .infinity)
                        .animation(.easeOut(duration: 0.2), value: step)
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
        // No case passed the checks: the check ends where it would have asked one.
        .onChange(of: writing) { if !writing, connection == nil, step == .connect { finish() } }
    }

    /// Whether the check ends on a case: two ideas he read to put together.
    private var connects: Bool { check.read.count >= 2 }

    /// The case is written once he's done recalling, while he ticks his ideas off; put off, it costs nothing.
    private func write() {
        guard connects, connection == nil, !writing else { return }
        writing = true
        Task {
            connection = await Gateway.shared.connect(check.read, chapter: check.title)
            writing = false
        }
    }

    /// Check reads his answer for both ideas and how one bears on the other; with nothing written, it shows the two
    /// ideas, as a card's Show Answer does, and nothing is sent.
    private func checkCase() {
        guard let c = connection, !shown, !reading else { return }
        typing = false
        guard !mine(reply).isEmpty else { return shown = true }
        reading = true
        Task {
            graded = await Gateway.shared.label(reply, concept: c.ideas.map { $0.concept ?? $0.cue }.joined(separator: " and "),
                                                passage: c.ideas.map(\.answer).joined(separator: "\n\n"), asked: c.question, pair: true)
            reading = false
            shown = true
        }
    }

    /// The next step, or the cards: the ideas to tick when the chapter has any, then the case when one was written.
    private func next() {
        switch step {
        case .recall:
            typing = false
            write()
            if !check.ideas.isEmpty { step = .compare } else if connects { step = .connect } else { finish() }
        case .compare:
            if writing || connection != nil { step = .connect } else { finish() }
        case .connect:
            finish()
        }
    }

    /// Ends the check; a case skipped before it was read isn't kept.
    private func finish() {
        done(mine(words), got, connection.flatMap { c in graded.map { Connected(connection: c, answer: mine(reply), graded: $0) } })
    }

    private func mine(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Steps

    private var recall: some View {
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
                // The bar runs as long as what he has written, not the room left for it.
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                ZStack(alignment: .topLeading) {
                    // The words, unseen, give the editor its height: one line to start, growing as he writes.
                    Text(words.isEmpty ? "The chapter, as you\u{2019}d explain it to a friend\u{2026}" : words.hasSuffix("\n") ? words + " " : words)
                        .font(.system(size: 15)).lineSpacing(3)
                        .padding(.leading, 5).padding(.vertical, 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .hidden()
                    TextEditor(text: $words)
                        .font(.system(size: 15))
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .scrollDisabled(true)
                        .focused($typing)
                    if words.isEmpty {
                        Text("The chapter, as you\u{2019}d explain it to a friend\u{2026}")
                            .font(.system(size: 15)).foregroundStyle(.tertiary)
                            .padding(.leading, 5).allowsHitTesting(false)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            // Below the words is still the field: a click anywhere there puts the caret in.
            .frame(minHeight: 150, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { typing = true }
            .padding(.top, 28)
            .rises(risen)
        }
    }

    private var compare: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("End of \(check.title)")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
            Text("Which of these did you have?")
                .font(.system(size: 30, design: .serif)).tracking(-0.4)
                .padding(.top, 10)
            Text("The chapter\u{2019}s key ideas, in the author\u{2019}s words. Tick the ones you said, even roughly. The rest come back tomorrow.")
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

    private var connect: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("End of \(check.title)")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
            Text("Put two ideas together")
                .font(.system(size: 30, design: .serif)).tracking(-0.4)
                .padding(.top, 10)
            Text("A case the chapter doesn\u{2019}t give, where two of its ideas are at work. Say what happens, and why.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .padding(.top, 10)
            if let c = connection {
                Text(c.question)
                    .font(.system(size: 20, design: .serif)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 28)
                // Once the ideas are up, an empty field has nothing left to say.
                if !shown || !mine(reply).isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                        if !shown && !reading {
                            TextField("Your answer, and why", text: $reply, axis: .vertical)
                                .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(3...10)
                                .focused($typing)
                        } else {
                            Text(mine(reply)).font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(2)
                                .textSelection(.enabled)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                }
                if reading {
                    Text("Reading your answer\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                        .padding(.leading, 15).padding(.top, 10)
                } else if shown {
                    if let graded { verdict(graded).padding(.leading, 15).padding(.top, 10) }
                    // The two ideas it took, in the author's words: what to check his answer against.
                    VStack(alignment: .leading, spacing: 20) { ForEach(c.ideas) { BookWords(idea: $0) } }
                        .padding(.top, 24)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                }
            } else {
                Text("Finding two ideas to put together\u{2026}")
                    .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                    .padding(.top, 28)
            }
        }
        .animation(.easeOut(duration: 0.2), value: shown)
        .task(id: connection?.question) { if connection != nil { typing = true } }
    }

    /// What the grader read, as a card's verdict says it: only what isn't there yet, else how far he got.
    @ViewBuilder private func verdict(_ g: Graded) -> some View {
        if case .model(let v, _, _) = g {
            let gap = v.missing.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            Text(gap.isEmpty ? v.showed.rating.name : "Missing: \(gap)")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .help(v.missing)
        }
    }

    /// Later puts the check off and goes on to the day's cards; Esc still gives the page back from anywhere. At the
    /// case, Skip ends the check without it, and Check has his answer read. Never greyed: a disabled tinted capsule
    /// all but vanishes, so Check waits on its own.
    private var controls: some View {
        let asking = step == .connect && !shown
        return GlassEffectContainer(spacing: 10) {
        HStack(spacing: 10) {
            if step != .connect {
                Button { typing = false; done(nil, [], nil) } label: { Text("Later").frame(minWidth: 72) }
                    .buttonStyle(.glass)
            } else if asking {
                Button { typing = false; finish() } label: { Text("Skip").frame(minWidth: 72) }
                    .buttonStyle(.glass)
            }
            Button { if asking { checkCase() } else { next() } } label: {
                Text(step == .recall && !check.ideas.isEmpty ? "Compare with the Book"
                     : asking ? (mine(reply).isEmpty ? "Show Answer" : "Check") : "Continue")
                    .frame(minWidth: 72).foregroundStyle(.white)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.glassProminent).tint(.coralFill)
        }
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }
}

/// One idea's words as the book has them, under the section they're from.
private struct BookWords: View {
    let idea: Card

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5).fill(Meaning.key.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 6) {
                Text([chapterLabel(idea.section), idea.page.map { "page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
                words.lineSpacing(3).textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var words: Text {
        let book = Font.system(size: 16, design: .serif).italic()
        guard let lead = idea.lead, idea.answer.hasPrefix(lead) else { return Text(idea.answer).font(book) }
        return Text(lead).font(.system(size: 16, weight: .semibold, design: .serif).italic())
            + Text(idea.answer.dropFirst(lead.count)).font(book)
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
                    .foregroundStyle(on ? AnyShapeStyle(Color.coral) : AnyShapeStyle(.tertiary))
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
struct PressRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(configuration.isPressed ? 0.06 : 0)))
    }
}
