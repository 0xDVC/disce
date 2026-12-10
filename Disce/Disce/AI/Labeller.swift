import Foundation

/// What an answer showed about a concept, against the book's passage: the evidence a rung moves on.
nonisolated enum Showed: String, Codable, Sendable, CaseIterable {
    /// The idea isn't there.
    case missing
    /// The idea, in his own words.
    case idea
    /// The idea in the book's own terms, used correctly.
    case terms
}

extension Showed {
    /// The rating this label suggests. He confirms it or picks another; his choice is what's recorded.
    var rating: Rating {
        switch self { case .missing: .missed; case .idea: .partly; case .terms: .gotIt }
    }
}

/// The model's reading of one answer, after code has checked it.
nonisolated struct Verdict: Codable, Sendable, Equatable {
    let showed: Showed
    /// The words in the passage the label rests on, copied exactly.
    let quote: String
    /// What the answer left out, in a few words; empty when nothing is.
    let missing: String
}

/// How an answer was graded, so it's always visible what left the Mac.
nonisolated enum Graded: Sendable, Equatable {
    case model(Verdict, model: String, retention: String)
    /// The model couldn't be used or its reply failed the checks, so he rates himself. The reason is for the log.
    case selfRate(String)
}

/// The checks every model reply passes before Disce believes it. No model judges another model.
nonisolated enum Grounding {
    /// A quote must be at least this many words, so a stray \u{201C}the\u{201D} can't pass as evidence.
    static let fewestWords = 3

    /// The book's typography and the model's differ (curly quotes, dashes, line breaks), not its words.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""),
                       ("\u{2013}", "-"), ("\u{2014}", "-"), ("\u{00AD}", ""), ("\u{00A0}", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether `quote` really is in `passage`, word for word.
    static func quoted(_ quote: String, in passage: String) -> Bool {
        let q = normalize(quote).trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,;: "))
        return q.split(separator: " ").count >= fewestWords && normalize(passage).contains(q)
    }

    /// The model's filled-in form, accepted only when it decodes into the fixed form and its quote is in the passage.
    static func label(_ data: Data, passage: String) -> Verdict? {
        guard let l = try? JSONDecoder().decode(Verdict.self, from: data), quoted(l.quote, in: passage) else { return nil }
        return l
    }
}

extension Gateway {
    nonisolated static let labelForm = Form(name: "label_answer", description: "Record what the learner's answer showed.",
                                            schema: Data("""
        {"type": "object", "required": ["showed", "quote", "missing"], "additionalProperties": false,
         "properties": {
           "showed": {"type": "string", "enum": ["missing", "idea", "terms"]},
           "quote": {"type": "string", "description": "Words copied exactly from the PASSAGE, never from the answer."},
           "missing": {"type": "string", "description": "What the answer left out, in a few words. Empty if nothing."}}}
        """.utf8))

    /// The rules come from the socratic-tutor skill: label only what he wrote, never more, and never praise.
    nonisolated static let labelRules = """
        You read one learner's answer against one passage from the book he is studying, and record what the answer \
        shows about the concept. You do not teach, hint or praise.
        - "missing": the answer does not contain the idea.
        - "idea": it contains the idea in his own words, without the book's terms, or with them used loosely. The idea \
        means its point as the passage gives it, including why or how where the passage says, and nothing in the answer \
        contradicts the passage. A vague gist that leaves out the why, or any claim the passage contradicts (the wrong \
        thing named, the wrong direction, a wrong consequence), is "missing", however much else is right.
        - "terms": it uses the book's own terms for this idea, correctly.
        When a NEW CASE is given, he was asked to apply the idea to a situation the book doesn't describe: read \
        whether he applied it to that case rightly. "terms" only if he did, using the book's terms for it correctly.
        Count only what he wrote. A related word is not the term, and a term named without its meaning is not "terms".
        "quote" is copied exactly from the PASSAGE, never from his answer: the passage's words that state the idea \
        your label is about. "missing" names the one part of the idea, as the PASSAGE states it, that the answer most lacks, in at most six \
        plain words, or is empty. When the answer contradicts the passage, "missing" names that mistake instead. A missing name for an idea he has explained is not missing: that is "idea".
        """

    /// Reads one answer against its passage. Any refusal, failure or unchecked reply becomes self-rating.
    func label(_ answer: String, concept: String, passage: String, asked: String? = nil) async -> Graded {
        let text = """
            Concept: \(concept)\(asked.map { "\nNEW CASE he was asked: \($0)" } ?? "")

            Passage from the book:
            \(passage)

            The learner's answer, written without the book in front of him:
            \(answer)
            """
        do {
            let data = try await fill(Self.labelForm, tier: .live, system: Self.labelRules, text: text)
            guard let l = Grounding.label(data, passage: passage) else { return .selfRate("reply failed the checks") }
            return .model(l, model: Tier.live.model, retention: config.retention)
        } catch {
            return .selfRate("\(error)")
        }
    }
}
