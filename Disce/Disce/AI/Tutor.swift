import Foundation

/// What the tutor does when an answer falls short, in the socratic-tutor skill's order. It never starts with the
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
    /// Straight after the explanation, the skill's re-test: a case the explanation didn't give, where the idea decides
    /// what happens. It shows whether the explanation landed; being just told, he earns nothing on his rung by it.
    case retest

    /// What an answer after this move counts as having seen.
    var help: Help {
        switch self { case .narrower: .hint; case .simpler, .bridge, .breaks, .again: .simpler; case .explain, .retest: .explained; case .name, .answer, .counter: .hint; case .pushback: .none }
    }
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
    /// `idea` is the passage's words for the idea, as the grader found them: a question may set the scene in the
    /// book's words, but not repeat the ones that give the answer.
    static func turn(_ data: Data, move: Move, passage: String, world: String?, asked: [String] = [], idea: String = "") -> Turn? {
        struct Filled: Decodable { let say: String; let quote: String }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        let say = f.say.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let words = say.split(separator: " ").count
        let answer = idea.isEmpty ? passage : idea
        switch move {
        case .narrower, .simpler, .counter:
            // One question, about one thing: \u{201C}what passes, and what does it do?\u{201D} is two. Room for a
            // lead-in that quotes his own words back to him.
            guard say.hasSuffix("?"), say.filter({ $0 == "?" }).count == 1, (4...(move == .narrower ? 40 : 50)).contains(words),
                  say.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) == nil,
                  // A counter states what the passage shows happening, so it may share a few of the idea's words.
                  !echoes(say, answer, run: move == .counter ? 6 : 4), !repeats(say, asked), !recalls(say) else { return nil }
            return Turn(move: move, say: say, world: move == .simpler ? world : nil)
        case .explain:
            guard (4...80).contains(words), quoted(f.quote, in: passage) else { return nil }
            return Turn(move: move, say: say, quote: f.quote)
        case .name:
            // A statement, never another question, resting on the passage's words for the idea.
            guard (4...80).contains(words), !say.contains("?"), quoted(f.quote, in: passage) else { return nil }
            return Turn(move: move, say: say, quote: f.quote)
        case .pushback:
            // Code says \u{201C}Are you sure?\u{201D}; the model gives the one point to weigh, as a statement or one question.
            let body = say.replacingOccurrences(of: #"^(?i)are you sure\?\s*"#, with: "", options: .regularExpression)
            let n = body.split(separator: " ").count
            // Room to quote his words back before the point, as a counter has: at 28, a third of the model's
            // pushbacks ran a few words over, and one card in nine lost its \u{201C}Are you sure?\u{201D}.
            guard (4...40).contains(n), body.filter({ $0 == "?" }).count <= 1, !body.dropLast().contains("?"),
                  body.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) == nil,
                  body.firstMatch(of: /(?i)\b(correct|right|wrong|good|great|well done)\b/) == nil,
                  !echoes(body, passage) else { return nil }
            return Turn(move: move, say: "Are you sure? " + body)
        case .answer:
            // His question answered in a statement resting on the passage, then one question that carries on. The
            // question is `say`, so it is checked against the questions already asked like any other.
            guard say.hasSuffix("?"), say.filter({ $0 == "?" }).count == 1,
                  let cut = say.dropLast().lastIndex(where: { ".!".contains($0) }) else { return nil }
            let told = String(say[...cut]).trimmingCharacters(in: .whitespaces)
            let question = String(say[say.index(after: cut)...]).trimmingCharacters(in: .whitespaces)
            guard (3...45).contains(told.split(separator: " ").count), (4...40).contains(question.split(separator: " ").count),
                  told.firstMatch(of: /(?i)\b(good|great|nice) (question|thinking|point)\b|well done/) == nil,
                  question.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) == nil,
                  quoted(f.quote, in: passage), !echoes(question, answer, run: 6), !repeats(question, asked),
                  !recalls(question) else { return nil }
            return Turn(move: move, say: question, quote: f.quote, told: told)
        case .bridge, .breaks, .again, .retest:
            // The bridge and the re-test have their own forms and checks; the rest are set by code, not asked of the model.
            return nil
        }
    }

    /// A question that asks him what the book says, which he hasn't in front of him: \u{201C}What does the passage say
    /// happens\u{2026}?\u{201D} has him recall, not reason.
    static func recalls(_ question: String) -> Bool {
        question.firstMatch(of: /(?i)\b(what|how) (does|did|do) the (passage|book|author|text|chapter) (say|describe|call|mean|tell)\b/) != nil
            || question.firstMatch(of: /(?i)\bwhat the (passage|book|author|text|chapter) (says|said|describes|calls|means)\b/) != nil
    }
}

