import Foundation

/// What the tutor does after each answer, decided by code from the grade and the turns so far, never by the model.
/// The order is a ladder of help: questions at what's missing, then the idea in a world he knows, then the
/// explanation. What moves him up it is whether his replies are getting anywhere, not how many there have been.
/// Struggle that makes progress is where the learning is, so the tutor keeps asking while each reply gets closer. A
/// reply that gets him no closer is the start of wheel-spinning, and the same kind of help again rarely shifts it, so
/// after `patience` of them the tutor goes one rung up. The explanation always comes in the end: struggle teaches only
/// when one follows it.
nonisolated enum Tutoring {
    enum Step: Equatable {
        /// The book's words come up, and he rates himself.
        case reveal
        case ask(Move)
    }

    /// Questions in a row on one card before the tutor steps back even while he's getting closer: past this, the next
    /// kind of help serves him better than one more question.
    static let mostQuestions = 4
    /// Replies in a row that get him no closer before the tutor goes up a rung. At 1, a learner going round in circles
    /// is helped well in 5 of 9 eval runs, against 1 of 9 at 2 or 3, where a second question of the same kind only has
    /// him restate his guess. Learners getting closer never meet the limit.
    static let patience = 1
    /// His questions answered on one card before the tutor goes on without answering: past two, the passage is the
    /// better answer, and it comes up.
    static let mostAnswers = 2

    /// The moves that ask him to reason without giving him the idea.
    static let questions: Set<Move> = [.narrower, .counter, .answer, .settle]

    /// The next step after an answer was graded. `rightCold` counts cold answers already in the book's terms this
    /// session, before this one; `missesInRow` counts cards before this one he missed cold. `wrong` is a claim of his
    /// the passage contradicts, as the grader found it. Each turn's `closer` says whether his reply to it got closer.
    static func next(turns: [Turn], showed: Showed, reply: String, missesInRow: Int, rightCold: Int, wrong: String = "",
                     patience: Int = Self.patience) -> Step {
        // After an explanation and its re-test, the term named, the bridge or a pushback, the book's words come up
        // whatever he wrote: the card comes back tomorrow, when he says it unhelped.
        if [.explain, .retest, .name, .again, .pushback].contains(turns.last?.move) { return .reveal }
        // After a case in a world he knows, `showed` is about that case. Reasoned out there, it bridges to the book's
        // terms; got wrong there, it would only map his mistake onto them, so the explanation comes instead. A question
        // he asks with it, such as how the case bears on the book, is answered first, as anywhere else.
        if turns.last?.move == .simpler {
            switch showed {
            case .missing: return asks(reply) && answers(turns) < mostAnswers ? .ask(.answer) : .ask(.explain)
            case .idea: return .ask(.bridge)
            case .terms: return .reveal
            }
        }
        // He has it but floats it: hedged, put as a question, or one of two possibilities. A right answer he can't
        // give the reason for isn't his yet, so once per card he settles it himself before the tutor names or
        // confirms it.
        if showed != .missing, floats(reply), !turns.contains(where: { $0.move == .settle }) { return .ask(.settle) }
        if showed == .terms {
            // Right cold: now and then, \u{201C}Are you sure?\u{201D}, so he can show it holds.
            return turns.isEmpty && rightCold % 3 == 0 ? .ask(.pushback) : .reveal
        }
        // He has the idea and lacks only the book's word for it. Not knowing a word isn't not understanding: the tutor
        // says so and gives him the word, instead of fishing for it. A question he asked on the way is answered there,
        // and nothing more is asked.
        if showed == .idea { return .ask(.name) }
        // A second cold miss in a row says he hasn't got this part of the book yet; questions would only have him
        // guess. The book's words instead, to read.
        if turns.isEmpty, missesInRow >= 1 { return .reveal }
        // He asked something, cold or on the way, and hasn't the idea yet: the tutor responds to it before asking
        // anything more, with evidence to reason from rather than the conclusion.
        if turns.last.map({ questions.contains($0.move) }) ?? true, asks(reply) {
            return answers(turns) < mostAnswers ? .ask(.answer) : .reveal
        }
        // He holds something the passage contradicts: he tests his own claim against it. Otherwise, what's missing.
        let ask: Move = wrong.isEmpty ? .narrower : .counter
        if turns.isEmpty { return .ask(ask) }
        if stuck(reply) { return stepBack(turns) }
        // Struggle while it's paying: keep asking while his replies get closer; go up a rung once they stall. A wrong
        // idea takes the same ladder: in a world he knows, his own intuition can show him where the claim fails
        // (Clement's bridging analogies), and if it doesn't, the explanation sets it against the book.
        let asked = turns.reversed().prefix { questions.contains($0.move) }.count
        if stalls(turns) >= max(1, patience) || asked >= mostQuestions {
            // A reply that floats a new possibility hasn't stalled the way a restated guess has: he is weighing
            // something, and settling it on the book's own case comes before a case in another world. Once per card.
            if asked < mostQuestions, floats(reply), !turns.contains(where: { $0.move == .settle }) { return .ask(.settle) }
            return stepBack(turns)
        }
        return .ask(ask)
    }

    static func answers(_ turns: [Turn]) -> Int { turns.filter { $0.move == .answer }.count }

    /// A right cold answer that gave way when the tutor pushed back on it: it didn't hold, whatever came after.
    static func caved(_ turns: [Turn], reached: Showed?) -> Bool {
        turns.contains { $0.move == .pushback } && reached != .terms
    }

    /// Replies in a row, newest first, in the current run of questions, that got him no closer. A question he asked
    /// back is neither progress nor a stall.
    static func stalls(_ turns: [Turn]) -> Int {
        turns.reversed().prefix { questions.contains($0.move) }.filter { !asks($0.reply) }.prefix { $0.closer != true }.count
    }

    /// When the model has nothing for this move that passes the checks, the next move to try, so he is never left
    /// without a next step and never handed the idea before he has tried for it: a counter or an answer that can't be
    /// put without stating the idea gives way to a narrower question, and a narrower question or a familiar case to
    /// the explanation. A question to settle what he floated gives way to the naming when `showed` has the idea, and
    /// to a narrower question when it hasn't. Nil when the move that failed was itself the explanation or a naming.
    static func fallback(_ move: Move, showed: Showed? = nil) -> Move? {
        switch move {
        case .settle: showed == .missing || showed == nil ? .narrower : .name
        case .counter, .answer: .narrower
        case .narrower, .simpler: .explain
        default: nil
        }
    }

    /// Where the tutor goes when narrowing has stopped helping: the idea in a world he knows, once, then the
    /// explanation.
    static func stepBack(_ turns: [Turn]) -> Step {
        turns.contains { $0.move == .simpler } ? .ask(.explain) : .ask(.simpler)
    }

    /// \u{201C}I don't know\u{201D}, \u{201C}no idea\u{201D}, \u{201C}?\u{201D}, and the like, as a cold answer.
    static func unknown(_ s: String) -> Bool {
        let t = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if t.isEmpty || t.count > 40 { return t.isEmpty }
        return t.firstMatch(of: /^(i\s+)?(really\s+)?(do\s*n.?t|do not|dont)\s+(know|remember|recall)|^no\s+(idea|clue)|^not\s+sure|^idk|^dunno|^no\s+idea/) != nil
    }

    /// He says he's lost, or asks what the question has to do with anything: narrowing further won't reach him.
    /// \u{201C}Not sure\u{201D} or \u{201C}idk\u{201D} says so only with little else beside it. Tacked onto a reply that
    /// reasons (\u{201C}unless you mean it makes her overshoot or something, idk\u{201D}), it hedges a guess, and the guess
    /// is his answer to read: taking it as lost would move him to a familiar case just as he reaches the idea.
    static func stuck(_ reply: String) -> Bool {
        let t = Grounding.normalize(reply)
        if t.firstMatch(of: /\b((do ?n.?t|do not) (get|understand|follow)|confused|lost me|i'?m lost|what do you mean(?! by)|how is (that|this|it) (related|relevant|connected)|what does (that|this) have to do)\b/) != nil {
            return true
        }
        let hedge = /\b(not sure|no idea|no clue|idk|dunno|(i )?(do ?n.?t|do not) know)\b/
        guard t.firstMatch(of: hedge) != nil else { return false }
        return t.replacing(hedge, with: " ").split { !$0.isLetter && $0 != "'" }.count < 5
    }

    /// He puts something forward without holding it: a hedge (\u{201C}not totally sure\u{201D}, \u{201C}I guess\u{201D}), a
    /// question mark, or two possibilities (\u{201C}or is it that\u{2026}\u{201D}).
    static func floats(_ reply: String) -> Bool {
        let t = Grounding.normalize(reply)
        return t.contains("?")
            || t.firstMatch(of: /\b(not (totally |really |entirely |quite |that |100% )?sure|unsure|i guess|maybe|idk|dunno|or is it|or was it|or maybe|or does it|mixing (those|them|these|it) up)\b/) != nil
    }

    /// He asks the tutor something real: a clause shaped as a question (\u{201C}is sweating an example?\u{201D}), not a
    /// guess with a question mark (\u{201C}it pulls it back?\u{201D}), \u{201C}I'm lost\u{201D}, or \u{201C}is that right?\u{201D}.
    /// Typed casually, a question often has no question mark: \u{201C}or wait, was it the perception delay\u{2026}\u{201D}.
    static func asks(_ reply: String) -> Bool {
        guard !stuck(reply) else { return false }
        // \u{201C}Right?\u{201D} and \u{201C}is that right?\u{201D} only ask for a verdict: struck out, so a real question beside
        // them still counts.
        let t = Grounding.normalize(reply)
            .replacing(/\b(is (that|this|it) (right|correct)|am i (right|correct|close)|right|correct)\s*\?/, with: ".")
        return t.firstMatch(of: /(^|[.?!,]\s*)((so|or|but|wait|and|um|oh|hmm|ok|okay|then|like)\s+)*(what|why|how|which|where|who|when|is|are|does|do|did|was|were|can|could|would|should|has|have)\b[^.?!]*\?/) != nil
            || t.firstMatch(of: /\bwait\b[, ]+(or\s+)?(was|is|were|does|did|do) (it|that|this|you|she|he|they)\b/) != nil
            || t.firstMatch(of: /\bwhat do you mean by\b/) != nil
    }

}

nonisolated extension Grounding {
    /// Whether a new question asks again what an earlier one asked: most of its last sentence's content words were
    /// already in an earlier question's last sentence.
    static func repeats(_ question: String, _ before: [String]) -> Bool {
        let q = content(question)
        guard q.count >= 3 else { return before.contains { normalize($0) == normalize(question) } }
        return before.contains { b in
            let c = content(b)
            guard c.count >= 3 else { return false }
            return Double(q.intersection(c).count) / Double(min(q.count, c.count)) >= 0.7
        }
    }

    private static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "with", "is", "are", "was", "be", "it", "its",
        "you", "your", "we", "do", "does", "what", "when", "how", "why", "which", "who", "that", "this", "they", "them",
        "their", "i", "me", "my", "he", "his", "so", "if", "as", "can", "would", "could", "about", "from", "there",
    ]

    /// The content words of a question's last sentence.
    private static func content(_ s: String) -> Set<String> {
        let sentences = normalize(s).split { ".!".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let last = sentences.last ?? ""
        return Set(last.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init).filter { !stopwords.contains($0) })
    }
}
