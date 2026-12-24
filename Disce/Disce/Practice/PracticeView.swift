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
                                removal: .opacity.combined(with: .offset(y: -8)).combined(with: .modifier(active: Soft(radius: 2), identity: Soft(radius: 0)))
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

/// Where a tutor's explanation or answer comes from, beside it, as a footnote marks its source: the page, which opens
/// it. When the book's words aren't on screen with it, pointing at the page shows them, so a claim can be checked
/// against the book without leaving the question. The tutor's quote is code-checked to be in the passage.
private struct PageCite: View {
    let page: String?
    let quote: String?
    let open: () -> Void
    @State private var over = false
    @State private var showing = false

    var body: some View {
        Button(page.map { "Page \($0)" } ?? "Open in Book", action: open)
            .buttonStyle(.coralLink).font(.system(size: 12))
            .focusEffectDisabled()
            .onHover { over = $0 }
            // The words come up after a short rest on the page, so passing over it shows nothing.
            .task(id: over) {
                guard quote != nil else { return }
                if over { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                showing = over
            }
            .popover(isPresented: $showing, arrowEdge: .trailing) {
                Text(quote ?? "")
                    .font(.system(size: 14, design: .serif)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 300, alignment: .leading)
                    .padding(16)
            }
    }
}

/// Two cold misses in a row: the questions he missed go back to the book with him. Questions met before reading steer
/// attention to what answers them (the prequestion effect, Carpenter and Toftness), where rereading alone does little;
/// asked again afterwards, cold, they show whether the reading did it.
private struct ReadAgainStep: View {
    let sent: Practice.SentBack
    let go: (Card) -> Void
    /// The reasons come in one after another once the questions are up, so each is read with its question.
    @State private var told = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(chapterLabel(sent.title))
                    .font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
                Text("Read it again")
                    .font(.system(size: 30, design: .serif)).tracking(-0.4)
                    .padding(.top, 10)
                Text("More questions would only ask you to guess. Read it again with \(sent.missed.count == 1 ? "this" : "these") in mind; \(sent.missed.count == 1 ? "it comes" : "they come") back once you have.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(sent.missed.enumerated()), id: \.element.id) { i, c in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(sent.questions[c.id] ?? c.cue)
                                .font(.system(size: 18, design: .serif)).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                            // Why it goes back: what his answer lacked, as the grader read it. Something to read for.
                            if let why = sent.why[c.id] {
                                Text(why)
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .opacity(told ? 1 : 0)
                                    .offset(y: told || reduce ? 0 : 4)
                                    .animation(.spring(response: 0.4, dampingFraction: 1).delay(0.3 + Double(i) * 0.12), value: told)
                            }
                            Button(c.page.map { "Page \($0)" } ?? "Open in Book") { go(c) }
                                .buttonStyle(.coralLink).font(.system(size: 12))
                                .focusEffectDisabled()
                        }
                    }
                }
                .padding(.top, 28)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 56)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { told = true }
    }
}

/// The end of the day's practice: what he has kept. Locket's memories: each month a calendar where the days he
/// practised show what he recalled and open it; this book's chapters, each showing how many of its ideas he has; and
/// what became of the ideas he missed, by the help that followed.
private struct KeptView: View {
    let practice: Practice
    let model: ReaderModel
    let go: (Card) -> Void

    private let calendar = Calendar.current
    /// The chapter tracks stay empty until today's square has landed, then fill one after another.
    @State private var filled = false
    /// Read once from the event log when the page comes up: nothing on it changes while it's showing.
    @State private var after: AfterHelp?
    /// The chapters' connecting cases he answered, newest first, read with `after`.
    @State private var joined: [EventLog.ConnectingCase] = []