nonisolated extension Grounding {
    /// One open question, at most `most` words.
    static func question(_ s: String, most: Int = 28) -> String? {
        let q = squash(s)
        guard q.hasSuffix("?"), q.filter({ $0 == "?" }).count == 1, (3...most).contains(q.split(separator: " ").count) else { return nil }
        return q
    }

    /// The bridge, kept only where code can stand behind it: each phrase is really in his reply, each term really in
    /// the passage, and no question or hint says the term. In the order the phrases come in what he wrote, at most three.
    static func bridge(_ data: Data, reply: String, passage: String) -> (glosses: [Gloss], breaks: String)? {
        struct Filled: Decodable {
            struct Item: Decodable { let phrase: String; let ask: String; let term: String; let accept: [String]; let hint: String }
            let glosses: [Item]
            let breaks: String
        }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        var out: [(at: String.Index, gloss: Gloss)] = []
        for g in f.glosses {
            let phrase = squash(g.phrase).trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,;:!? "))
            guard (1...12).contains(phrase.split(separator: " ").count),
                  let at = reply.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive])?.lowerBound,
                  !out.contains(where: { $0.gloss.phrase.caseInsensitiveCompare(phrase) == .orderedSame }),
                  let ask = question(g.ask), let hint = question(g.hint),
                  Gloss.has(passage, g.term), !Gloss.has(phrase, g.term) else { continue }
            let terms = [g.term] + g.accept.filter { Gloss.has(passage, $0) }
            guard !terms.contains(where: { Gloss.has(ask, $0) || Gloss.has(hint, $0) }) else { continue }
            out.append((at, Gloss(phrase: phrase, ask: ask, term: squash(g.term), accept: Array(terms.dropFirst()), hint: hint)))
        }
        guard !out.isEmpty else { return nil }
        let glosses = out.sorted { $0.at < $1.at }.prefix(3).map(\.gloss)
        // He has named the terms by the time it's asked, so it may use them.
        let breaks = question(f.breaks, most: 32) ?? ""
        return (glosses, breaks)
    }
}

extension Gateway {
    nonisolated static let bridgeForm = Form(name: "bridge", description: "His phrases mapped to the book's terms.", schema: Data("""
        {"type": "object", "required": ["glosses", "breaks"], "additionalProperties": false,
         "properties": {
           "glosses": {"type": "array", "items": {"type": "object", "required": ["phrase", "ask", "term", "accept", "hint"],
             "additionalProperties": false, "properties": {
               "phrase": {"type": "string", "description": "Copied exactly from HIS REPLY, at most ten words."},
               "ask": {"type": "string"}, "term": {"type": "string", "description": "Copied exactly from the PASSAGE."},
               "accept": {"type": "array", "items": {"type": "string"}}, "hint": {"type": "string"}}}},
           "breaks": {"type": "string"}}}
        """.utf8))

