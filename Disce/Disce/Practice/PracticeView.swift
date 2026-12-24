import SwiftUI

/// Today's practice for this book, over the book's own window: a chapter just read to its end is checked first, then
/// the day's cards, one at a time with the book gone. Recall first (typing is optional), then the book's own words, then an honest rating.
/// When the day's cards are done, it shows what he has kept. Esc or Later gives the page back.
struct PracticeSpace: View {
    let model: ReaderModel
    @State private var practice: Practice
    /// The tutoring of the card showing. A new one each time a card comes up.
    @State private var session: TutorSession?
    @State private var answer = ""
    @State private var started = Date()
    @State private var leaving = false
    /// A card or memory to go to once the page is back.
    @State private var goTo: Card?
    /// The book's term he's typing for the underlined phrase, in the bridge.
    @State private var term = ""
    /// When he last clicked Show Answer on a blank card instead of holding it: the reason shows for a few seconds, and
    /// ⌘Return pressed again meanwhile shows the answer.
    @State private var nudged: Date?
    @FocusState private var typing: Bool

    /// A chapter read to its end and not yet checked: practice opens on it, before the day's cards.
    @State private var chapter: ChapterCheck?

    init(model: ReaderModel) {
        self.model = model
        _practice = State(initialValue: Practice(book: model.record.id, focus: model.focus, drill: model.drill))
        // A section's one question comes on its own; the chapter's check waits for the chapter's end.
        _chapter = State(initialValue: model.focus == nil && model.drill == nil ? model.dueCheck() : nil)
    }