    var body: some View {
        let days = recalled
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(practice.unasked > 0 ? "Ready for more?" : practiced ? "Done for today" : "Nothing to practise yet")
                    .font(.system(size: 30, design: .serif)).tracking(-0.4)
                Text(line)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                StandingCalendar(days: halfYear(days), ink: RGB(model.settings.theme.ink(dark: model.dark)),
                                 ground: RGB(model.paper), dark: model.dark, landed: { filled = true }) { d in
                    Memories(date: d, cards: days[d] ?? [], book: model.record.id, go: go)
                }
                .padding(.top, 40)
                chapters.padding(.top, 36)
                misses.padding(.top, 40)
                together.padding(.top, 40)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 48)
            .padding(.top, 72)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear {
            let book = model.record.id
            after = AfterHelp(practice.answers.filter { $0.book == book }, tutored: EventLog.shared.tutored(book: book))
            joined = EventLog.shared.connectingCases(book: book).reversed()
        }
    }

    /// Whether this book has had questions: some left, or all of them flagged away.
    private var practiced: Bool {
        practice.cards.contains { $0.book == model.record.id } || practice.flaggedBooks.contains(model.record.id)
    }

    private var line: String {
        // A chapter he asked to go over with nothing to ask: say why, not when the next card is due.
        if let t = practice.trouble { return "Disce couldn\u{2019}t write more questions. \(Gateway.reason(t))" }
        if let d = practice.drill, practice.done == 0 {
            return "There are no questions on \u{201C}\(d.title)\u{201D} yet. Practice asks only about what you\u{2019}ve read."
        }
        guard practice.cards.contains(where: { $0.book == model.record.id }) else {
            // Every question he had here, he flagged: they're gone, but he has practised.
            if practice.flaggedBooks.contains(model.record.id), skimmed.isEmpty {
                return "The questions you flagged won\u{2019}t come up again. Read on, and new ideas come here to think through."
            }
            return skimmed.isEmpty ? "Practice asks only about what you\u{2019}ve read. Read on, and the ideas you pass come here to think through." : skimmed
        }
        let n = practice.answeredToday
        let did = n == 0 ? "" : "You practised \(n) idea\(n == 1 ? "" : "s") today. "
        // Said plainly, never as a score: those questions wait until the chapter has been read again.
        var seen = Set<String>()
        let titles = practice.waiting.filter { $0.book == model.record.id && seen.insert($0.title).inserted }.map { "\u{201C}\($0.title)\u{201D}" }
        let waits = titles.isEmpty ? "" : "The rest of \(ListFormatter.localizedString(byJoining: titles)) "
            + (titles.count == 1 ? "waits until you\u{2019}ve read it again. " : "wait until you\u{2019}ve read them again. ")
        let left = practice.unasked
        if left > 0 { return did + "\(left) more from what you\u{2019}ve read \(left == 1 ? "hasn\u{2019}t" : "haven\u{2019}t") come up yet. " + waits + skimmed }
        guard let next = practice.nextDue else { return did + waits + skimmed }
        return did + waits + skimmed + "The next one comes back \(next.formatted(.relative(presentation: .named)))."
    }

    /// Pages he went through faster than reading pace, said kindly, with what waits on them: a nudge back to the
    /// book, never a mark against him.
    private var skimmed: String {
        let s = practice.skimmed.filter { $0.book == model.record.id }
        guard let a = s.first, let b = s.last else { return "" }
        let one = a.page == b.page && a.section == b.section
        let span = a.page.map { p in one ? "Page \(p)" : "Pages \(p)\u{2013}\(b.page ?? p)" } ?? "Part of \u{201C}\(a.section)\u{201D}"
        let questions = s.count == 1 ? "the question on \(one ? "it" : "them") waits" : "the \(s.count) questions on \(one ? "it" : "them") wait"
        return "\(span) went by quickly, so \(questions) until you\u{2019}ve read \(one ? "it" : "them"). "
    }

    // MARK: Days

    /// Each day he practised, and the ideas he recalled on it, in the order he met them.
    private var recalled: [Date: [Card]] {
        let cards = Dictionary(practice.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Date: [Card]] = [:], seen = Set<String>()
        for a in practice.answers {
            let d = calendar.startOfDay(for: a.at)
            guard seen.insert("\(d.timeIntervalSince1970)#\(a.card)").inserted, let c = cards[a.card] else { continue }
            out[d, default: []].append(c)
        }
        return out
    }

    /// Twenty-six weeks, Monday first, ending with this week: the minutes he read each day, and what he recalled.
    private func halfYear(_ recalled: [Date: [Card]]) -> [ReadingDay] {
        let today = calendar.startOfDay(for: .now)
        let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: today) + 5) % 7), to: today)!
        let first = calendar.date(byAdding: .day, value: -7 * 25, to: monday)!
        let read = EventLog.shared.readingByDay(since: first)
        return (0..<(26 * 7)).compactMap { i in
            let d = calendar.date(byAdding: .day, value: i, to: first)!
            guard d <= today else { return nil }
            return ReadingDay(date: d, minutes: (read[d] ?? 0) / 60, ideas: recalled[d]?.count ?? 0,
                                        week: i / 7, weekday: i % 7)
        }
    }

    // MARK: Chapters

    private struct Chapter: Identifiable {
        let id: String
        var terms = 0, idea = 0, all = 0
        /// Where the chapter stood before today, so the line can grow by what today added.
        var termsBefore = 0, ideaBefore = 0
        var grew: Bool { terms != termsBefore || idea != ideaBefore }
    }

    private var rows: [Chapter] {
        // The same rungs as of this morning: today's answers left out.
        let today = calendar.startOfDay(for: .now)
        let earlier = practice.answers.filter { $0.at < today }
        let ladder = Ladder(earlier)
        var memory: [String: Memory] = [:]
        for a in earlier { memory[a.card] = FSRS.review(memory[a.card], a.rating, at: a.at) }
        var out: [Chapter] = []
        for c in practice.cards where c.book == model.record.id {
            let t = model.chapterTitle(at: c.position)
            if out.last?.id != t { out.append(Chapter(id: t)) }
            let r = practice.earned(c)
            let r0 = memory[c.id] == nil ? 0 : ladder.level(c.id, book: c.book, memory: memory[c.id], at: today)
            out[out.count - 1].all += 1
            if r >= 2 { out[out.count - 1].terms += 1 } else if r == 1 { out[out.count - 1].idea += 1 }
            if r0 >= 2 { out[out.count - 1].termsBefore += 1 } else if r0 == 1 { out[out.count - 1].ideaBefore += 1 }
        }
        return out
    }

    @ViewBuilder private var chapters: some View {
        let rows = rows
        if !rows.isEmpty {
            // The chapters today moved grow one after another, after every line has filled to yesterday.
            let grown = rows.filter(\.grew).map(\.id)
            VStack(alignment: .leading, spacing: 20) {
                // The key, as two swatches beside the section rather than a sentence under it.
                HStack(spacing: 14) {
                    swatch(.primary, "In the book\u{2019}s terms")
                    swatch(.primary.opacity(0.3), "In your own")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(rows) { r in
                    let started = r.terms + r.idea > 0
                    let fill = Double(rows.firstIndex { $0.id == r.id } ?? 0) * 0.06
                    let grow = grown.firstIndex(of: r.id).map { 0.75 + Double(rows.count) * 0.06 + Double($0) * 0.12 }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(chapterLabel(r.id)).font(.system(size: 13, weight: started ? .medium : .regular)).lineLimit(1)
                            Spacer(minLength: 12)
                            Count(before: r.termsBefore + r.ideaBefore, after: r.terms + r.idea, all: r.all,
                                  filled: filled, delay: grow)
                        }
                        Kept(terms: Double(r.terms) / Double(r.all), idea: Double(r.idea) / Double(r.all),
                             termsBefore: Double(r.termsBefore) / Double(r.all), ideaBefore: Double(r.ideaBefore) / Double(r.all),
                             filled: filled, delay: fill, grow: grow)
                    }
                    // A chapter not begun steps back, so the ones in progress lead.
                    .opacity(started ? 1 : 0.55)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("\(r.terms) in the book\u{2019}s terms, \(r.idea) in your own, of \(r.all)")
                }
            }
        }
    }

    private func swatch(_ fill: some ShapeStyle, _ name: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(fill).frame(width: 12, height: 5)
            Text(name)
        }
    }

    // MARK: After a miss

    /// Each idea he missed, as a mark in the order he missed it, grouped by the help that followed: whether it came
    /// back to him on his own on a later day. Help that only carried him through the card shows as marks that don't.
    @ViewBuilder private var misses: some View {
        if let after, !after.misses.isEmpty {
            let names = Dictionary(practice.cards.map { ($0.id, $0.concept ?? $0.cue) }, uniquingKeysWith: { a, _ in a })
            let ways = AfterHelp.Way.allCases.filter { w in after.misses.contains { $0.way == w } }
            VStack(alignment: .leading, spacing: 20) {
                // Without a name, "You reasoned it out" doesn't say what is being counted.
                Text("After a miss").font(.system(size: 13, weight: .semibold))
                    .padding(.bottom, -8)
                HStack(spacing: 14) {
                    MissMark.key(.alone, "Back on your own")
                    MissMark.key(.missed, "Missed again")
                    MissMark.key(.waiting, "Not asked again yet")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(Array(ways.enumerated()), id: \.element) { i, w in
                    let ms = after.misses.filter { $0.way == w }
                    let alone = ms.filter { $0.since == .alone }.count, asked = ms.filter { $0.since != .waiting }.count
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(w.name).font(.system(size: 13))
                            Spacer(minLength: 12)
                            if asked > 0 {
                                Text("\(alone) of \(asked)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        MissMarks(misses: ms, names: names, shown: filled, delay: 0.35 + Double(i) * 0.1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("\(alone) of \(asked) came back on your own"
                                        + (ms.count > asked ? ", \(ms.count - asked) not asked again yet" : ""))
                }
            }
        }
    }

    /// Each chapter's connecting case, newest first: the two ideas it took and how his answer went, counted like
    /// After a miss. A click shows the case and what he wrote.
    @ViewBuilder private var together: some View {
        if !joined.isEmpty {
            let read = joined.filter { $0.label != nil }
            let had = read.filter { $0.label != .missing }.count
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Two ideas together").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 12)
                    if !read.isEmpty {
                        Text("\(had) of \(read.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityLabel("\(had) of \(read.count) had both ideas")
                    }
                }
                .padding(.bottom, 8)
                // The rows' press highlight reaches past the text, so the marks line up with the heading.
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(joined.enumerated()), id: \.offset) { _, c in CaseRow(item: c) }
                }
                .padding(.horizontal, -10)
            }
        }
    }
}

