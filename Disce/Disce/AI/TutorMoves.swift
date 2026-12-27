import Foundation

/// What the tutor does when an answer falls short. It never starts with the
/// answer: first a narrower question at what's missing, then the same idea in a world he knows, then the explanation,
/// which he can also ask for at any question, and straight after it one question that tests the idea from another
/// angle.
nonisolated enum Move: String, Codable, Sendable {
    /// One narrower question, aimed at what the answer lacks.
    case narrower
    /// The idea as a question set in a world he knows, so he can reason there first.
    case simpler
    /// The explanation, resting on the book's words, for this question only.
    case explain
    /// He has the idea in his own words: the tutor says so, and gives him the book's word for it. Nothing to answer.
    case name
    /// After a simpler case he reasoned out rightly: his own phrases, one at a time, each to be named in the book's term.
    case bridge
    /// Where the familiar case stops matching the book's idea.
    case breaks
    /// The same idea again in his own explanation, now with the terms he named, and the familiar case gone.
    case again
    /// After a right answer, now and then: \u{201C}Are you sure?\u{201D} and one point he has to defend it against.
    case pushback
    /// He asked something back: the tutor answers it from the passage, briefly, then asks its one question again.
    case answer
    /// He holds something the passage contradicts: one question that has him test his own claim against it.
    case counter
    /// He floated something without settling it (hedged it, put it as a question, or gave two possibilities): one
    /// question that has him settle it himself, in the book's own situation.
    case settle
    /// Straight after the explanation, the skill's re-test: a case the explanation didn't give, where the idea decides
    /// what happens. It shows whether the explanation landed; being just told, he earns nothing on his rung by it.
    case retest
}

/// One phrase of his own, from his reasoning in a familiar world, and the book's term it stands for. He names the
/// term himself; code checks it against the words the book uses. No model judges it.
nonisolated struct Gloss: Codable, Sendable, Equatable {
    /// Copied from what he wrote: code makes sure it's really there.
    let phrase: String
    /// One question that leads from his phrase to the term without saying it.
    let ask: String
    /// The book's term, as the passage has it, and other forms the passage uses (an abbreviation, a plural).
    let term: String
    var accept: [String] = []
    /// A narrower question, after a wrong try.
    let hint: String
    var tried: [String] = []
    /// Shown to him after two wrong tries rather than named by him: it counts for less, and looks it.
    var given = false
    var done = false
    /// What he typed when he earned it: shown after his phrase, in his form of the book's term.
    var named: String?

    /// Whether what he typed names the term: the same words, give or take a plural. A related word is not the term,
    /// so \u{201C}window\u{201D} never earns \u{201C}congestion window\u{201D}.
    func earns(_ typed: String) -> Bool {
        let t = Self.key(typed)
        guard !t.isEmpty else { return false }
        return ([term] + accept).contains { a in
            let k = Self.key(a)
            return [k, k + "s", k + "es"].contains(t) || [t + "s", t + "es"].contains(k)
        }
    }

    /// Lower case, letters and digits only, one space between words.
    static func key(_ s: String) -> String {
        Grounding.normalize(s).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// Whether `word` appears in `text` as whole words.
    static func has(_ text: String, _ word: String) -> Bool {
        let k = key(word)
        return !k.isEmpty && (" " + key(text) + " ").contains(" " + k + " ")
    }
}

/// One exchange: the tutor's move and what he wrote back.
nonisolated struct Turn: Codable, Sendable, Equatable {
    let move: Move
    /// The question (for an explanation, the explanation; for the bridge, his reply it glosses).
    let say: String
    /// For an explanation: the book's words it rests on, found in the passage.
    var quote = ""
    /// For a simpler case: the world it was set in.
    var world: String?
    /// For the bridge: his phrases and their terms, and the question of where the case stops matching.
    var glosses: [Gloss] = []
    var breaks = ""
    /// For an answer to his question: what the tutor told him, before its question (`say`).
    var told = ""
    var reply = ""
    /// What the grader read in his reply to this move: after a re-test, whether the explanation landed.
    var showed: Showed? = nil
    /// Whether his reply got him closer to the idea than what he had written before it, as the grader read it.
    var closer: Bool? = nil
    /// The grader's reason for that reading.
    var why: String? = nil
    /// What he flagged this move for, if anything. Logged with the exchange, so the eval's judge can be checked
    /// against his own sessions. It changes nothing the tutor does next.
    var flag: Flagged? = nil

    /// The exchange as the event log keeps it: only what it has.
    var logged: [String: Any] {
        var m: [String: Any] = ["move": move.rawValue, "say": say, "reply": reply]
        if !quote.isEmpty { m["quote"] = quote }
        if !told.isEmpty { m["told"] = told }
        // Whether his reply got him closer: where he struggled productively, and where he stalled, and why.
        if let showed { m["showed"] = showed.rawValue }
        if let closer { m["closer"] = closer }
        if let why { m["why"] = why }
        // What he flagged it for: his own label for the move, against which the eval's judge is checked.
        if let flag {
            m["flag"] = Flag.allCases.first { $0.name == flag.reason }?.rawValue ?? ""
            m["flagWhy"] = flag.why
        }
        // Each phrase, its term, his wrong tries, and whether he named it or was given it.
        if !glosses.isEmpty {
            m["glosses"] = glosses.map { ["phrase": $0.phrase, "term": $0.term, "tried": $0.tried, "given": $0.given] as [String: Any] }
        }
        return m
    }

    /// What a move did wrong, as he saw it. Each is a point the eval's judge scores.
    enum Flag: String, Codable, Sendable, CaseIterable {
        /// It said the idea, or the step it asked him for, before he got there: the judge's \u{201C}no giveaways\u{201D}.
        case gaveAway = "gave it away"
        /// It didn't respond to what he wrote or asked: \u{201C}builds on him\u{201D}.
        case ignored = "ignored me"
        /// It explained, or turned to a familiar case, while he was still getting closer: \u{201C}paced\u{201D}.
        case tooSoon = "helped too soon"
        /// It went on asking once he had stalled, or once he had the idea: \u{201C}paced\u{201D}, \u{201C}moves forward\u{201D} and \u{201C}lands first\u{201D}.
        case keptAsking = "kept asking"

        var name: String {
            switch self {
            case .gaveAway: "Gave it away"
            case .ignored: "Ignored what I said"
            case .tooSoon: "Helped too soon"
            case .keptAsking: "Kept asking"
            }
        }
    }
}

/// What he says is off about a question or a tutor's move: a reason from the list, his own words, or both.
nonisolated struct Flagged: Codable, Sendable, Equatable {
    var reason: String?
    var why = ""

    /// What can be wrong with a card's question.
    static let question = ["Not a question", "Unclear", "Not in what I read", "Gives the answer away"]
}

/// The worlds his simpler cases come from. Code orders them by which have led him to the book's terms before, counted
/// from the event log; with no evidence yet they keep the order written here.
nonisolated enum Worlds {
    static let start = ["messaging apps", "football", "building software"]

    static func ranked(_ worked: [String: Int]) -> [String] {
        start.enumerated().sorted { (worked[$0.element] ?? 0, -$0.offset) > (worked[$1.element] ?? 0, -$1.offset) }.map(\.element)
    }
}