    /// Concreteness fading, as the core doc lays it out: his words first, the book's terms named by him, no table of
    /// answers handed over.
    nonisolated static let bridgeRules = """
        A learner reasoned about one idea from his book in a familiar WORLD, in his own words. Lead him from his words \
        to the book's. Choose one to three short phrases from HIS REPLY, each standing for a part of the idea that the \
        PASSAGE names with a term. For each:
        - "phrase": copied exactly from his reply, the fewest words that carry the part, at most ten.
        - "term": the book's word or short term for that part, copied exactly from the PASSAGE.
        - "accept": other forms of the same term the passage uses, such as an abbreviation or a plural. May be empty.
        - "ask": ONE question leading from his phrase to the term, without saying the term. At most 20 words.
        - "hint": ONE narrower question for when his first try is wrong, also without the term. At most 20 words.
        "breaks": ONE question asking where his familiar case stops matching the book's idea, without the answer. It \
        comes after he has named the terms, so it may use them. Ask about one thing only. \
        At most 25 words.
        Never put a term in a question or hint. Never praise. Plain text, no markdown.
        """

    /// The bridge from his familiar case to the book's terms, or nil when the model can't be used or nothing in the
    /// reply passes the checks.
    func bridge(concept: String, question: String, passage: String, reply: String, world: String?) async -> Turn? {
        let text = """
            World: \(world ?? "everyday life")
            Concept: \(concept)
            The familiar question he answered: \(question)

            Passage from the book:
            \(passage)

            HIS REPLY:
            \(reply)
            """
        for _ in 0..<2 {
            guard let data = try? await fill(Self.bridgeForm, tier: .live, system: Self.bridgeRules, text: text) else { return nil }
            if let b = Grounding.bridge(data, reply: reply, passage: passage) {
                return Turn(move: .bridge, say: reply, glosses: b.glosses, breaks: b.breaks)
            }
        }
        return nil
    }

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
        He does the thinking: each move gives only what that move allows, and never the idea itself unless the move is \
        "explain" or "name". A fact you set before him is evidence to reason from, never the answer: before "explain" \
        or "name", say nothing the passage gives as the answer to the question he was asked, and nothing it says is \
        really so in place of his claim. That holds in every form, not only a statement: a supposition inside your \
        question ("what if he did it less often?"), a case whose setup says what is done or wanted ("so you cut it \
        back"), or a fact you ask him to explain hands him the answer just as surely, and leaves him only to agree. \
        Before you write a fact or a case, check it against the question he was asked: if it answers that question \
        or picks which way the answer goes, leave it out.
        - "narrower": ask ONE shorter, narrower question aimed at the single thing his writing lacks, so he can \
        reason his way to it. Build on his own words: ask what happens, how or why about something he said, never \
        about a change or a direction you propose, since proposing it is the step he lacks. Do not put the book's \
        term or a hint in the question. Never narrow it to a choice with one sensible option (the opposite, more or \
        less, this or that). Ask about one thing only: never join two asks with "and".
        - "simpler": ask ONE question that sets the same idea in the WORLD given, everyday and concrete, so he can \
        reason it out there first. Give the situation and what pushes or changes it, then ask what happens or what he \
        does; leave out what he does, wants or ends up with, because in that world that is the idea. Do not mention \
        the book's subject or its terms.
        - "counter": his answer holds a claim the passage contradicts, given as WHAT HE HOLDS. Ask ONE question \
        that has him test that claim himself. Quote his claim briefly in his own words, then set against it one fact \
        his claim doesn't predict: something the passage shows happening, or a consequence of his claim he can check \
        from everyday life. That fact is evidence, never the answer: if his claim names the wrong thing, it must not \
        name the right one. When what the passage shows happening is itself the answer, as when the question asks \
        what something does, set a consequence of his claim instead. Ask how his claim explains it. Do not say his \
        claim is wrong, do not give the reason or the book's term, and do not ask about anything else.
        - "explain": he has stopped making progress, so now the book's idea, plainly, in two or three sentences, as \
        the book means it, for this question only. Begin from what he wrote: in one clause, where his reasoning parts \
        from the book (if he holds WHAT HE HOLDS, name that claim and what the passage shows instead), then the idea, \
        with the reason the passage gives for it where it gives one. If THE CASE HE JUST ANSWERED is given, begin \
        instead from his answer to that case: in one clause, what his answer there amounts to in the book's \
        situation, then the idea. Put in "quote" the words from the PASSAGE that state it, copied exactly.
        - "name": what he wrote already shows he understands the idea; only the book's word for it is missing. In one \
        or two sentences, tie his own words to the book's term: what he described is what the book calls that term, \
        and what the book means by it. Use his words. If his last reply asks you something, voices a doubt or floats \
        another possibility ("or is it…"), settle it first, in one sentence, speaking to him, from his own words or \
        the passage and nothing else: when his own words already answer it, point to them and show how they do; when \
        the passage does, say what it says; when neither does, say the passage doesn't settle it. Ask nothing, and \
        do not quiz him on the term. Put in "quote" the words from the \
        PASSAGE that name it, copied exactly. Saying plainly that his idea is the book's is not praise. At most 60 words.
        - "answer": his last reply asks YOU something. If he asks what your question or a word in it means, answer \
        that plainly. If he asks about the idea itself, give him evidence, not the conclusion: the one thing the \
        PASSAGE shows or says that bears on his question, stated as a fact, so he can reason the answer out himself; \
        if the passage doesn't touch his question, say so in a few words. Never hand him the idea the QUESTION HE WAS \
        ASKED is after. One or two sentences. Then ask ONE short question that carries him on toward the idea from \
        your answer, in his words rather than the book's terms: what happens, how or why in the passage's \
        situation, not in his example; if WHAT HE HOLDS is given, the question tests that claim, as a counter does. \
        It must not ask anything your answer just told him. The question is the last sentence and the only one with \
        a question mark. Put in "quote" the words from the PASSAGE your answer rests on, copied exactly. Never call \
        it a good question.
        - "pushback": his answer may be right, but never say whether. Give ONE point he must weigh to keep it: a \
        plausible alternative, a case that seems to cut the other way, or a reason someone might doubt it, built on \
        his own words. One short sentence, a statement or a single question. Do not start with "Are you sure", do \
        not hint which way is right, and do not use the words correct, right, wrong or good.
        Every question asks one thing: never join two asks with "and", not even "and why?".
        Never repeat a correction you already made: a later counter or answer sets a different fact against his \
        claim than any earlier one.
        Keep it short: a narrower question at most 30 words in all, a counter at most 40, a simpler case at most 35, counting any lead-in.
        The book leads: everything you say must agree with the passage. Ask only about the subject the PASSAGE \
        covers; never go beyond it into other subjects. He hasn't the passage in front of him: never ask him what it \
        says. Never ask him to name a term or a label: ask about the idea, and the book gives the word. Never ask \
        again what one of the QUESTIONS ALREADY ASKED asked, in any wording. "say" is plain text, no markdown.
        """

    /// The tutor's next move on one concept, or nil when the model can't be used or its reply fails the checks.
    /// `familiar` is the case in a world he knows that his latest reply answers, if it does.
    func tutor(_ move: Move, concept: String, question: String, passage: String, said: [String], missing: String,
               world: String?, asked: [String] = [], wrong: String = "", idea: String = "", familiar: String = "") async -> Turn? {
        let text = Self.tutorText(move, concept: concept, question: question, passage: passage, said: said,
                                  missing: missing, world: world, asked: asked, wrong: wrong, familiar: familiar)
        // A reply that fails the checks gets one more try: the model words a question differently each time.
        for _ in 0..<2 {
            guard let data = try? await fill(Self.turnForm, tier: .live, system: Self.tutorRules, text: text) else { return nil }
            if let t = Grounding.turn(data, move: move, passage: passage, world: world, asked: asked, idea: idea) { return t }
        }
        return nil
    }

    nonisolated static func tutorText(_ move: Move, concept: String, question: String, passage: String, said: [String],
                                      missing: String, world: String?, asked: [String], wrong: String = "",
                                      familiar: String = "") -> String {
        """
            Move: \(move.rawValue)\(world.map { "\nWorld: \($0)" } ?? "")
            Concept: \(concept)
            The question he was asked: \(question)