/// One chapter's connecting case: a mark filled when his answer had both ideas, a ring when it didn't, faint when it
/// couldn't be read; the chapter and the two ideas; and, open, the case and what he wrote.
private struct CaseRow: View {
    let item: EventLog.ConnectingCase
    @State private var open = false

    private var result: String { item.label?.rating.name ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.25)) { open.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    MissMark(since: item.label.map { $0 == .missing ? .missed : .alone } ?? .waiting)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chapterLabel(item.title)).font(.system(size: 13)).lineLimit(1)
                        if !item.names.isEmpty {
                            Text(item.names.joined(separator: " and ")).font(.system(size: 12)).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 12)
                    Text(result).font(.system(size: 12)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressRow())
            .focusEffectDisabled()
            .accessibilityValue(result)
            .accessibilityHint(open ? "Hides the case" : "Shows the case and your answer")
            if open {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.question)
                        .font(.system(size: 15, design: .serif)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.answer.isEmpty {
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                            Text(item.answer).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if item.label == .missing, !item.missing.isEmpty {
                        Text("Missing: \(item.missing)").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                // Under the chapter's name, past the mark.
                .padding(.leading, 10 + MissMark.size + 12).padding(.trailing, 10).padding(.top, 2).padding(.bottom, 12)
                // Closing, it fades before the row below has come up through it.
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -4)),
                                        removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        // A closing case shrinks away inside its own row, as a Mac disclosure does, never over the next one.
        .clipped()
    }
}

