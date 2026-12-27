import BookKit
import Foundation

nonisolated extension Grounding {
    /// The model's move, kept only when it is what the move should be: a single open question that doesn't hand over
    /// the book's words, or an explanation resting on a quote that really is in the passage.
    /// `idea` is the passage's words for the idea, as the grader found them: a question may set the scene in the
    /// book's words, but not repeat the ones that give the answer.
    static func turn(_ data: Data, move: Move, passage: String, world: String?, asked: [String] = [], idea: String = "") -> Turn? {
        struct Filled: Decodable { let say: String; let quote: String }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        let say = squash(f.say)
        let length = words(say)
        let answer = idea.isEmpty ? passage : idea
        switch move {
        case .narrower, .simpler, .counter:
            // One question, about one thing: \u{201C}what passes, and what does it do?\u{201D} is two. Room for a
            // lead-in that quotes his own words back to him.
            guard isOneQuestion(say), (4...(move == .narrower ? 40 : 50)).contains(length),
                  !joinsAsks(say),
                  // A counter states what the passage shows happening, so it may share a few of the idea's words.
                  !echoes(say, answer, run: move == .counter ? 6 : 4), !repeats(say, asked), !recalls(say) else { return nil }
            return Turn(move: move, say: say, world: move == .simpler ? world : nil)
        case .settle:
            // One short question on what he floated, with no verdict on it. His own words quoted back may keep his
            // question mark: it isn't a second question.
            guard isOneQuestion(say.replacing(/"[^"]*"|\u{201C}[^\u{201D}]*\u{201D}/) { $0.output.replacing("?", with: "") }),
                  (4...35).contains(length), !joinsAsks(say),
                  say.firstMatch(of: /(?i)\b(correct|right|wrong|exactly|close)\b/) == nil,
                  !echoes(say, answer, run: 4), !repeats(say, asked), !recalls(say) else { return nil }
            return Turn(move: move, say: say)
        case .explain:
            guard (4...80).contains(length), quoted(f.quote, in: passage) else { return nil }
            return Turn(move: move, say: say, quote: f.quote)
        case .name:
            // A statement, never another question, resting on the passage's words for the idea.
            guard (4...80).contains(length), !say.contains("?"), quoted(f.quote, in: passage) else { return nil }
            return Turn(move: move, say: say, quote: f.quote)
        case .pushback:
            // Code says \u{201C}Are you sure?\u{201D}; the model gives the one point to weigh, as a statement or one question.
            let body = say.replacingOccurrences(of: #"^(?i)are you sure\?\s*"#, with: "", options: .regularExpression)
            // Room to quote his words back before the point, as a counter has: at 28, a third of the model's
            // pushbacks ran a few words over, and one card in nine lost its \u{201C}Are you sure?\u{201D}.
            guard (4...40).contains(words(body)), body.count(where: { $0 == "?" }) <= 1, !body.dropLast().contains("?"),
                  !joinsAsks(body),
                  body.firstMatch(of: /(?i)\b(correct|right|wrong|good|great|well done)\b/) == nil,
                  !echoes(body, passage) else { return nil }
            return Turn(move: move, say: "Are you sure? " + body)
        case .answer:
            // His question answered in a statement resting on the passage, then one question that carries on. The
            // question is `say`, so it is checked against the questions already asked like any other.
            guard isOneQuestion(say),
                  let cut = say.dropLast().lastIndex(where: { ".!".contains($0) }) else { return nil }
            let told = String(say[...cut]).trimmingCharacters(in: .whitespaces)
            let question = String(say[say.index(after: cut)...]).trimmingCharacters(in: .whitespaces)
            guard (3...45).contains(words(told)), (4...40).contains(words(question)),
                  told.firstMatch(of: /(?i)\b(good|great|nice) (question|thinking|point)\b|well done/) == nil,
                  !joinsAsks(question),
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
        guard isOneQuestion(q), (3...most).contains(words(q)) else { return nil }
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
            guard (1...12).contains(words(phrase)),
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
        return await twice(Self.bridgeForm, system: Self.bridgeRules, text: text) { data in
            Grounding.bridge(data, reply: reply, passage: passage).map { Turn(move: .bridge, say: reply, glosses: $0.glosses, breaks: $0.breaks) }
        }
    }

    nonisolated static let turnForm = Form(name: "tutor_move", description: "The tutor's next move.", schema: Data("""
        {"type": "object", "required": ["say", "quote"], "additionalProperties": false,
         "properties": {
           "say": {"type": "string", "description": "What the tutor says to the learner."},
           "quote": {"type": "string", "description": "For an explanation, words copied exactly from the PASSAGE it rests on. Otherwise empty."}}}
        """.utf8))

    /// The rules: one question at a time, a narrower question rather than the answer,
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
        - "settle": his last reply puts something forward without holding it: he hedges it ("I guess", "not sure"), \
        floats it as a question, or offers two possibilities ("or is it…"). Ask ONE short question that has him \
        settle it himself: why what he put forward would happen, or which of his own possibilities holds, asked \
        through what happens in the passage's situation. Quote a few of his words, without his question mark. Stay \
        with the book's case, set in your own words rather than the passage's: no new case, no other world. Ask one \
        thing: never add "and why". Do not say or hint whether he is right, add no fact or possibility of your own, \
        and do not use the book's term. At most 25 words.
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
        return await twice(Self.turnForm, system: Self.tutorRules, text: text) {
            Grounding.turn($0, move: move, passage: passage, world: world, asked: asked, idea: idea)
        }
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
            \(bullets(said.filter { !$0.isEmpty }))

            What his writing most lacks: \(missing.isEmpty ? "the idea itself" : missing)\(wrong.isEmpty ? "" : "\nWHAT HE HOLDS that the passage contradicts: \(wrong)")\(familiar.isEmpty ? "" : "\nTHE CASE HE JUST ANSWERED, in a world he knows: \(familiar)")\(asked.isEmpty ? "" : "\n\nQUESTIONS ALREADY ASKED:\n" + Self.bullets(asked))
            """
    }
}