            Passage from the book:
            \(passage)

            What he has written so far, oldest first:
            \(said.filter { !$0.isEmpty }.map { "- \($0)" }.joined(separator: "\n"))

            What his writing most lacks: \(missing.isEmpty ? "the idea itself" : missing)\(wrong.isEmpty ? "" : "\nWHAT HE HOLDS that the passage contradicts: \(wrong)")\(familiar.isEmpty ? "" : "\nTHE CASE HE JUST ANSWERED, in a world he knows: \(familiar)")\(asked.isEmpty ? "" : "\n\nQUESTIONS ALREADY ASKED:\n" + asked.map { "- \($0)" }.joined(separator: "\n"))
            """
    }
}

nonisolated extension Grounding {
    /// A new case, kept only when it is one question about one thing that neither names the idea nor borrows the
    /// book's words, and isn't one he has had before. Seeing which idea applies is his part, so a case set among
    /// other ideas names none of them either. A what-if tells what happened, so it may run longer, and it has to ask
    /// whether that would still happen with something changed.
    static func newCase(_ data: Data, concept: String, passage: String, before: [String], among: [String] = [],
                        whatIf: Bool = false) -> String? {
        struct Filled: Decodable { let say: String }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        let say = f.say.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard asks(say, most: whatIf ? 60 : 45, naming: [concept] + among, from: [passage]),
              !whatIf || (say.firstMatch(of: /(?i)\bwould\b/) != nil && say.firstMatch(of: /(?i)\b(if|had|without|instead)\b/) != nil),
              !before.contains(say)
        else { return nil }
        return say
    }

    /// An opening question, kept only when it is one question that stands without the passage and doesn't hand it over.
    static func opening(_ data: Data, passage: String, before: [String] = []) -> String? {
        struct Filled: Decodable { let question: String }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        let q = squash(f.question)
        // "Which, and why?" asks one thing and its reason. And a highlight's question needs the highlight's own terms, so
        // only a longer run of its words than a concept's question may have is handing it over.
        let one = q.replacing(/(?i),? and why\b[^?]*\?$/, with: "?")
        guard one.hasSuffix("?"), one.filter({ $0 == "?" }).count == 1, (6...45).contains(q.split(separator: " ").count),
              one.firstMatch(of: /(?i)\band (what|how|which|where|who|when|does|do|is|are)\b/) == nil,
              !echoes(q, passage, run: 7), !before.contains(q),
              q.firstMatch(of: /(?i)\b(the|this) (passage|book|author|text|figure|highlight)\b|\bfigure \d/) == nil else { return nil }
        return q
    }

    /// The two ideas a chapter's connecting case took, by their numbers in `ideas`, and the case: held to a new case's
    /// checks against both, so it names neither and borrows neither's words.
    static func connect(_ data: Data, ideas: [Card]) -> Connection? {
        struct Filled: Decodable { let first: Int; let second: Int; let say: String }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data), f.first != f.second,
              ideas.indices.contains(f.first - 1), ideas.indices.contains(f.second - 1) else { return nil }
        let pair = [ideas[f.first - 1], ideas[f.second - 1]]
        let say = f.say.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard asks(say, most: 45, naming: pair.compactMap(\.concept), from: pair.map(\.answer)) else { return nil }
        return Connection(ideas: pair, question: say)
    }

    /// A case's question: one question of 10 to `most` words asking one thing, that names none of the ideas and
    /// repeats no run of the book's words.
    static func asks(_ say: String, most: Int, naming names: [String], from passages: [String]) -> Bool {
        say.hasSuffix("?") && say.filter({ $0 == "?" }).count == 1 && (10...most).contains(say.split(separator: " ").count)
            && say.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) == nil
            && !names.contains(where: { Gloss.has(say, $0) || Gloss.has(say, $0 + "s") })
            && !passages.contains(where: { echoes(say, $0) })
    }
}

/// Two of a chapter's ideas, and a case the book doesn't give that takes both.
nonisolated struct Connection: Sendable, Equatable {
    let ideas: [Card]
    let question: String
}

extension Gateway {
    /// Transfer, the top rung: the idea at work somewhere the book never goes. From the socratic-tutor skill's
    /// \u{201C}apply it to a new case\u{201D} check, and Barnett and Ceci's near-to-far transfer.
    nonisolated static let caseRules = """
        One learner already explains an idea from his book in the book's terms. Write ONE transfer question: a \
        concrete situation the book does not describe, set in the WORLD given, where this idea is what explains what \
        happens, ending with one question asking what happens or why. Seeing which idea applies is his part: never \
        name the idea or the book's term for it, never quote or paraphrase the passage, never reuse the book's own \
        examples. At most 40 words in all. Ask one thing: never join two asks with "and". Never praise. \
        "say" is the situation and question, plain text. "quote" is empty.
        """

    /// Interleaving (Rohrer and Taylor): once he has had a case of an idea on its own, the next is set among the
    /// ideas near it that he also has, so the case no longer says which idea it is about. Telling them apart is the
    /// part blocked practice never asks for.
    nonisolated static let mixedRules = """
        He has also learned the OTHER IDEAS listed, from the same book. Set the situation among them: one where a \
        learner who mixes them up could reach for one of them, but where THIS idea, and none of them, is what \
        explains what happens. Never name any of them either.
        """

    /// The rung above transfer: the socratic-tutor skill's \u{201C}can teach it / handle edge cases\u{201D}, asked as the
    /// top of Pearl's ladder of causation, imagining. Whether the outcome would still happen had one thing been
    /// different takes knowing what the idea depends on and what it doesn't, which is what teaching it needs.
    nonisolated static func whatIfRules(_ change: WhatIf) -> String {
        let which = switch change {
        case .undoes: "Change something this idea depends on, so that what happened would not have happened."
        case .keeps: "Change something a learner who half understands this idea would expect to change what happened, but that this idea says doesn't, so that it would still have happened."
        }
        return """
            He already applies this idea to new cases, so make it a WHAT-IF: tell the situation and what happened in \
            it, which this idea explains, then end instead with one question asking whether that would still have \
            happened had ONE thing in the situation been different. \(which) Word it so nothing hints which way it \
            goes. Ask only whether; the why is his to give. It may run to 50 words.
            """
    }

    /// When he asks to go over a chapter: what he was unsure of while reading is what the case should settle.
    nonisolated static let hisRules = """
        HIS OWN WORDS are what he asked, said and noted while reading. When one bears on this idea and shows a doubt or \
        a mistake, choose the situation so that answering it puts that very point to work. Never mention that he \
        asked, and never settle it for him. When none bears on this idea, leave them out. When the idea is about how \
        much or how fast, small round numbers he can work out in his head are welcome.
        """

    /// A new case put as a claim to find fault with: telling why a plausible claim fails takes the idea, where agreeing
    /// with a right one doesn't.
    nonisolated static let flawRules = """
        Put this one as FIND THE FLAW: in the situation, someone sensible (a friend, a teammate) claims or decides \
        something that sounds right but that this idea shows is mistaken. End with one question asking what they are \
        missing, or what will go wrong for them. Never say or hint what the mistake is.
        """

    /// Which way a what-if's change goes, set by code: left to choose, the model changes what the idea depends on every
    /// time, so the answer is always no and the edge of the idea, what doesn't matter, is never asked.
    nonisolated enum WhatIf: Sendable { case undoes, keeps }

    /// A case the book doesn't give, or nil when the model can't be used or its reply fails the checks. `among` are
    /// the other ideas it is set among, for a mixed case; `whatIf` asks whether what happened would still happen had
    /// one thing been different.
    func newCase(concept: String, passage: String, world: String, before: [String], among: [String] = [],
                 whatIf: WhatIf? = nil, flaw: Bool = false, his: String = "") async -> String? {
        let had = before.isEmpty ? "" : "\n\nCases he has had already; write a different one:\n" + before.map { "- \($0)" }.joined(separator: "\n")
        let others = among.isEmpty ? "" : "\n\nOTHER IDEAS he has learned:\n" + among.map { "- \($0)" }.joined(separator: "\n")
        let text = """
            World: \(world)
            Concept: \(concept)

