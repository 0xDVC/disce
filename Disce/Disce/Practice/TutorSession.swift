import SwiftUI

/// The tutoring of one card, from his cold answer to the book's words and a suggested rating. It reads what he writes
/// against the passage, decides the tutor's next move by `Tutoring`'s rules, asks the model for it, and falls back to
/// another move when the model has nothing that passes the checks. The practice space draws it and the tutor eval
/// drives it with a simulated learner, so what the eval measures is the tutor he meets.
///
/// Each action returns once the tutor's next move is up, or the book's words are. Once the session has ended (he rated
/// the card), whatever arrives after is dropped.
@Observable final class TutorSession {
    /// What the session takes from the practice run around it.
    struct Setup {
        /// Cards before this one he missed cold, in a row: after one, a miss here gets the book's words, not questions.
        /// Zero for a question asked again after rereading, where the passage alone didn't do it.
        var missesInRow = 0
        /// Cold answers already in the book's terms this run, before this card: every third, from the first, is
        /// pushed back on.
        var rightCold = 0
        /// The worlds familiar cases and new cases are set in, the ones that have worked for him first.
        var worlds = Worlds.start
        /// At rung 2 and up, the card asks through a new case. Nil asks the card's own question.
        var newCase: NewCase?
        /// The question he had on this card last time, asked again; nil when he has had none, or it's time for another.
        var opening: String?
        /// The opening questions he has had on this card: a fresh one is different.
        var openings: [String] = []
        /// Replies in a row that get him no closer before the tutor goes up a rung.
        var patience = Tutoring.patience
        /// A cold miss on this card goes straight to the book's words, with no tutor: one card in five, by chance, so
        /// that what comes back of ideas tutored and not tutored can be compared fairly.
        var skip = false
    }

    struct NewCase: Equatable {
        /// The cases this card has asked before: the next is a different one.
        var before: [String]
        /// The ideas near it that he has too: a mixed case is set among them.
        var among: [String]
        /// At rung 3 and up, the case asks whether what happened would still happen had one thing been different.
        var whatIf = false
        /// What he asked, said and noted in the chapter, when he asked to go over it: the case aims at his doubts.
        var his = ""
    }

    /// One thing the session did, kept for the eval's scorecard. The app doesn't read it.
    enum Event {
        /// His writing read against the passage, after `turns` tutor turns. `familiar` when it was read against a
        /// familiar case alone, which says nothing yet of what he has of the book's idea.
        case graded(Graded, turns: Int, familiar: Bool)
        /// A move asked of the model, and whether what came back passed the checks.
        case tried(Move, world: String?, passed: Bool)
    }

    let card: Card
    private let gateway: Gateway
    private var setup: Setup

    /// The new case the card asks through, once found.
    private(set) var novel: String?
    /// The other ideas a mixed case is set among: while it's up, the card doesn't say which section it's from.
    private(set) var among: [String] = []
    /// The tutor's question on a card that came without one: a highlight, or an author's boxed idea.
    private(set) var opening: String?
    var whatIf: Bool { novel != nil && setup.newCase?.whatIf == true }
    private(set) var finding = false
    private(set) var first = ""
    private(set) var turns: [Turn] = []
    /// The reading of his cold answer, once it's back: the evidence the card is rated and placed on.
    private(set) var graded: Graded?
    /// What his writing showed last of the book's idea, cold or after the tutor's moves.
    private(set) var reached: Showed?
    private(set) var reading = false
    private(set) var asking = false
    /// The book's words are up, and he rates.
    private(set) var shown = false
    /// He missed it cold and the book's words came up with no tutor, by chance (`Setup.skip`).
    private(set) var skipped = false
    private(set) var log: [Event] = []

    /// The grader's latest reading of the book's idea: what his writing lacks, what of it the passage contradicts, and
    /// the idea's words. It aims the tutor's next move.
    private var read: Verdict?
    private var ended = false
    private var work: Task<Void, Never>?
    private var writing: Task<Void, Never>?

    init(card: Card, gateway: Gateway = .shared, setup: Setup = Setup()) {
        self.card = card
        self.gateway = gateway
        self.setup = setup
        opening = setup.opening
    }

    var question: String { novel ?? opening ?? card.cue }
    /// Whether the card's question is still to be written, which `start` does: a new case, or a highlight's first.
    var finds: Bool { setup.newCase != nil || card.source != .concept && opening == nil }
    /// Whether the question to be written is up already, or on its way.
    private var written: Bool { finding || novel != nil || opening != nil }
    /// Whether the card still opens on a wait for its question.
    var waits: Bool { finds && novel == nil && opening == nil }