private extension AfterHelp.Way {
    var name: String {
        switch self {
        case .reasoned: "You reasoned it out"
        case .explained: "The tutor explained it"
        case .read: "You read the book\u{2019}s words"
        case .skipped: "No tutor, by chance"
        }
    }
}

/// One missed idea: filled once it came back to him on his own, a ring when he missed it again, faint until asked.
private struct MissMark: View {
    let since: AfterHelp.Since
    static let size = 8.0

    var body: some View {
        switch since {
        case .alone: Circle().fill(.primary).frame(width: Self.size, height: Self.size)
        case .missed: Circle().strokeBorder(.primary, lineWidth: 1.5).frame(width: Self.size, height: Self.size)
        case .waiting: Circle().fill(.quaternary).frame(width: Self.size, height: Self.size)
        }
    }

    static func key(_ since: AfterHelp.Since, _ name: String) -> some View {
        HStack(spacing: 5) {
            MissMark(since: since)
            Text(name)
        }
    }
}

/// A row of missed ideas, oldest first. They come in one after another once the page has settled, each with a
/// little give; hovering one names the idea.
private struct MissMarks: View {
    let misses: [AfterHelp.Miss]
    let names: [String: String]
    let shown: Bool
    let delay: Double
    /// As many as fit across the page; the count beside the row covers them all.
    static let most = 44
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(misses.suffix(Self.most).enumerated()), id: \.element.id) { i, m in
                MissMark(since: m.since)
                    .scaleEffect(on || reduce ? 1 : 0.4)
                    .opacity(on ? 1 : 0)
                    .animation(reduce ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.3).delay(delay + Double(i) * 0.02),
                               value: on)
                    .help(names[m.card].map { "\($0) \u{00B7} missed \(m.at.formatted(.dateTime.month(.abbreviated).day()))" } ?? "")
            }
        }
        .frame(height: MissMark.size)
        .onChange(of: shown, initial: true) { if shown { on = true } }
    }
}

/// What he recalled on a day, as a small hand of cards (Bencho's Card stack): it opens as a pile and fans out, each
/// card turning about one point below the hand, so travel, drop and tilt are one rotation. A card's meaning runs down
/// its left edge, the strip that shows when the next card covers the rest. The card under the pointer is drawn up
/// out of the hand along its own axis, without coming forward; a click opens its words in the book.
private struct Memories: View {
    let date: Date
    let cards: [Card]
    let book: String
    let go: (Card) -> Void

    static let w = 136.0, h = 182.0, pivot = 228.0, arc = 34.0, deep = 5.0, lift = 18.0, most = 6
    /// Written down, not random: how far each card sits off its share of the arc, how late it leaves the pile, and
    /// how much livelier or heavier its spring is, so the cards don't all land on the same frame.
    static let seed: [(rot: Double, beat: Double, tune: Double)] = [
        (-0.62, 0.34, -0.22), (0.83, -0.47, 0.31), (-0.24, 0.71, -0.44),
        (0.47, -0.18, 0.58), (-0.91, 0.52, -0.36), (0.36, -0.66, 0.27),
    ]

    @State private var lit: Set<Int> = []
    @State private var near: Int?
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var hand: [Card] { Array(cards.prefix(Self.most)) }

    var body: some View {
        let n = hand.count
        let step = n > 1 ? Self.arc / Double(n - 1) : 0
        let anchor = UnitPoint(x: 0.5, y: (Self.h / 2 + Self.pivot) / Self.h)
        VStack(spacing: 4) {
            Text(Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            ZStack {
                ForEach(Array(hand.enumerated()), id: \.element.id) { i, c in
                    let centre = Double(i) - Double(n - 1) / 2, back = Double(n - 1 - i)
                    let open = lit.contains(i), s = Self.seed[i]
                    let rot = open ? centre * step + s.rot * 0.22 * step : centre * step * 0.4 + s.rot * 1.5
                    MemoryCard(card: c, book: book)
                        .offset(y: open && near == i ? -Self.lift : 0)
                        .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.32), value: near)
                        .scaleEffect(open ? 1 : 1 - back * 0.016)
                        .rotationEffect(.degrees(rot), anchor: anchor)
                        .offset(y: open ? 0 : -back * Self.deep)
                        .zIndex(Double(i))
                        .onHover { near = $0 ? i : (near == i ? nil : near) }
                        .onTapGesture { go(c) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { go(c) }
                }
            }
            .frame(width: 380, height: 286)
            if cards.count > Self.most {
                Text("and \(cards.count - Self.most) more").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 12).padding(.bottom, 8)
        .task { await fan(n) }
    }

    /// Out from the top of the pile down, so the card he can see leads.
    private func fan(_ n: Int) async {
        guard !reduce else { lit = Set(0..<n); return }
        Sound.fan.play()
        let order = (0..<n).map { (i: Int) -> (Int, Double) in
            let beat: Double = Self.seed[i].beat * 0.6
            return (i, max(0, 55 * (Double(n - 1 - i) + beat)))
        }.sorted { $0.1 < $1.1 }
        var at = 0.0
        for (i, when) in order {
            try? await Task.sleep(for: .milliseconds(Int(when - at)))
            at = when
            withAnimation(.spring(response: 0.42 * (1 - Self.seed[i].tune * 0.2), dampingFraction: 0.82)) { _ = lit.insert(i) }
        }
    }
}

/// One recalled idea as a card: where it is, then the book's words, with its meaning down the left edge.
private struct MemoryCard: View {
    let card: Card
    let book: String