            Passage from the book:
            \(passage)\(others)\(had)\(his.isEmpty ? "" : "\n\nHIS OWN WORDS while reading the chapter:\n" + his)
            """
        let rules = Self.caseRules + (among.isEmpty ? "" : "\n" + Self.mixedRules) + (whatIf.map { "\n" + Self.whatIfRules($0) } ?? "")
            + (flaw ? "\n" + Self.flawRules : "")
            + (his.isEmpty ? "" : "\n" + Self.hisRules)
        for _ in 0..<2 {
            guard let data = try? await fill(Self.turnForm, tier: .live, system: rules, text: text) else { return nil }
            if let q = Grounding.newCase(data, concept: concept, passage: passage, before: before, among: among,
                                         whatIf: whatIf != nil) {
                return q
            }
        }
        return nil
    }

    nonisolated static let openingForm = Form(name: "opening_question", description: "The question that opens practice on a passage.",
                                              schema: Data("""
        {"type": "object", "required": ["point", "question"], "additionalProperties": false,
         "properties": {
           "point": {"type": "string", "description": "The one point in the PASSAGE the question goes for, and the words of it that answer the question."},
           "question": {"type": "string", "description": "One open question, asked with the PASSAGE out of sight."}}}
        """.utf8))

    /// The socratic-tutor skill's first question on something he marked himself. Like a concept's, it is cold: he
    /// can't see the passage, so it has to carry what he needs to start.
    nonisolated static let openingRules = """
        A learner marked a PASSAGE in the book he is studying. Write the ONE question that opens a Socratic session on \
        it. He can't see the PASSAGE when he reads your question, so the question must stand on its own.
        First pick the one point in the PASSAGE most worth thinking about: a cause, a trade-off, a difference between \
        two things it sets apart. From a list, take what separates its items: a situation where a learner who blurs \
        them would reach for the wrong one.
        - Ask for reasoning, not recall: what would happen, what would go wrong, which of two things a small concrete \
        situation calls for and why. Never ask for a definition, a list, a name, or what the author says.
        - The PASSAGE alone must be enough to judge his answer. If it only states a fact, ask what follows from it or \
        what it rules out. Never ask about anything it doesn't settle.
        - Don't give the answer or hint at it, and don't copy a run of the PASSAGE's words. You may use its terms \
        when the question needs them.
        - WHY HE MARKED IT says what he made of it. HIS OWN WORDS are what he asked, said and noted there: when they \
        show a doubt or a mistake, choose the question so that answering it puts that very point to work. Never \
        mention that he marked, asked or said anything, and never settle it for him.
        - Never mention the passage, the book, the author, a figure or a highlight.
        One question about one thing, in plain words, at most 35 words including any situation, ending with a question \
        mark. Never join two asks with "and", except a closing "and why?".
        """

    /// The kinds of opening question, set by code so they vary: left to choose, a model settles on one.
    nonisolated enum Opening: Sendable, CaseIterable {
        case flaw, predict, change

        /// His first on a card finds a flaw or predicts, shared out by the card; the second changes one thing in the
        /// first's situation; the third is the kind he hasn't had.
        static func next(_ card: String, had: Int) -> Opening {
            let first: Opening = card.utf8.reduce(0) { $0 &+ Int($1) }.isMultiple(of: 2) ? .flaw : .predict
            return [first, .change, first == .flaw ? .predict : .flaw][had % 3]
        }

        var rules: String {
            switch self {
            case .flaw: """
                Put it as FIND THE FLAW: someone sensible (a friend, a teammate) says or decides something, in a \
                small concrete situation, that sounds right but that the PASSAGE shows is mistaken. End by asking what \
                they are missing. Never say or hint what the mistake is.
                """
            case .predict: """
                Put it as PREDICT, THEN WHY: a small concrete situation in which one thing is done or changes, then \
                ask what happens to one other thing, ending with "and why?". Nothing in it hints which way it goes.
                """
            case .change: """
                Put it as CHANGE ONE THING: take the situation of the last question he has had, retell it in a few \
                words so it stands on its own (days have passed: never "the same" or "but now"), change exactly ONE thing in it that matters to the point, and ask what \
                that does. The answer must differ from the last question's.
                """
            }
        }
    }

    /// The question a card without one of its own opens on, or nil when the model can't be used or its reply fails the
    /// checks. `before` are the questions he has had on it already.
    func opening(_ card: Card, before: [String] = []) async -> String? {
        let why = switch card.source {
        case .highlight(.question): "He wasn't sure about it."
        case .highlight(.example): "He took it as an example of an idea. Go for the idea it shows."
        case .highlight(.disagree): "He disagrees with it. Go for what would have to be so for it to hold, or to fail."
        case .highlight(.key), .box, .concept: "It is a key idea."
        }
        let text = """
            WHY HE MARKED IT: \(why)