    /// Takes this session up for `card` as practice stands now, when its question was written ahead, or he left before
    /// answering it, and is still the one to ask. False when it isn't, and the card needs a session of its own.
    func take(up card: Card, _ now: Setup) -> Bool {
        guard !ended, flagged == nil, first.isEmpty, turns.isEmpty, !shown, written, card == self.card,
              now.newCase == setup.newCase, now.openings == setup.openings, now.opening == setup.opening else { return false }
        setup = now
        return true
    }

    /// He is naming the book's terms for his own phrases.
    var naming: Bool { turns.last?.move == .bridge }

    /// The tutor's offers beside its latest question: a familiar case, once, and the explanation, his at any question
    /// as the socratic-tutor skill's \u{201C}just tell me\u{201D} is. Being told earns nothing on his rung: only his cold
    /// answer places the card. None while his answer is being read: the tutor's next move comes from that.
    var offers: [Move] {
        guard let last = turns.last, [.narrower, .simpler, .answer, .counter].contains(last.move), !shown, !reading else { return [] }
        return (turns.contains { $0.move == .simpler } ? [] : [.simpler]) + [.explain]
    }

    /// The rating the reading of his cold answer suggests, for him to confirm or change. A right answer that gave way
    /// when the tutor pushed back on it didn't hold: the suggestion steps down to the idea.
    var suggested: Rating? {
        guard let v = graded?.verdict else { return nil }
        return Tutoring.caved(turns, reached: reached) ? .partly : v.showed.rating
    }

    // MARK: His actions

    /// Once a concept is in the book's terms, the cold question has done its work: the card asks him to use the idea
    /// on a new case, in a world he knows, a different one each time, and after his first, set among the ideas near
    /// it; once he applies it, whether a case would turn out the same had one thing been different. Without the model
    /// it stays the cold question.
    ///
    /// Asked again, it waits for the question already on its way. Leaving practice doesn't stop one: it's paid for, and
    /// there when he comes back.
    func start() async {
        if writing == nil { writing = Task { await write() } }
        await writing?.value
    }