    private var color: Color {
        if case .highlight(let m) = card.source { m.color } else { Meaning.key.color }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.book == book ? card.context : Library.shared.record(card.book)?.title ?? card.context)
                .font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(2)
            Text(card.answer).font(.system(size: 13, design: .serif)).lineSpacing(1).lineLimit(7)
            Spacer(minLength: 0)
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
        .frame(width: Memories.w, height: Memories.h, alignment: .topLeading)
        .background(alignment: .leading) { Rectangle().fill(color).frame(width: 4) }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        .help(card.answer)
    }
}

/// One chapter's ideas as a thin track: the book's words in ink, his own in a lighter ink, the rest empty.
private struct Kept: View {
    let terms: Double
    let idea: Double
    var termsBefore: Double? = nil
    var ideaBefore: Double? = nil
    var filled = true
    var delay = 0.0
    /// When today moved this chapter: how long after the fill its line grows from yesterday's length to today's.
    var grow: Double? = nil
    @State private var shown = 0.0
    @State private var today = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let t = today ? terms : termsBefore ?? terms, i = today ? idea : ideaBefore ?? idea
        GeometryReader { g in
            HStack(spacing: 0) {
                Rectangle().fill(.primary).frame(width: g.size.width * t)
                Rectangle().fill(.primary.opacity(0.3)).frame(width: g.size.width * i)
                Spacer(minLength: 0)
            }
            // Fills from the left as one piece, scaled rather than resized so nothing relays out.
            .scaleEffect(x: shown, anchor: .leading)
        }
        .onChange(of: filled, initial: true) {
            guard filled else { return }
            guard !reduce else { withAnimation(.easeOut(duration: 0.2)) { shown = 1; today = true }; return }
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.7).delay(delay)) { shown = 1 }
            // Then today's gain pushes on from where yesterday stopped, with a little give at the end.
            guard let grow else { today = true; return }
            withAnimation(.spring(duration: 0.55, bounce: 0.18).delay(grow)) { today = true }
        }
        .frame(height: 5)
        .background(.quaternary)
        .clipShape(Capsule())
    }
}

/// A chapter's \u{201C}n of m\u{201D}: yesterday's n until its line grows, then the digits today changed roll.
private struct Count: View {
    let before: Int
    let after: Int
    let all: Int
    let filled: Bool
    let delay: Double?
    @State private var now: Int?

    var body: some View {
        Text("\(now ?? before) of \(all)")
            .font(.system(size: 12)).monospacedDigit()
            .foregroundStyle(now != nil && after != before ? .primary : .secondary)
            .contentTransition(.numericText(value: Double(now ?? before)))
            .onChange(of: filled, initial: true) {
                guard filled, now == nil else { return }
                guard let delay else { now = after; return }
                withAnimation(.spring(duration: 0.45, bounce: 0.1).delay(delay + 0.05)) { now = after }
            }
    }
}

/// The flag beside a question or a tutor's message: what's off about it, picked, written or both, then sent.
private struct FlagButton: View {
    let flagged: Flagged?
    let reasons: [String]
    /// Flagging it keeps the question from being asked again.
    let retires: Bool
    var opened: (Bool) -> Void = { _ in }
    let send: (Flagged) -> Void
    @State private var open = false

    private var name: String {
        flagged.map { "Flagged\($0.reason.map { ": \($0)" } ?? "")" } ?? "Flag This"
    }

