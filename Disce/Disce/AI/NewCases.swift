import Foundation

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