    private func write() async {
        if card.source != .concept, opening == nil, setup.newCase == nil {
            finding = true
            return await run {
                let q = await self.gateway.opening(self.card, before: self.setup.openings)
                guard !self.ended else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    self.opening = q
                    self.finding = false
                }
            }
        }
        guard let c = setup.newCase, !setup.worlds.isEmpty else { return }
        finding = true
        await run {
            let world = self.setup.worlds[c.before.count % self.setup.worlds.count]
            // What-ifs take turns: one whose change would undo what happened, then one whose change wouldn't.
            let q = await self.gateway.newCase(concept: self.card.concept ?? self.card.cue, passage: self.card.answer, world: world,
                                               before: c.before, among: c.among,
                                               whatIf: c.whatIf ? (c.before.count.isMultiple(of: 2) ? .undoes : .keeps) : nil,
                                               // Every other plain case is a claim to find fault with.
                                               flaw: !c.whatIf && !c.before.count.isMultiple(of: 2), his: c.his)
            guard !self.ended else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.novel = q
                self.among = q == nil ? [] : c.among
                self.finding = false
            }
        }
    }

    /// What he wrote, read against the book's passage. The book's terms, or an answer after an explanation, bring up
    /// the book's words; anything short of them gets the tutor's next move. Nothing written, before the tutor has
    /// asked anything, simply brings up the book's words.
    func answer(_ text: String) async {
        guard !shown, !finding, !reading, !asking, !naming else { return }
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else {
            if turns.isEmpty { reveal() }
            return
        }
        if turns.isEmpty { first = written } else { turns[turns.count - 1].reply = written }
        // \u{201C}I don't know\u{201D} is an answer: there is nothing to narrow, so the book's words come up, and nothing
        // leaves the Mac to read it.
        if turns.isEmpty, Tutoring.unknown(written) { return reveal() }
        // Lost partway, or asking what this has to do with anything: nothing to grade, and another narrower question
        // won't reach him. The tutor steps back, and nothing leaves the Mac to read his reply.
        if [.narrower, .pushback, .answer, .counter].contains(turns.last?.move), Tutoring.stuck(written),
           case .ask(let m) = Tutoring.stepBack(turns) {
            return await run { await self.ask(m) }
        }
        // Where the case breaks is his to reason out, not graded. Then the idea again, with the case gone.
        if turns.last?.move == .breaks {
            withAnimation(Self.lands) { turns.append(Turn(move: .again, say: Self.again)) }
            return
        }
        await run { await self.label() }
    }

    /// One of the tutor's offers taken: a familiar case, or the explanation.
    func take(_ move: Move) async {
        guard offers.contains(move), !asking else { return }
        await run { await self.ask(move) }
    }

    /// He names the book's term for the underlined phrase; code checks it against the book's words. Once every phrase
    /// has its term: where the case breaks, then the idea again in the book's words.
    func name(_ term: String) {
        let typed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        settle(typed)
    }

    /// After two wrong tries he can have the term given, set apart as given.
    func giveTerm() { settle(nil) }

    /// What he flagged the card's question for, once he has.
    private(set) var flagged: Flagged?

    /// He flagged the tutor's move at `i`, or the card's question when it's nil.
    func flag(_ i: Int?, _ f: Flagged) {
        if let i { if turns.indices.contains(i) { turns[i].flag = f } } else { flagged = f }
    }

    /// How the card's question, or the tutor's move at `i`, came to be asked: what a flag needs for a fix, and none of
    /// his words or how his answers were read.
    func how(_ i: Int?) -> String {
        let source = switch card.source {
        case .concept: "concept"
        case .box: "boxed idea"
        case .highlight(let m): "\(m.rawValue) highlight"
        }
        if let i { return "\(source), moves \(turns.prefix(i + 1).map(\.move.rawValue).joined(separator: " > "))" }
        let kind = novel != nil ? (whatIf ? "what-if" : among.isEmpty ? "new case" : "mixed case")
            : opening != nil ? "opening question" : card.source == .concept ? "first question" : "no question written"
        return "\(source), \(kind)"
    }

    /// The question is only the book's words, shown because the model wrote none.
    var bare: Bool { novel == nil && opening == nil && card.source != .concept }

    /// He rated the card: nothing that comes back after counts, and a request still out is stopped.
    func end() {
        ended = true
        work?.cancel()
    }

    // MARK: The tutor

    private var concept: String { card.concept ?? card.lead ?? card.cue }

    /// Meaning, not wording: his own explanation, now carrying the terms he named. Judged on whether it's right, never
    /// on how close it sits to the author's sentence.
    static let again = "Now explain it again, using the terms you named."

    /// How a new move lands under the last.
    private static let lands = Animation.settling(0.3)

    /// Runs one action's requests as work `end` can stop.
    private func run(_ body: @escaping @MainActor () async -> Void) async {
        let task = Task { await body() }
        work = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// Reads all he has written against the passage, and decides the tutor's next step from it.
    private func label() async {
        let said = ([first] + turns.map(\.reply)).filter { !$0.isEmpty }
        // His answer to a case in a world he knows is read against that case alone: whether he reasoned it out there
        // decides between the bridge and the explanation. It says nothing yet of what he has of the book's idea. The
        // re-test after an explanation is such a case too: what he writes there, just told, shows only whether the
        // explanation landed.
        let familiar = [.simpler, .retest].contains(turns.last?.move) ? turns.last?.say : nil
        reading = true
        let g: Graded
        if let familiar {
            g = await gateway.label(said.last ?? "", concept: concept, passage: card.passage, asked: familiar)
        } else {
            g = await gateway.label(said.last ?? "", earlier: said.dropLast().joined(separator: "\n"), concept: concept,
                                    passage: card.passage, asked: novel, question: card.source == .concept ? card.cue : opening,
                                    among: among)
        }
        guard !ended else { return }
        reading = false
        log.append(.graded(g, turns: turns.count, familiar: familiar != nil))
        // The cold answer is the evidence: it alone is rated and places the concept.
        if turns.isEmpty { withAnimation(.easeOut(duration: 0.2)) { graded = g } }
        guard let v = g.verdict else { return reveal() }
        if familiar == nil { reached = v.showed }
        // Whether this reply got him closer decides how long the tutor keeps asking before it helps more.
        if !turns.isEmpty {
            turns[turns.count - 1].showed = v.showed
            turns[turns.count - 1].closer = v.closer
            turns[turns.count - 1].why = v.why
        }
        let step = Tutoring.next(turns: turns, showed: v.showed, reply: turns.last?.reply ?? first,
                                 missesInRow: setup.missesInRow, rightCold: setup.rightCold, wrong: v.wrong ?? "",
                                 patience: setup.patience)
        guard case .ask(let m) = step else { return reveal() }
        // A cold miss on a card drawn to skip the tutor gets the book's words, as reading alone would give them.
        if turns.isEmpty, v.showed == .missing, setup.skip {
            skipped = true
            return reveal()
        }
        read = v
        if m == .bridge { return await bridge(reply: said.last ?? "") }
        await ask(m)
    }

    /// From his reasoning in the familiar world to the book's terms: his own phrases, one at a time, each for him to
    /// name. Nothing in his reply that maps to a term, and the explanation comes instead, the ladder's last rung.
    private func bridge(reply: String) async {
        let world = turns.last?.world, question = turns.last?.say ?? self.question
        asking = true
        let b = await gateway.bridge(concept: concept, question: question, passage: card.passage, reply: reply, world: world)
        guard !ended else { return }
        asking = false
        log.append(.tried(.bridge, world: world, passed: b != nil))
        guard let b else { return await ask(.explain) }
        withAnimation(Self.lands) { turns.append(b) }
    }

    /// Asks the model for the tutor's next move. Nothing that passes the checks gives way to the next move to try.
    private func ask(_ move: Move) async {
        guard !asking else { return }
        let used = Set(turns.compactMap(\.world))
        let world = move == .simpler ? setup.worlds.first { !used.contains($0) } : nil
        let said = [first] + turns.map(\.reply)
        let familiar = turns.last?.move == .simpler ? turns.last?.say ?? "" : ""
        asking = true
        func tutor(_ m: Move) async -> Turn? {
            let t = await gateway.tutor(m, concept: concept, question: question, passage: card.passage, said: said,
                                        missing: read?.missing ?? "", world: world, asked: turns.map(\.say),
                                        wrong: read?.wrong ?? "", idea: read?.quote ?? "", familiar: familiar)
            if !ended { log.append(.tried(m, world: world, passed: t != nil)) }
            return t
        }
        var m = move, t = await tutor(move)
        while t == nil, let f = Tutoring.fallback(m), !ended {
            m = f
            t = await tutor(f)
        }
        guard !ended else { return }
        asking = false
        // No move that passes the checks: before the tutor's first question the book's words come up; after it, the
        // question he has stays, with its field, rather than ending the card on him.
        guard let t else {
            if turns.isEmpty { reveal() }
            return
        }
        withAnimation(Self.lands) { turns.append(t) }
        // Naming the term asks nothing of him: the book's words come up under it, and he rates.
        if t.move == .name { reveal() }
        if t.move == .explain { await retest() }
    }

    /// The skill's re-test, straight after an explanation: one case the explanation didn't give, in a world he knows,
    /// where the idea decides what happens. With no case that passes the checks, he says the idea back instead.
    private func retest() async {
        let used = Set(turns.compactMap(\.world))
        guard let world = setup.worlds.first(where: { !used.contains($0) }) ?? setup.worlds.first else { return }
        asking = true
        let q = await gateway.newCase(concept: concept, passage: card.passage, world: world,
                                      before: turns.filter { $0.move == .simpler }.map(\.say) + [novel].compactMap { $0 })
        guard !ended else { return }
        asking = false
        log.append(.tried(.retest, world: world, passed: q != nil))
        guard let q else { return }
        withAnimation(Self.lands) { turns.append(Turn(move: .retest, say: q, world: world)) }
    }

    /// `typed` nil gives the term.
    private func settle(_ typed: String?) {
        guard var t = turns.last, t.move == .bridge, let i = t.glosses.firstIndex(where: { !$0.done }) else { return }
        if let typed {
            if t.glosses[i].earns(typed) {
                t.glosses[i].done = true
                t.glosses[i].named = typed
            } else {
                t.glosses[i].tried.append(typed)
            }
        } else {
            t.glosses[i].given = true
            t.glosses[i].done = true
        }
        withAnimation(.settling(0.28)) { turns[turns.count - 1] = t }
        guard !t.glosses.contains(where: { !$0.done }) else { return }
        let next = t.breaks.isEmpty ? Turn(move: .again, say: Self.again) : Turn(move: .breaks, say: t.breaks)
        withAnimation(Self.lands.delay(0.24)) { turns.append(next) }
    }

    private func reveal() {
        shown = true
    }
}