    var body: some View {
        Takeover(background: model.paper, dark: model.dark, leaving: leaving,
                 recede: { model.receded = $0 }, arrived: { typing = true }, gone: {
                     model.closePractice()
                     if let goTo { practice.open(goTo) }
                 }) { risen in
            if let chapter {
                ChapterCheckStep(check: chapter, risen: risen, typing: $typing) { words, got, connected in
                    if let words { model.recordCheck(chapter, words: words, got: got, connected: connected) }
                    Task {
                        await practice.reload()
                        // The card already up, its case found, stays: the check only came first.
                        if session?.card.id != practice.queue.first?.id { session = practice.queue.first.map(practice.tutor) }
                        withAnimation(.easeOut(duration: 0.2)) { self.chapter = nil }
                    }
                }
                .transition(.opacity.combined(with: .offset(y: -8)))
            } else {
            VStack(spacing: 0) {
                Group {
                    if !practice.loaded {
                        VStack(spacing: 12) {
                            ProgressView()
                            if let d = practice.drill {
                                Text("Getting questions on \u{201C}\(d.title)\u{201D} ready").font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let sent = practice.sentBack {
                        ReadAgainStep(sent: sent, go: go)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 8)).animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)),
                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                    } else if let card = practice.queue.first, let s = session {
                        CardView(card: card, cue: s.question, finding: s.finding, mixed: !s.among.isEmpty,
                                 prompt: s.novel == nil ? (s.opening == nil ? practice.prompt(card) : "In your own words") : s.whatIf ? "Your answer, and why"
                                     : s.among.isEmpty ? "Your answer" : "Which idea is at work, and how?",
                                 answer: $answer, shown: s.shown, graded: s.graded, skipped: s.skipped, reading: s.reading,
                                 first: s.first, turns: s.turns, asking: s.asking, offers: s.offers, term: $term,
                                 typing: $typing, check: check, ask: { m in act(s) { await s.take(m) } }, name: name,
                                 flagged: s.flagged, retires: s.novel == nil, flag: { flag(s, $0, $1) }, open: { go(card) })
                            .id("\(card.id)#\(practice.done)")
                            // A rated card lifts away softly and the next rises into its place, quick enough that
                            // pressing 1, 2 or 3 never waits on it.
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 8)).animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.15)),
                                removal: .opacity.combined(with: .offset(y: -8)).combined(with: .modifier(active: Blurred(radius: 2), identity: Blurred(radius: 0)))
                                    .animation(.easeOut(duration: 0.12))))
                    } else {
                        KeptView(practice: practice, model: model, go: go)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            .overlay(alignment: .top) { title.padding(.top, 16) }
            .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        // Esc gives the page back from anywhere in the space, the chapter's check included.
        .background { Button("Close Practice", action: leave).keyboardShortcut(.cancelAction).opacity(0) }
        .task {
            await practice.reload()
            session = practice.queue.first.map(practice.tutor)
        }
        // A highlight's question, or a new case at rung 2 and up, is written while he answers the card before. When it
        // isn't there yet, the field is his once it is.
        .task(id: session.map(ObjectIdentifier.init)) {
            guard let s = session else { return }
            let waited = s.waits
            if waited { await s.start() }
            guard session === s, !Task.isCancelled else { return }
            practice.prepareNext()
            guard waited else { return }
            try? await Task.sleep(for: .milliseconds(170))
            typing = true
        }
        // A highlight removed from the sidebar mid-practice: its card goes, and the next one comes up if it was showing.
        .onChange(of: model.marks.map(\.id)) { old, new in
            let gone = Set(old).subtracting(new)
            guard !gone.isEmpty else { return }
            practice.drop(highlights: Set(gone.map(\.uuidString)))
            guard session?.card.id != practice.queue.first?.id else { return }
            session?.end()
            session = practice.queue.first.map(practice.tutor)
            answer = ""
            started = .now
        }
        // The book's words come up: the page turns, and the field lets go.
        .onChange(of: session?.shown == true) { _, shown in
            guard shown else { return }
            Sound.flip.play()
            typing = false
        }
    }

    /// Where he is in the session, quiet in the band the window's title would use.
    private var title: some View {
        HStack(spacing: 4) {
            Text(practice.drill?.title ?? "Practice").foregroundStyle(.secondary).padding(.trailing, 4)
            if !practice.queue.isEmpty, practice.sentBack == nil {
                // Only the numbers roll; "of" stays put.
                Text("\(practice.done + 1)").contentTransition(.numericText(value: Double(practice.done)))
                Text("of")
                Text("\(practice.total)").contentTransition(.numericText(value: Double(practice.total)))
            }
        }
        .foregroundStyle(.tertiary)
        .font(.system(size: 13, weight: .semibold)).monospacedDigit()
        .animation(.easeOut(duration: 0.15), value: practice.done)
        .animation(.easeOut(duration: 0.15), value: practice.total)
        .allowsHitTesting(false)
    }

    /// Later and Show Answer until the words are up, then the three ratings (1, 2, 3 on the keyboard). Done at the end.
    /// Glass capsules over the page, like the reader's own; the one to press next is the tinted one.
    @ViewBuilder private var controls: some View {
        GlassEffectContainer(spacing: 10) {
            if let sent = practice.sentBack {
                HStack(spacing: 10) {
                    Button {
                        withAnimation { practice.sentBack = nil }
                        Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
                    } label: { Text(practice.queue.isEmpty ? "Not Now" : "Keep Practising").frame(minWidth: 72) }
                        .buttonStyle(.glass)
                    Button { if let c = sent.missed.first { go(c) } } label: {
                        Text("Read It Again").frame(minWidth: 120).foregroundStyle(.white)
                    }
                    .buttonStyle(.glassProminent).tint(.coralFill)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            } else if practice.queue.first == nil {
                // A chapter still waiting to be read again: the way back goes to its first missed passage.
                let again = practice.readAgain(in: model.record.id)
                HStack(spacing: 10) {
                    if practice.unasked > 0 {
                        Button(action: leave) { Text("Back to the Book").frame(minWidth: 72) }
                            .buttonStyle(.glass)
                        Button { more(practice.drill?.entry) } label: { Text("Keep Going").frame(minWidth: 120).foregroundStyle(.white) }
                            .buttonStyle(.glassProminent).tint(.coralFill)
                            .keyboardShortcut(.return, modifiers: .command)
                    } else if let again {
                        Button(action: leave) { Text("Back to the Book").frame(minWidth: 72) }
                            .buttonStyle(.glass)
                        Button { go(again) } label: { Text("Read It Again").frame(minWidth: 120).foregroundStyle(.white) }
                            .buttonStyle(.glassProminent).tint(.coralFill)
                            .keyboardShortcut(.return, modifiers: .command)
                    } else if let skim = practice.skimmed.first(where: { $0.book == model.record.id }) {
                        // Pages that went by too quickly: the way back goes to the first of them.
                        Button(action: leave) { Text("Back to the Book").frame(minWidth: 72) }
                            .buttonStyle(.glass)
                        Button { go(skim) } label: { Text("Read Them").frame(minWidth: 120).foregroundStyle(.white) }
                            .buttonStyle(.glassProminent).tint(.coralFill)
                            .keyboardShortcut(.return, modifiers: .command)
                    } else {
                        // A key that's missing or refused is put right in Settings, so the way there is here.
                        if let t = practice.trouble, Gateway.inSettings(t) != nil {
                            SettingsButton { Text("Open Settings").frame(minWidth: 72) }
                                .buttonStyle(.glass)
                        }
                        if practice.loaded, practice.trouble == nil, let id = practice.drill?.entry ?? model.chapterEntry {
                            Button { more(id) } label: { Text("Ask Me More").frame(minWidth: 72) }
                                .buttonStyle(.glass)
                                .help("More questions on this chapter, now")
                        }
                        Button(action: leave) { Text("Back to the Book").frame(minWidth: 120).foregroundStyle(.white) }
                            .buttonStyle(.glassProminent).tint(.coralFill)
                            .keyboardShortcut(.return, modifiers: .command)
                    }
                }
            } else if let s = session, s.shown {
                // The model's reading is a suggestion: its rating is the tinted one, and ⌘Return takes it.
                let suggested = s.suggested
                HStack(spacing: 10) {
                    ForEach(Rating.allCases, id: \.self) { r in
                        let help = practice.preview(r).map { $0 == 1 ? "Again tomorrow" : "Again in \($0) days" } ?? ""
                        if r == suggested {
                            Button { rate(r) } label: { Text(r.name).frame(minWidth: 92).foregroundStyle(.white) }
                                .buttonStyle(.glassProminent).tint(.coralFill)
                                .keyboardShortcut(KeyEquivalent(Character(String(r.rawValue))), modifiers: [])
                                .help(help)
                        } else {
                            Button { rate(r) } label: { Text(r.name).frame(minWidth: 92) }
                                .buttonStyle(.glass)
                                .keyboardShortcut(KeyEquivalent(Character(String(r.rawValue))), modifiers: [])
                                .help(help)
                        }
                    }
                }
                .background {
                    if let suggested {
                        Button("Take Suggestion") { rate(suggested) }.keyboardShortcut(.return, modifiers: .command).opacity(0)
                    }
                }
            } else {
                // Check reads what he wrote. With nothing written on a cold card, the book's words come up only when
                // Show Answer is held: a click says why.
                let blank = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && session?.turns.isEmpty != false
                VStack(spacing: 10) {
                    if blank, nudged != nil {
                        Text("Try it first: even a wrong guess helps it stick. Hold to see the answer.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .transition(.opacity.combined(with: .offset(y: 4)))
                    }
                    HStack(spacing: 10) {
                        Button(action: leave) { Text("Later").frame(minWidth: 72) }
                            .buttonStyle(.glass)
                        if blank {
                            HoldToShow(show: check, clicked: nudge)
                                .background {
                                    // From the keyboard: ⌘Return once says why, and again while it shows, shows.
                                    Button("Show Answer") { nudged != nil ? check() : nudge() }
                                        .keyboardShortcut(.return, modifiers: .command).opacity(0)
                                }
                        } else {
                            Button(action: check) { Text("Check").frame(minWidth: 120).foregroundStyle(.white) }
                                .buttonStyle(.glassProminent).tint(.coralFill)
                                .keyboardShortcut(.return, modifiers: .command)
                            // Never greyed: a disabled tinted capsule all but vanishes. Check waits on its own.
                        }
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 1), value: nudged)
                .task(id: nudged) {
                    guard nudged != nil else { return }
                    try? await Task.sleep(for: .seconds(5))
                    nudged = nil
                }
            }
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .opacity(practice.loaded ? 1 : 0)
    }

    /// Check: in the bridge it names the term he typed; otherwise the session reads what he wrote.
    private func check() {
        guard let s = session, !s.shown, !s.finding, !s.reading, !s.asking else { return }
        if s.naming { return name(give: false) }
        let written = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing written after the tutor has asked: there is nothing to read, and the field keeps his place.
        guard !written.isEmpty || s.turns.isEmpty else { return }
        act(s) { await s.answer(written) }
    }

    /// One of his actions on the session. The field lets go while the tutor works; once a new move is up, what he
    /// wrote clears (the bridge keeps it, to underline), and the field is his again unless the book's words came up.
    private func act(_ s: TutorSession, _ work: @escaping @MainActor () async -> Void) {
        typing = false
        Task {
            let before = s.turns.count
            await work()
            guard session === s else { return }
            if s.turns.count > before { if s.naming { term = "" } else { answer = "" } }
            guard !s.shown else { return }
            try? await Task.sleep(for: .milliseconds(170))
            typing = true
        }
    }

    /// He names the book's term for the underlined phrase, or after two wrong tries has it given. Once every phrase
    /// has its term, the next move comes up below, and the field is his once it has.
    private func name(give: Bool) {
        guard let s = session, s.naming else { return }
        let typed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard give || !typed.isEmpty else { return }
        let before = s.turns.count
        if give { s.giveTerm() } else { s.name(typed) }
        term = ""
        guard s.turns.count > before else { return }
        answer = ""
        Task { try? await Task.sleep(for: .milliseconds(420)); typing = true }
    }

    private func rate(_ r: Rating) {
        guard let s = session else { return }
        s.end()
        withAnimation {
            practice.answer(r, seconds: min(Date.now.timeIntervalSince(started), 120), graded: s.graded,
                            tutored: s.turns, reached: s.turns.isEmpty ? nil : s.reached,
                            opening: s.opening, asked: s.novel, among: s.among,
                            whatIf: s.whatIf, skipped: s.skipped)
        }
        advance()
    }

    /// He flagged the card's question (`i` nil) or a move of the tutor's. A question he hasn't answered goes at once:
    /// there's no use answering one that's wrong.
    private func flag(_ s: TutorSession, _ i: Int?, _ f: Flagged) {
        let words = i.map { s.turns[$0].say } ?? s.question
        withAnimation { s.flag(i, f) }
        practice.flag(s.card, i != nil ? .tutor : s.novel == nil ? .question : .newCase, words: words,
                      how: s.how(i), bare: i == nil && s.bare, f, in: model)
        guard i == nil, s.turns.isEmpty, !s.shown, !s.reading, !s.asking else { return }
        s.end()
        withAnimation { practice.pass() }
        advance()
    }

    /// The next card up, or the end.
    private func advance() {
        session = practice.queue.first.map(practice.tutor)
        (practice.queue.isEmpty ? Sound.done : Sound.place).play()
        // A section's check is one question: answered, the book comes straight back.
        if practice.focus != nil, practice.queue.isEmpty { return leave() }
        answer = ""
        started = .now
        // Focus the next card's field once it is on screen; set in the same update, the old field takes it with it.
        Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
    }

    /// Another round: of the chapter with that contents entry, or of the whole book.
    private func more(_ entry: Int?) {
        let d = entry.flatMap(model.drill)
        guard entry == nil || d != nil else { return }
        session = nil
        answer = ""
        withAnimation(.easeOut(duration: 0.2)) { practice = Practice(book: model.record.id, drill: d) }
        let p = practice
        Task {
            await p.reload()
            session = p.queue.first.map(p.tutor)
            started = .now
            try? await Task.sleep(for: .milliseconds(170))
            typing = true
        }
    }

    private func nudge() {
        nudged = .now
    }

    private func go(_ c: Card) {
        goTo = c
        leave()
    }

    private func leave() {
        guard !leaving else { return }
        typing = false
        leaving = true
    }
}

/// Show Answer on a blank card, held rather than clicked. Trying to recall before seeing the answer helps it stick
/// even when the try fails (Kornell, Hays and Bjork, 2009; Richland, Kornell and Kao, 2009), and a click is too easy
/// to make instead of trying. At rest it is the same tinted capsule as Check. The press is answered at once: the
/// capsule gives a little and a lighter fill sweeps across it toward the end, so the first press already shows what
/// holding does. Let go early and the fill springs back from where it got to; held to the end, the trackpad clicks
/// as the book's words come up.
private struct HoldToShow: View {
    let show: () -> Void
    let clicked: () -> Void
    /// Long enough to be deliberate, short enough not to punish.
    static let hold = 0.7
    @State private var holding = false
    @State private var pressed: Date?

    var body: some View {
        Text("Show Answer")
            .foregroundStyle(.white)
            .frame(minWidth: 120)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(alignment: .leading) {
                GeometryReader { g in
                    Rectangle().fill(.white.opacity(0.24))
                        .frame(width: holding ? g.size.width : 0)
                        // Fills at the pace of the hold; let go and it returns from where it is, without bounce.
                        .animation(holding ? .linear(duration: Self.hold) : .spring(response: 0.3, dampingFraction: 1), value: holding)
                }
                .clipShape(.capsule)
            }
            .contentShape(.capsule)
            .glassEffect(.regular.tint(.coralFill).interactive(), in: .capsule)
            .scaleEffect(holding ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 1), value: holding)
            .onLongPressGesture(minimumDuration: Self.hold, maximumDistance: 24) {
                pressed = nil
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                show()
            } onPressingChanged: { down in
                holding = down
                if down { pressed = .now } else if let p = pressed {
                    pressed = nil
                    if Date.now.timeIntervalSince(p) < Self.hold { clicked() }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Show Answer")
            .accessibilityHint("Hold to see the book\u{2019}s words")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { show() }
            .help("Hold to see the book\u{2019}s words")
    }
}

/// A chapter's name as a label. A bare numeral (\u{201C}I\u{201D}, \u{201C}12\u{201D}) alone reads as a stray mark, so it says what it is.
func chapterLabel(_ title: String) -> String {
    title.count <= 4 && !title.contains(where: \.isWhitespace) && !title.contains(where: \.isLowercase) ? "Chapter \(title)" : title
}
