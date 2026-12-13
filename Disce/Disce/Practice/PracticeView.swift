import SwiftUI

/// Today's practice for this book, over the book's own window: a chapter just read to its end is checked first, then
/// the day's cards, one at a time with the book gone. Recall first (typing is optional), then the book's own words, then an honest rating.
/// When the day's cards are done, it shows what he has kept. Esc or Later gives the page back.
struct PracticeSpace: View {
    let model: ReaderModel
    @State private var practice: Practice
    @State private var answer = ""
    @State private var shown = false
    @State private var started = Date()
    @State private var leaving = false
    /// A card or memory to go to once the page is back.
    @State private var goTo: Card?
    /// The model's reading of the answer showing, once it's back; nil while it reads or when there was nothing to read.
    @State private var graded: Graded?
    @State private var reading: Task<Void, Never>?
    /// The tutor at work on this card: his cold answer, then each move and what he wrote back.
    @State private var first = ""
    @State private var turns: [Turn] = []
    /// Answers that fell short since the card came up: two, and Explain It is offered.
    @State private var tries = 0
    /// The grader's latest reading: what his writing lacks, what of it the passage contradicts, and the idea's words.
    @State private var read: Verdict?
    /// What his writing showed last, cold or after the tutor's moves.
    @State private var reached: Showed?
    @State private var asking: Task<Void, Never>?
    /// Cold answers already in the book's terms this session: every third, from the first, gets pushed back on.
    @State private var rightCold = 0
    /// At rung 2 and up, a concept is asked through a case the book doesn't give, found when the card comes up.
    @State private var novel: String?
    @State private var finding = false
    /// The other ideas a mixed case is set among: while it's up, the card doesn't say which section it's from.
    @State private var among: [String] = []
    /// The book's term he's typing for the underlined phrase, in the bridge.
    @State private var term = ""
    @FocusState private var typing: Bool

    /// A chapter read to its end and not yet checked: practice opens on it, before the day's cards.
    @State private var chapter: ChapterCheck?

    init(model: ReaderModel) {
        self.model = model
        _practice = State(initialValue: Practice(book: model.record.id, focus: model.focus))
        // A section's one question comes on its own; the chapter's check waits for the chapter's end.
        _chapter = State(initialValue: model.focus == nil ? model.dueCheck() : nil)
    }

