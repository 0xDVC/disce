import Foundation

/// Something he met while reading and wants to look into, saved so he can read on: a plan for when to come back to it
/// is what lets it go (Masicampo and Baumeister, 2011). It is offered when he finishes a section, never before.
nonisolated struct RabbitHole: Codable, Identifiable, Equatable, Sendable {
    /// The words he saved and their place, kept as the highlight they become once he says what he found.
    var at: Highlight
    /// What the words left him wondering; nil until it's written, or when it couldn't be.
    var question: String?
    /// His guess, what came back, and anything he asked after.
    var turns: [AskTurn] = []
    var id: UUID { at.id }

    /// How long one look lasts, so his place in the book isn't lost to it.
    static let minutes = 10

    /// The section reading on from one contents entry to another finishes, the widest one: past 2.1.2 into 2.2 it is
    /// 2.1. Going into the parts under an entry finishes nothing. Landing in a later chapter's parts, as a page that
    /// holds 2, 2.1 and 2.2 does, still finishes the one before it.
    static func finished(_ from: Int, _ to: Int, depths: [Int]) -> Int? {
        guard depths.indices.contains(from), depths.indices.contains(to), to > from else { return nil }
        // The entry and the sections it lies in, narrowest first.
        var within = [from]
        for i in stride(from: from - 1, through: 0, by: -1) where depths[i] < depths[within.last!] { within.append(i) }
        // A section holds `to` when every entry after it up to `to` sits deeper. Those left behind come first.
        return within.last { k in depths[(k + 1)...to].contains { $0 <= depths[k] } }
    }
}

extension Gateway {
    nonisolated static let holeForm = Form(name: "rabbit_hole", description: "What to say to him.", schema: Data("""
        {"type": "object", "required": ["say"], "additionalProperties": false,
         "properties": {"say": {"type": "string", "description": "The words he sees, plain text."}}}
        """.utf8))

    nonisolated static let wonderRules = """
        A learner reading a book saved a few words to look into later, because they made him curious. "say" is the one \
        question those words most likely left him with: something he would want to know that the book's text around \
        them doesn't answer. Ask about the words themselves, how something came to be, why it is so, or where it leads. \
        One plain question, at most 14 words. Never answer it.
        """

    nonisolated static let digRules = """
        A learner saved some words from his book to look into, and now has a few minutes for them. This goes past the \
        book, so answer from general knowledge, in plain words, at most 130 words.
        - His first reply is a guess made before looking. Say what in it is right, then what it misses or gets wrong, \
        and give the answer. If he says he doesn't know, just give the answer.
        - After that, answer what he asks, on this question and not on neighbouring ones.
        - Give the cause and one concrete case, not a list of facts.
        - When you aren't sure of a name, a date or a number, say so or leave it out. When people disagree, say so.
        - Stop when the question is answered. Never end with a question, a teaser or something else to look into: he \
        goes back to his book after this.
        Never praise. Plain text, no markdown.
        """

    /// The question his saved words leave open, or nil when the model can't be used or its reply isn't one.
    func wonder(_ words: String, around: [Passage]) async -> String? {
        let text = "BOOK TEXT:\n\(around.map { Self.shown($0, in: around) }.joined(separator: "\n\n"))\n\nTHE WORDS HE SAVED:\n\(words.prefix(1_000))"
        guard let q = try? await say(Self.wonderRules, text), q.hasSuffix("?"), (3...20).contains(q.split(separator: " ").count) else { return nil }
        return q
    }

    /// What there is to say to his guess, or to what he asked after it.
    func dig(_ hole: RabbitHole, _ words: String, around: [Passage]) async -> AskTurn {
        var turn = AskTurn(depth: hole.turns.contains { !$0.failed } ? .question : .check, question: words)
        let said = hole.turns.filter { !$0.failed }.suffix(6).map { "He said: \($0.question)\nYou said: \($0.answer)" }
        let text = """
            BOOK TEXT around the words:
            \(around.map { Self.shown($0, in: around) }.joined(separator: "\n\n"))

            THE WORDS HE SAVED: \(hole.at.text.prefix(1_000))
            THE QUESTION: \(hole.question ?? "What lies behind these words?")
            \(said.isEmpty ? "" : "\nSO FAR:\n\(said.joined(separator: "\n\n"))\n")
            \(turn.depth == .check ? "HIS GUESS" : "HE ASKS"): \(words.prefix(2_000))
            """
        do {
            let answer = try await say(Self.digRules, text)
            if (3...200).contains(answer.split(separator: " ").count) { turn.answer = answer } else { turn.failed = true }
        } catch {
            turn.failed = true
            turn.why = Self.inSettings(error)
        }
        return turn
    }

    private func say(_ rules: String, _ text: String) async throws -> String {
        struct Filled: Decodable { let say: String }
        let data = try await fill(Self.holeForm, tier: .live, system: rules, text: text)
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { throw Refusal.badReply }
        return Grounding.tidy(f.say)
    }
}