    var body: some View {
        Button { open = true } label: {
            // The whole slot takes the click, not just the flag's pixels.
            Image(systemName: flagged == nil ? "flag" : "flag.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(flagged == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.coral))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .help(name).accessibilityLabel(name)
        .onChange(of: open) { opened(open) }
        .popover(isPresented: $open, arrowEdge: .trailing) {
            FlagForm(draft: flagged ?? Flagged(), reasons: reasons, retires: retires) { f in
                open = false
                if let f { send(f) }
            }
        }
    }
}

/// A view of its own, since focus in the popover's window is out of reach of the page's.
private struct FlagForm: View {
    @State var draft: Flagged
    let reasons: [String]
    let retires: Bool
    /// Nil when he cancels.
    let done: (Flagged?) -> Void
    @AppStorage(Reports.flagsKey) private var consent: String?
    @FocusState private var writing: Bool

    /// His first flag asks once where flags go. With no invite there's nowhere to send one, so nothing to ask.
    private var asks: Bool { Reports.invited && consent == nil }
    private var sends: Bool { Reports.invited && consent == "send" }

    private var ready: Bool { draft.reason != nil || !draft.why.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard ready else { return }
        draft.why = draft.why.trimmingCharacters(in: .whitespacesAndNewlines)
        done(draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What\u{2019}s off?").font(.system(size: 13, weight: .semibold))
            Picker("What\u{2019}s off?", selection: $draft.reason) {
                ForEach(reasons, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.radioGroup).labelsHidden().focusEffectDisabled()
            TextField("Why? Optional", text: $draft.why, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5)
                // Return never answers where flags go: that takes one of the buttons.
                .focused($writing).onSubmit { if !asks { submit() } }
            if asks { Text("Send flags to Disce\u{2019}s makers?").font(.system(size: 13, weight: .semibold)) }
            Text([asks ? "Each goes under your name, with the words you flagged, which can quote the book or your answer, your reason, the page and how the question was made. You can change this in Settings."
                      : sends ? "Sends the words you flagged, your reason, the page and how the question was made."
                      : Reports.invited ? "Stays on this Mac, as you chose in Settings." : "Stays on this Mac.",
                  retires ? "This question won\u{2019}t come up again." : nil].compactMap { $0 }.joined(separator: " "))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                if asks {
                    Button("Keep on This Mac") { consent = "dont"; submit() }.disabled(!ready)
                    Button("Send") { consent = "send"; submit() }.disabled(!ready)
                } else {
                    Button(sends ? "Send" : "Save", action: submit)
                        .keyboardShortcut(.defaultAction).disabled(!ready)
                }
            }
        }
        .frame(width: 290)
        .padding(16)
        // The popover's window takes the keys only once it's up: focus asked for sooner is lost.
        .task { try? await Task.sleep(for: .milliseconds(100)); writing = true }
    }
}

private struct CardView: View {
    let card: Card
    /// The question: the card's own, or a new case for it.
    let cue: String
    var finding = false
    /// A case set among other ideas: where it's from would say which idea it is, so that waits for the book's words.
    var mixed = false
    /// What to do with the cue: it sits in the field, where he does it, and goes when he starts.
    let prompt: String
    @Binding var answer: String
    let shown: Bool
    var graded: Graded? = nil
    /// The miss went straight to the book's words: chance skipped the tutor.
    var skipped = false
    var reading = false
    /// His cold answer once the tutor has stepped in, and the exchange since.
    var first = ""
    var turns: [Turn] = []
    var asking = false
    var offers: [Move] = []
    @Binding var term: String
    var typing: FocusState<Bool>.Binding
    let check: () -> Void
    let ask: (Move) -> Void
    /// Names the bridge's current term; true gives it (Show Me).
    let name: (Bool) -> Void
    /// What he flagged the question for, and whether flagging it keeps it from being asked again.
    var flagged: Flagged?
    var retires = true
    let flag: (Int?, Flagged) -> Void
    let open: () -> Void
    /// The tutor's move the pointer is over, whose flag shows.
    @State private var over: Int?
    /// The tutor's move whose flag is open: it stays while the pointer is in the popover.
    @State private var flagging: Int?

    private var color: Color {
        if case .highlight(let m) = card.source { m.color } else { Meaning.key.color }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Where it's from, before answering: the section only. The page belongs with the book's words.
                Text(mixed && !shown ? "From this book" : chapterLabel(card.section))
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                // Once the book's words are up, the question steps back: the eye goes down the card, not back to the top.
                if finding {
                    Text(card.source == .concept ? "Finding a new case\u{2026}" : "Thinking of a question\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                        .padding(.top, 12)
                }
                HStack(alignment: .top, spacing: 4) {
                    Text(cue)
                        .font(.system(size: 22, design: .serif))
                        .tracking(-0.2)
                        .lineSpacing(3)
                        .foregroundStyle(shown || !turns.isEmpty ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    FlagButton(flagged: flagged, reasons: Flagged.question, retires: retires) { flag(nil, $0) }
                }
                    .padding(.trailing, -32)
                    .padding(.top, 10)
                    // The card's own question never shows before the new case replaces it.
                    .opacity(finding ? 0 : 1)

                if finding {
                } else if turns.isEmpty {
                    // Once the book's words are up, an empty field has nothing left to say.
                    if !shown || !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        field(prompt, lines: shown ? 1...8 : 2...8).padding(.top, 24)
                    }
                } else {
                    // The exchange reads down the page: his words beside a grey bar, the tutor's questions in the
                    // book's type, as a teacher writes in the margin of an essay.
                    mine(first).padding(.top, 24)
                    ForEach(Array(turns.enumerated()), id: \.offset) { i, t in
                        if t.move == .bridge {
                            bridge(t, now: i == turns.count - 1 && !shown).padding(.top, 16)
                                .transition(.opacity.combined(with: .offset(y: 6)))
                        } else {
                            flaggable(i, t) { said(t, now: i == turns.count - 1) }.padding(.top, 20)
                                .transition(.opacity.combined(with: .offset(y: 6)))
                            if i == turns.count - 1 && !shown && !asking {
                                if !offers.isEmpty { offering.padding(.top, 8) }
                                field(t.move == .explain ? "Now say it back in your own words"
                                      : t.move == .pushback ? "Defend it, or change it" : "Your answer", lines: 2...8)
                                    .padding(.top, 16)
                            } else if !t.reply.isEmpty, turns.indices.contains(i + 1) ? turns[i + 1].move != .bridge : true {
                                // A reply the bridge glosses is drawn by the bridge, underlined, instead.
                                mine(t.reply).padding(.top, 16)
                            }
                        }
                    }
                }

                // What the model is doing, and on a cold answer what it read: never praise, only what's missing.
                if reading || asking {
                    Text(asking ? "Thinking of a question\u{2026}" : "Reading your answer\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                        .padding(.leading, 15).padding(.top, 10)
                } else if shown, turns.isEmpty, graded != nil {
                    verdict.padding(.leading, 15).padding(.top, 10)
                }

                if shown {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                        VStack(alignment: .leading, spacing: 8) {
                            words
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .modifier(Rising())
                            ForEach(card.also, id: \.self) { q in
                                Text(q).font(.system(size: 16, design: .serif).italic()).lineSpacing(3).textSelection(.enabled)
                            }
                            if let note = card.note {
                                Text(note).font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            // The citation is the way back to the page, as in Ask.
                            Button(card.page.map { "Page \($0)" } ?? "Open in Book", action: open)
                                .buttonStyle(.coralLink).font(.system(size: 12))
                                .focusEffectDisabled()
                                .padding(.top, 2)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 24)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 56)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // As the exchange grows, its newest line stays in view above the buttons.
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .task { typing.wrappedValue = true }
    }

    private func field(_ placeholder: String, lines: ClosedRange<Int>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
            TextField(placeholder, text: $answer, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(lines)
                .focused(typing)
                .onSubmit(check)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// His own words, written earlier: his voice, quieter once answered.
    private func mine(_ words: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
            Text(words).font(.system(size: 15)).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The tutor's move: a question in the book's type; an explanation in plain type over the book's words it rests on.
    /// Earlier questions step back, so the one he's answering leads.
    @ViewBuilder private func said(_ t: Turn, now: Bool) -> some View {
        if [.explain, .name].contains(t.move) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t.say).font(.system(size: 15)).lineSpacing(2)
                // Once the book's words are up below, a quote from them would only say them twice.
                if !(shown && Grounding.quoted(t.quote, in: card.answer)) {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t.quote).font(.system(size: 15, design: .serif).italic()).foregroundStyle(.secondary)
                            PageCite(page: card.page, quote: nil, open: open)
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if t.move == .answer {
            // His question answered in plain type, then the tutor's question in the book's type.
            VStack(alignment: .leading, spacing: 10) {
                // His question's answer rests on the book's words: the citation shows them.
                Text(t.told)
                    .font(.system(size: 15)).lineSpacing(2).foregroundStyle(now && !shown ? .primary : .secondary)
                if !t.quote.isEmpty { PageCite(page: card.page, quote: t.quote, open: open) }
                Text(t.say)
                    .font(.system(size: 18, design: .serif)).tracking(-0.1).lineSpacing(2)
                    .foregroundStyle(now && !shown ? .primary : .secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(t.say)
                .font(.system(size: 18, design: .serif)).tracking(-0.1).lineSpacing(2)
                .foregroundStyle(now && !shown ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The tutor's move with his flag in the margin beside it, as a reader marks a teacher's note. The flag shows while
    /// the pointer is on the move, and stays once he has flagged it. Its row reaches into the margin, so the pointer
    /// stays on the move all the way to the flag.
    @ViewBuilder private func flaggable<Content: View>(_ i: Int, _ t: Turn, @ViewBuilder _ content: () -> Content) -> some View {
        // The line asking him to explain it again is the app's, not the tutor's.
        if t.move == .again {
            content()
        } else {
            HStack(alignment: .top, spacing: 4) {
                content().frame(maxWidth: .infinity, alignment: .leading)
                FlagButton(flagged: t.flag, reasons: Turn.Flag.allCases.map(\.name), retires: false,
                           opened: { flagging = $0 ? i : nil }) { flag(i, $0) }
                    .opacity(t.flag != nil || over == i || flagging == i ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onHover { on in withAnimation(.easeOut(duration: 0.15)) { over = on ? i : (over == i ? nil : over) } }
            .padding(.trailing, -32)
        }
    }

    /// The bridge: his own reply from the familiar world, with the phrase being asked about underlined and each term he
    /// has named written on the line after its phrase, in ink when he named it and grey when it was given. Under it one question
    /// at a time; a wrong try is struck through, followed by one narrower question, and Show Me after two.
    @ViewBuilder private func bridge(_ t: Turn, now: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                Text(glossed(t, now: now)).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            if now, let i = t.glosses.firstIndex(where: { !$0.done }) {
                let g = t.glosses[i]
                Text(g.ask)
                    .font(.system(size: 18, design: .serif)).tracking(-0.1).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                    .id("ask\(i)")
                    .transition(.opacity.combined(with: .offset(y: 4)))
                if let tried = g.tried.last {
                    (Text("Not ") + Text(tried).strikethrough() + Text(". ") + Text(g.hint))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .id("hint\(i).\(g.tried.count)")
                        .transition(.opacity)
                }
                if g.tried.count >= 2 {
                    Button("Show Me") { name(true) }
                        .buttonStyle(.coralLink).font(.system(size: 12)).focusEffectDisabled()
                        .padding(.top, 8)
                }
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3, height: 20)
                    TextField("The book\u{2019}s term", text: $term)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .medium))
                        .focused(typing)
                        .onSubmit { name(false) }
                }
                .padding(.top, 16)
            }
        }
    }

    /// His reply as the bridge draws it: the phrase being asked about underlined in the meaning's colour, and each
    /// named term on the same line right after its phrase (\u{201C}left over \u{2192} stock\u{201D}), the same size as
    /// his words so the line keeps its rhythm.
    private func glossed(_ t: Turn, now: Bool) -> AttributedString {
        var out = AttributedString(t.say)
        out.foregroundColor = .secondary
        let current = now ? t.glosses.firstIndex { !$0.done } : nil
        for (i, g) in t.glosses.enumerated() {
            guard let r = out.range(of: g.phrase, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            if g.done {
                out[r].foregroundColor = .primary
                // Glued to the phrase's last word with no-break spaces, so the term never wraps away from it.
                let word = (g.named ?? g.term).replacingOccurrences(of: " ", with: "\u{00A0}")
                var term = AttributedString(word)
                term.font = .system(size: 15, weight: .medium)
                term.foregroundColor = g.given ? Color.secondary.opacity(0.7) : .primary
                var arrow = AttributedString("\u{00A0}\u{2192}\u{00A0}")
                arrow.foregroundColor = Color.secondary.opacity(0.6)
                out.insert(arrow + term, at: r.upperBound)
            } else if i == current {
                out[r].foregroundColor = .primary
                out[r].underlineStyle = Text.LineStyle(pattern: .solid, color: color)
            }
        }
        return out
    }

    /// More help, only when he asks for it.
    private var offering: some View {
        HStack(spacing: 14) {
            ForEach(offers, id: \.self) { m in
                Button(m == .simpler ? "Simpler Case" : "Explain It") { ask(m) }
                    .buttonStyle(.coralLink).font(.system(size: 12))
                    .focusEffectDisabled()
            }
        }
    }

    @ViewBuilder private var verdict: some View {
        if case .model(let v, _, _)? = graded {
            // The suggested rating is already tinted below, so this line says only what isn't there yet.
            let gap = v.missing.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            VStack(alignment: .leading, spacing: 4) {
                Text(gap.isEmpty ? v.showed.rating.name : "Missing: \(gap)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(v.missing)
                // Questions were due, so say why none came: by chance, and for what.
                if skipped {
                    Text("No tutor this time. One miss in five goes straight to the book, so Disce can tell whether the tutor helps you remember.")
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 12))
            .transition(.opacity)
        }
    }

    /// The book's words, with the bold idea it opens with set bold, as the book sets it.
    private var words: Text {
        let book = Font.system(size: 16, design: .serif).italic()
        guard let lead = card.lead, card.answer.hasPrefix(lead) else { return Text(card.answer).font(book) }
        return Text(lead).font(.system(size: 16, weight: .semibold, design: .serif).italic())
            + Text(card.answer.dropFirst(lead.count)).font(book)
    }
}

/// Bencho's Text rise (bencho.dev), as one wave: the book's words come up out of a soft blur, down the passage mostly
/// and along each line a little, so the eye sees a sweep rather than a sequence. Eased out, never sprung: text that
/// overshoots its line reads as a glitch.
nonisolated private struct Rise: TextRenderer {
    static let sweep = 0.7, each = 0.9
    static var total: Double { sweep + each }
    var elapsed: Double
    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        guard elapsed < Self.total else { for line in layout { ctx.draw(line) }; return }
        let box = layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
        let w = max(box.width, 1), h = max(box.height, 1)
        func at(_ r: CGRect) -> Double { Double((r.midY - box.minY) / h) * 0.7 + Double((r.midX - box.minX) / w) * 0.3 }
        let glyphs = layout.flatMap { $0 }.flatMap { $0 }
        let first = glyphs.map { at($0.typographicBounds.rect) }.min() ?? 0
        for g in glyphs {
            let r = g.typographicBounds.rect
            let p = min(max((elapsed - (at(r) - first) * Self.sweep) / Self.each, 0), 1)
            let e = p >= 1 ? 1 : 1 - pow(2, -10 * p)
            var c = ctx
            c.opacity = e
            if e < 0.99 { c.addFilter(.blur(radius: 8 * (1 - e))) }
            c.translateBy(x: 0, y: r.height * 0.3 * (1 - e))
            c.draw(g)
        }
    }
}

/// A blur for a card on its way out, so it softens instead of leaving as a sharp copy of itself.
private struct Soft: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

/// A band of light passing over waiting text, so a few seconds of waiting reads as work going on, not a freeze.
/// It stops the moment the text goes; with Reduce Motion the text stays still.
struct Shimmer: ViewModifier {
    @State private var t: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduce {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .primary.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5)
                            .offset(x: (t * 1.5 - 0.5) * g.size.width)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { t = 1 } }
    }
}

/// Plays the rise once, as the words arrive; Reduce Motion shows them at once.
struct Rising: ViewModifier {
    @State private var elapsed = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .textRenderer(Rise(elapsed: reduce ? Rise.total : elapsed))
            .onAppear { withAnimation(.linear(duration: Rise.total)) { elapsed = Rise.total } }
    }
}

/// A chapter's name as a label. A bare numeral (\u{201C}I\u{201D}, \u{201C}12\u{201D}) alone reads as a stray mark, so it says what it is.
func chapterLabel(_ title: String) -> String {
    title.count <= 4 && !title.contains(where: \.isWhitespace) && !title.contains(where: \.isLowercase) ? "Chapter \(title)" : title
}