    var body: some View {
        Takeover(background: model.paper, dark: model.dark, leaving: leaving,
                 recede: { model.receded = $0 }, arrived: { typing = true }, gone: {
                     model.closePractice()
                     if let goTo { practice.open(goTo) }
                 }) { risen in
            if let chapter {
                ChapterCheckStep(check: chapter, risen: risen, typing: $typing) { words, got in
                    if let words { model.recordCheck(chapter, words: words, got: got) }
                    Task {
                        await practice.reload()
                        withAnimation(.easeOut(duration: 0.2)) { self.chapter = nil }
                    }
                }
                .transition(.opacity.combined(with: .offset(y: -8)))
            } else {
            VStack(spacing: 0) {
                Group {
                    if !practice.loaded {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let sent = practice.sentBack {
                        ReadAgainStep(sent: sent, go: go)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 8)).animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)),
                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                    } else if let card = practice.queue.first {
                        CardView(card: card, cue: novel ?? card.cue, finding: finding, mixed: !among.isEmpty,
                                 prompt: novel == nil ? practice.prompt(card) : among.isEmpty ? "Your answer" : "Which idea is at work, and how?",
                                 answer: $answer, shown: shown, graded: graded, reading: reading != nil,
                                 first: first, turns: turns, asking: asking != nil, offers: offers, term: $term,
                                 typing: $typing, check: check, ask: ask, name: name,
                                 flag: { i, f in if turns.indices.contains(i) { turns[i].flag = f } },
                                 open: { go(card) })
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
        .task { await practice.reload() }
        .task(id: practice.loaded ? practice.queue.first.map { "\($0.id)#\(practice.done)" } : nil) { await findCase() }
    }

    /// Once a concept is in the book's terms, the cold question has done its work: the card asks him to use the idea
    /// on a new case, in a world he knows, a different one each time. After his first, the case is set among the
    /// ideas near it, and which idea it is about is his to see. Without the model it stays the cold question.
    private func findCase() async {
        novel = nil
        among = []
        finding = false
        guard let card = practice.queue.first, card.source == .concept, practice.rung(card) >= 2 else { return }
        let before = practice.answers.filter { $0.card == card.id }.compactMap(\.asked)
        let worlds = Worlds.ranked(EventLog.shared.worlds())
        let mix = practice.among(card).map { $0.concept ?? $0.cue }
        finding = true
        let q = await Gateway.shared.newCase(concept: card.concept ?? card.cue, passage: card.answer,
                                             world: worlds[before.count % worlds.count], before: before, among: mix)
        guard !Task.isCancelled, practice.queue.first?.id == card.id else { return }
        withAnimation(.easeOut(duration: 0.2)) { novel = q; among = q == nil ? [] : mix; finding = false }
        Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
    }

    /// Where he is in the session, quiet in the band the window's title would use.
    private var title: some View {
        HStack(spacing: 4) {
            Text("Practice").foregroundStyle(.secondary).padding(.trailing, 4)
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
                    if let again {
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
                        Button(action: leave) { Text("Back to the Book").frame(minWidth: 120).foregroundStyle(.white) }
                            .buttonStyle(.glassProminent).tint(.coralFill)
                            .keyboardShortcut(.return, modifiers: .command)
                    }
                }
            } else if shown {
                // The model's reading is a suggestion: its rating is the tinted one, and ⌘Return takes it.
                // A right answer that gave way under pushback didn't hold: the suggestion steps down to the idea.
                let caved = Tutoring.caved(turns, reached: reached)
                let suggested: Rating? = if case .model(let v, _, _)? = graded { caved ? .partly : v.showed.rating } else { nil }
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
                // Check reads what he wrote; with nothing written on a cold card it simply shows the book's words.
                let empty = answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack(spacing: 10) {
                    Button(action: leave) { Text("Later").frame(minWidth: 72) }
                        .buttonStyle(.glass)
                    Button(action: check) {
                        Text(empty && turns.isEmpty ? "Show Answer" : "Check").frame(minWidth: 120).foregroundStyle(.white)
                    }
                    .buttonStyle(.glassProminent).tint(.coralFill)
                    .keyboardShortcut(.return, modifiers: .command)
                    // Never greyed: a disabled tinted capsule all but vanishes. Check waits on its own.
                }
            }
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .opacity(practice.loaded ? 1 : 0)
    }

    /// The tutor's offers beside its latest question: a case from a world he knows, once; the explanation after two
    /// tries, as the socratic-tutor skill allows.
    private var offers: [Move] {
        guard let last = turns.last, [.narrower, .simpler, .answer, .counter].contains(last.move), !shown else { return [] }
        return (turns.contains { $0.move == .simpler } ? [] : [.simpler]) + (tries >= 2 ? [.explain] : [])
    }

    /// Reads what he has written against the book's passage. The book's terms, or an answer after an explanation,
    /// show the book's words; anything short of them gets the tutor's next question instead. Without the model it
    /// shows the book's words and he rates himself, as before.
    private func check() {
        guard !shown, !finding, reading == nil, asking == nil, let card = practice.queue.first else { return }
        if turns.last?.move == .bridge { return name(give: false) }
        let written = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { if turns.isEmpty { reveal() }; return }
        if turns.isEmpty { first = written } else { turns[turns.count - 1].reply = written }
        typing = false
        // \u{201C}I don't know\u{201D} is an answer: there is nothing to narrow, so the book's words come up, and nothing
        // leaves the Mac to read it.
        if turns.isEmpty, Self.unknown(written) { return reveal() }
        // Lost partway, or asking what this has to do with anything: nothing to grade, and another narrower question
        // won't reach him. The tutor steps back, and nothing leaves the Mac to read his reply.
        if !turns.isEmpty, [.narrower, .pushback, .answer, .counter].contains(turns.last?.move), Tutoring.stuck(written),
           case .ask(let m) = Tutoring.stepBack(turns) { tries += 1; return ask(m) }
        switch turns.last?.move {
        case .breaks?:
            // Where the case breaks is his to reason out, not graded. Then the idea again, with the case gone.
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.3)) { turns.append(Turn(move: .again, say: Self.again)) }
            answer = ""
            Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
            return
        default: label(card)
        }
    }

    /// \u{201C}I don't know\u{201D}, \u{201C}no idea\u{201D}, \u{201C}?\u{201D}, and the like.
    static func unknown(_ s: String) -> Bool {
        let t = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if t.isEmpty || t.count > 40 { return t.isEmpty }
        return t.firstMatch(of: /^(i\s+)?(really\s+)?(do\s*n.?t|do not|dont)\s+(know|remember|recall)|^no\s+(idea|clue)|^not\s+sure|^idk|^dunno|^no\s+idea/) != nil
    }

    /// Meaning, not wording: his own explanation, now carrying the terms he named. Judged on whether it's right, never
    /// on how close it sits to the author's sentence.
    private static let again = "Now explain it again, using the terms you named."

    /// Reads all he has written against the passage, and decides the tutor's next step from it.
    private func label(_ card: Card) {
        let said = ([first] + turns.map(\.reply)).filter { !$0.isEmpty }
        let concept = card.concept ?? card.lead ?? card.cue
        // His answer to a case in a world he knows is read against that case alone: whether he reasoned it out there
        // decides between the bridge and the explanation. It says nothing yet of what he has of the book's idea.
        let familiar = turns.last?.move == .simpler ? turns.last?.say : nil
        reading = Task {
            let g: Graded
            if let familiar {
                g = await Gateway.shared.label(said.last ?? "", concept: concept, passage: card.answer, asked: familiar)
            } else {
                g = await Gateway.shared.label(said.last ?? "", earlier: said.dropLast().joined(separator: "\n"),
                                               concept: concept, passage: card.answer, asked: novel,
                                               question: card.source == .concept ? card.cue : nil, among: among)
            }
            guard !Task.isCancelled, practice.queue.first?.id == card.id else { return }
            reading = nil
            // The cold answer is the evidence: it alone is rated and places the concept.
            if turns.isEmpty { withAnimation(.easeOut(duration: 0.2)) { graded = g } }
            guard case .model(let v, _, _) = g else { return reveal() }
            if familiar == nil { reached = v.showed }
            // Whether this reply got him closer decides how long the tutor keeps asking before it helps more.
            if !turns.isEmpty { turns[turns.count - 1].closer = v.closer; turns[turns.count - 1].why = v.why }
            // Asked again after rereading, a miss gets the tutor: the passage alone didn't do it.
            let step = Tutoring.next(turns: turns, showed: v.showed, reply: turns.last?.reply ?? first,
                                     missesInRow: practice.retests.contains(card.id) ? 0 : practice.missesInRow,
                                     rightCold: rightCold, wrong: v.wrong ?? "")
            if v.showed == .terms, turns.isEmpty { rightCold += 1 }
            guard case .ask(let m) = step else { return reveal() }
            read = v
            if m == .bridge { return bridge(card, reply: said.last ?? "") }
            if ![.pushback, .answer].contains(m) { tries += 1 }
            ask(m)
        }
    }

    /// From his reasoning in the familiar world to the book's terms: his own phrases, one at a time, each for him to
    /// name. Nothing in his reply that maps to a term, and the explanation comes instead, the ladder's last rung.
    private func bridge(_ card: Card, reply: String) {
        let world = turns.last?.world, question = turns.last?.say ?? novel ?? card.cue
        asking = Task {
            let b = await Gateway.shared.bridge(concept: card.concept ?? card.lead ?? card.cue, question: question,
                                                passage: card.answer, reply: reply, world: world)
            guard !Task.isCancelled, practice.queue.first?.id == card.id else { return }
            asking = nil
            guard let b else { return ask(.explain) }
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.3)) { turns.append(b) }
            term = ""
            Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
        }
    }

    /// He names the book's term for the underlined phrase; code checks it against the book's words. After two wrong
    /// tries Show Me gives it, set apart as given. Once every phrase has its term: where the case breaks, then the idea
    /// again in the book's words.
    private func name(give: Bool) {
        guard var t = turns.last, t.move == .bridge, let i = t.glosses.firstIndex(where: { !$0.done }) else { return }
        if give {
            t.glosses[i].given = true
            t.glosses[i].done = true
        } else {
            let typed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !typed.isEmpty else { return }
            if t.glosses[i].earns(typed) { t.glosses[i].done = true; t.glosses[i].named = typed } else { t.glosses[i].tried.append(typed) }
        }
        term = ""
        withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.28)) { turns[turns.count - 1] = t }
        guard !t.glosses.contains(where: { !$0.done }) else { return }
        let next = t.breaks.isEmpty ? Turn(move: .again, say: Self.again) : Turn(move: .breaks, say: t.breaks)
        withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.3).delay(0.24)) { turns.append(next) }
        answer = ""
        Task { try? await Task.sleep(for: .milliseconds(420)); typing = true }
    }

    /// Asks the model for the tutor's next move. A reply that fails the checks gives way to the book's words.
    private func ask(_ move: Move) {
        guard asking == nil, let card = practice.queue.first else { return }
        typing = false
        let used = Set(turns.compactMap(\.world))
        let world = move == .simpler ? Worlds.ranked(EventLog.shared.worlds()).first { !used.contains($0) } : nil
        let said = [first] + turns.map(\.reply)
        asking = Task {
            func tutor(_ m: Move) async -> Turn? {
                await Gateway.shared.tutor(m, concept: card.concept ?? card.lead ?? card.cue, question: novel ?? card.cue,
                                           passage: card.answer, said: said, missing: read?.missing ?? "", world: world,
                                           asked: turns.map(\.say), wrong: read?.wrong ?? "", idea: read?.quote ?? "")
            }
            // Nothing that passes the checks: the next move to try, rather than leaving him where he was.
            var m = move, t = await tutor(move)
            while t == nil, let f = Tutoring.fallback(m), !Task.isCancelled { m = f; t = await tutor(f) }
            guard !Task.isCancelled, practice.queue.first?.id == card.id else { return }
            asking = nil
            // No move that passes the checks: before the tutor's first question the book's words come up; after it,
            // the question he has stays, with its field, rather than ending the card on him.
            guard let t else {
                if turns.isEmpty { reveal() } else { Task { try? await Task.sleep(for: .milliseconds(170)); typing = true } }
                return
            }
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.3)) { turns.append(t) }
            answer = ""
            // Naming the term asks nothing of him: the book's words come up under it, and he rates.
            if t.move == .name { return reveal() }
            Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
        }
    }

    private func reveal() {
        guard !shown else { return }
        Sound.flip.play()
        shown = true
        typing = false
    }

    private func rate(_ r: Rating) {
        reading?.cancel()
        reading = nil
        asking?.cancel()
        asking = nil
        withAnimation {
            practice.answer(r, seconds: min(Date.now.timeIntervalSince(started), 120), graded: graded,
                            tutored: turns, reached: turns.isEmpty ? nil : reached, asked: novel, among: among)
        }
        novel = nil
        among = []
        graded = nil
        first = ""
        turns = []
        tries = 0
        read = nil
        reached = nil
        (practice.queue.isEmpty ? Sound.done : Sound.place).play()
        // A section's check is one question: answered, the book comes straight back.
        if practice.focus != nil, practice.queue.isEmpty { return leave() }
        answer = ""
        shown = false
        started = .now
        // Focus the next card's field once it is on screen; set in the same update, the old field takes it with it.
        Task { try? await Task.sleep(for: .milliseconds(170)); typing = true }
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

/// Two cold misses in a row: the questions he missed go back to the book with him. Questions met before reading steer
/// attention to what answers them (the prequestion effect, Carpenter and Toftness), where rereading alone does little;
/// asked again afterwards, cold, they show whether the reading did it.
private struct ReadAgainStep: View {
    let sent: Practice.SentBack
    let go: (Card) -> Void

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
                    ForEach(sent.missed) { c in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(c.cue)
                                .font(.system(size: 18, design: .serif)).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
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

    var body: some View {
        let days = recalled
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(practice.cards.contains { $0.book == model.record.id } ? "Done for today" : "Nothing to practise yet")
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
        }
    }

    private var line: String {
        guard practice.cards.contains(where: { $0.book == model.record.id }) else {
            return skimmed.isEmpty ? "Practice asks only about what you\u{2019}ve read. Read on, and the ideas you pass come here to think through." : skimmed
        }
        let n = practice.answeredToday
        let did = n == 0 ? "" : "You practised \(n) idea\(n == 1 ? "" : "s") today. "
        // Said plainly, never as a score: those questions wait until the chapter has been read again.
        var seen = Set<String>()
        let titles = practice.waiting.filter { $0.book == model.record.id && seen.insert($0.title).inserted }.map { "\u{201C}\($0.title)\u{201D}" }
        let waits = titles.isEmpty ? "" : "The rest of \(ListFormatter.localizedString(byJoining: titles)) "
            + (titles.count == 1 ? "waits until you\u{2019}ve read it again. " : "wait until you\u{2019}ve read them again. ")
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
}

private extension AfterHelp.Way {
    var name: String {
        switch self {
        case .reasoned: "You reasoned it out"
        case .explained: "The tutor explained it"
        case .read: "You read the book\u{2019}s words"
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
    /// Flags the tutor's move at this index, or clears its flag.
    let flag: (Int, Turn.Flag?) -> Void
    let open: () -> Void
    /// The tutor's move the pointer is over, whose flag shows.
    @State private var over: Int?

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
                    Text("Finding a new case\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                        .padding(.top, 12)
                }
                Text(cue)
                    .font(.system(size: 22, design: .serif))
                    .tracking(-0.2)
                    .lineSpacing(3)
                    .foregroundStyle(shown || !turns.isEmpty ? .secondary : .primary)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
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
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                    Text(t.quote).font(.system(size: 15, design: .serif).italic()).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if t.move == .answer {
            // His question answered in plain type, then the tutor's question in the book's type.
            VStack(alignment: .leading, spacing: 10) {
                Text(t.told).font(.system(size: 15)).lineSpacing(2).foregroundStyle(now && !shown ? .primary : .secondary)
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
                flagMenu(i, t).opacity(t.flag != nil || over == i ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onHover { on in withAnimation(.easeOut(duration: 0.15)) { over = on ? i : (over == i ? nil : over) } }
            .padding(.trailing, -32)
        }
    }

    private func flagMenu(_ i: Int, _ t: Turn) -> some View {
        Menu {
            ForEach(Turn.Flag.allCases, id: \.self) { f in
                Toggle(f.name, isOn: Binding(get: { t.flag == f }, set: { flag(i, $0 ? f : nil) }))
            }
            if t.flag != nil {
                Divider()
                Button("Remove Flag") { flag(i, nil) }
            }
        } label: {
            // The whole slot takes the click, not just the flag's pixels.
            Image(systemName: t.flag == nil ? "flag" : "flag.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(t.flag == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.coral))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(t.flag.map { "Flagged: \($0.name)" } ?? "Flag This")
        .accessibilityLabel(t.flag.map { "Flagged: \($0.name)" } ?? "Flag the tutor\u{2019}s message")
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
            Text(gap.isEmpty ? v.showed.rating.name : "Missing: \(gap)")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .lineLimit(1)
                .help(v.missing)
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

/// Plays the rise once, as the words arrive; Reduce Motion shows them at once.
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
