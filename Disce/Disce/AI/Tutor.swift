import Foundation

/// What the tutor does when an answer falls short, in the socratic-tutor skill's order. It never starts with the
/// answer: first a narrower question at what's missing, then, if he asks, the same idea in a world he knows, and only
/// after two tries the explanation, which he then says back.
nonisolated enum Move: String, Codable, Sendable {
    /// One narrower question, aimed at what the answer lacks.
    case narrower
    /// The idea as a question set in a world he knows, so he can reason there first.
    case simpler
    /// The explanation, resting on the book's words, for this question only.
    case explain

    /// What an answer after this move counts as having seen.
    var help: Help {
        switch self { case .narrower: .hint; case .simpler: .simpler; case .explain: .explained }
    }
}

/// One exchange: the tutor's move and what he wrote back.
nonisolated struct Turn: Codable, Sendable, Equatable {
    let move: Move
    /// The question (or, for an explanation, the explanation).
    let say: String
    /// For an explanation: the book's words it rests on, found in the passage.
    var quote = ""
    /// For a simpler case: the world it was set in.
    var world: String?
    var reply = ""
}

/// The worlds his simpler cases come from. Code orders them by which have led him to the book's terms before, counted
/// from the event log; with no evidence yet they keep Neil's own order.
nonisolated enum Worlds {
    static let start = ["messaging apps", "football", "building software"]

    static func ranked(_ worked: [String: Int]) -> [String] {
        start.enumerated().sorted { (worked[$0.element] ?? 0, -$0.offset) > (worked[$1.element] ?? 0, -$1.offset) }.map(\.element)
    }
}

nonisolated extension Grounding {
    /// The model's move, kept only when it is what the move should be: a single open question that doesn't hand over
    /// the book's words, or an explanation resting on a quote that really is in the passage.
    static func turn(_ data: Data, move: Move, passage: String, world: String?) -> Turn? {
        struct Filled: Decodable { let say: String; let quote: String }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        let say = f.say.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let words = say.split(separator: " ").count
        switch move {
        case .narrower, .simpler:
            // One question, about one thing: \u{201C}what passes, and what does it do?\u{201D} is two.
            guard say.hasSuffix("?"), say.filter({ $0 == "?" }).count == 1, (4...(move == .simpler ? 40 : 28)).contains(words),
                  say.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) == nil,
                  !echoes(say, passage) else { return nil }
            return Turn(move: move, say: say, world: move == .simpler ? world : nil)
        case .explain:
            guard (4...70).contains(words), quoted(f.quote, in: passage) else { return nil }
            return Turn(move: move, say: say, quote: f.quote)
        }
    }
}

extension Gateway {
    nonisolated static let turnForm = Form(name: "tutor_move", description: "The tutor's next move.", schema: Data("""
        {"type": "object", "required": ["say", "quote"], "additionalProperties": false,
         "properties": {
           "say": {"type": "string", "description": "What the tutor says to the learner."},
           "quote": {"type": "string", "description": "For an explanation, words copied exactly from the PASSAGE it rests on. Otherwise empty."}}}
        """.utf8))

    /// The rules are the socratic-tutor skill's: one question at a time, a narrower question rather than the answer,
    /// no praise, and the book first.
    nonisolated static let tutorRules = """
        You are a Socratic tutor helping one learner understand one idea from the book he is reading. He answered a \
        question without the book, and his answer fell short. Never praise, never say he was close, never apologise.
        - "narrower": ask ONE shorter, narrower question aimed at the single thing his writing lacks, so he can \
        reason his way to it. Build on his own words. Do not give the answer, the book's term or a hint inside the \
        question. Ask about one thing only: never join two asks with "and".
        - "simpler": ask ONE question that sets the same idea in the WORLD given, everyday and concrete, so he can \
        reason it out there first. Do not mention the book's subject or its terms.
        - "explain": explain the idea plainly in two or three sentences, as the book means it, for this question \
        only. Put in "quote" the words from the PASSAGE that state it, copied exactly.
        The book leads: everything you say must agree with the passage. "say" is plain text, no markdown.
        """

    /// The tutor's next move on one concept, or nil when the model can't be used or its reply fails the checks.
    func tutor(_ move: Move, concept: String, question: String, passage: String, said: [String], missing: String,
               world: String?) async -> Turn? {
        let text = """
            Move: \(move.rawValue)\(world.map { "\nWorld: \($0)" } ?? "")
            Concept: \(concept)
            The question he was asked: \(question)

            Passage from the book:
            \(passage)

            What he has written so far, oldest first:
            \(said.filter { !$0.isEmpty }.map { "- \($0)" }.joined(separator: "\n"))

            What his writing most lacks: \(missing.isEmpty ? "the idea itself" : missing)
            """
        // A reply that fails the checks gets one more try: the model words a question differently each time.
        for _ in 0..<2 {
            guard let data = try? await fill(Self.turnForm, tier: .live, system: Self.tutorRules, text: text) else { return nil }
            if let t = Grounding.turn(data, move: move, passage: passage, world: world) { return t }
        }
        return nil
    }
}
