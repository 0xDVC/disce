import Foundation

/// What the tutor does after each answer, decided by code from the grade and the turns so far, never by the model.
/// The socratic-tutor skill's order: a narrower question at what's missing, then the idea in a world he knows, then
/// the explanation. It keeps to that order and never goes round in it: a learner who has the idea but not the book's
/// word is told the word, and one who says he's lost, or has had two narrower questions, is met where he is.
nonisolated enum Tutoring {
    enum Step: Equatable {
        /// The book's words come up, and he rates himself.
        case reveal
        case ask(Move)
    }

    /// Narrower questions in a row before the tutor steps back. Past two, a narrower question only has him guess.
    static let mostNarrower = 2

    /// The next step after an answer was graded. `rightCold` counts cold answers already in the book's terms this
    /// session, before this one; `missesInRow` counts cards before this one he missed cold.
    static func next(turns: [Turn], showed: Showed, reply: String, missesInRow: Int, rightCold: Int) -> Step {
        // After an explanation, the term named, the bridge or a pushback, the book's words come up whatever he wrote:
        // the card comes back tomorrow, when he says it unhelped.
        if [.explain, .name, .again, .pushback].contains(turns.last?.move) { return .reveal }
        if showed == .terms {
            // Right cold: now and then, \u{201C}Are you sure?\u{201D}, so he can show it holds.
            return turns.isEmpty && rightCold % 3 == 0 ? .ask(.pushback) : .reveal
        }
        // He has the idea and lacks only the book's word for it. Not knowing a word isn't not understanding: the tutor
        // says so and gives him the word, instead of fishing for it.
        if showed == .idea { return .ask(.name) }
        if turns.isEmpty {
            // A second cold miss in a row says he hasn't got this part of the book yet; questions would only have
            // him guess. The book's words instead, to read.
            return missesInRow >= 1 ? .reveal : .ask(.narrower)
        }
        if stuck(reply) { return stepBack(turns) }
        if trailing(.narrower, in: turns) >= mostNarrower { return stepBack(turns) }
        return .ask(.narrower)
    }

    /// Where the tutor goes when narrowing has stopped helping: the idea in a world he knows, once, then the
    /// explanation.
    static func stepBack(_ turns: [Turn]) -> Step {
        turns.contains { $0.move == .simpler } ? .ask(.explain) : .ask(.simpler)
    }

    /// He says he's lost, or asks what the question has to do with anything: narrowing further won't reach him.
    static func stuck(_ reply: String) -> Bool {
        let t = Grounding.normalize(reply)
        return t.firstMatch(of: /\b(not sure|no idea|no clue|idk|dunno|(do ?n.?t|do not) (know|get|understand|follow)|confused|lost me|i'?m lost|what do you mean|how is (that|this|it) (related|relevant|connected)|what does (that|this) have to do)\b/) != nil
    }

    private static func trailing(_ move: Move, in turns: [Turn]) -> Int {
        turns.reversed().prefix { $0.move == move }.count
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