            PASSAGE:
            \(card.passage.prefix(6_000))\(card.his.isEmpty ? "" : "\n\nHIS OWN WORDS, oldest first:\n" + card.his)\(before.isEmpty ? "" : "\n\nQUESTIONS HE HAS HAD already; write a different one:\n" + before.map { "- \($0)" }.joined(separator: "\n"))
            """
        // Not every passage takes every kind, so the second try is free of it.
        for kind in [Opening.next(card.id, had: before.count), nil] {
            let rules = Self.openingRules + (kind.map { "\n" + $0.rules } ?? "")
            // Left to think as long as it likes, Sonnet took twice as long for questions no better.
            guard let data = try? await fill(Self.openingForm, tier: .live, system: rules, text: text, effort: "medium") else { return nil }
            if let q = Grounding.opening(data, passage: card.passage, before: before) { return q }
        }
        return nil
    }

    nonisolated static let connectForm = Form(name: "connecting_case", description: "Two ideas and a case that takes both.",
                                              schema: Data("""
        {"type": "object", "required": ["first", "second", "say"], "additionalProperties": false,
         "properties": {
           "first": {"type": "integer", "description": "The number of one of the two ideas."},
           "second": {"type": "integer", "description": "The number of the other."},
           "say": {"type": "string", "description": "The situation and the question, plain text."}}}
        """.utf8))

    /// The socratic-tutor skill's final mixed check ends on one integrative problem. Retrieving single facts didn't
    /// help on higher-order questions in Agarwal (2019); practising higher-order questions did.
    nonisolated static let connectRules = """
        A learner has just read to the end of a chapter. From its numbered IDEAS, pick the two that do the most \
        together: one drives, limits, feeds or trades off against the other, so that a situation with both at work \
        can be explained only with both. Prefer two from different sections. Write ONE question: a concrete \
        situation the book does not describe, in everyday terms, where both ideas are at work, ending with one \
        question asking what happens or why. Never name either idea or the book's terms for them, and never quote \
        or paraphrase the IDEAS. At most 40 words in all. Ask one thing: never join two asks with "and".
        """

    /// A case at a chapter's end that takes two of the ideas he read in it, or nil when the model can't be used or
    /// its reply fails the checks.
    func connect(_ ideas: [Card], chapter: String) async -> Connection? {
        guard ideas.count >= 2 else { return nil }
        let list = ideas.enumerated().map { i, c in "\(i + 1). \(c.concept.map { "\($0): " } ?? "")\(c.answer) (\(c.section))" }
        let text = "Chapter: \(chapter)\n\nIDEAS, each in the book's words, with its section:\n" + list.joined(separator: "\n")
        for _ in 0..<2 {
            guard let data = try? await fill(Self.connectForm, tier: .live, system: Self.connectRules, text: text) else { return nil }
            if let c = Grounding.connect(data, ideas: ideas) { return c }
        }
        return nil
    }
}
