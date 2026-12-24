import Foundation

/// What an answer showed about a concept, against the book's passage: the evidence a rung moves on.
nonisolated enum Showed: String, Codable, Sendable, CaseIterable {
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
    /// What he claimed that the passage contradicts, in his own words; nil or empty when nothing is.
    var wrong: String? = nil
    /// Whether his latest reply got him closer to the idea than what he wrote before it. Nil for a first answer.
    var closer: Bool? = nil
    /// The grader's reason, in a sentence. Asked for because it labels more carefully when it gives one; logged so a
    /// wrong step can be traced to the reading that caused it.
    var why: String? = nil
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

    /// Whether `quote` really is in `passage`, word for word. Spaces don't count, as in `locate`: a PDF's text can run
    /// words together (\u{201C}theright\u{201D}) that the model, copying the sentence, rightly writes apart.
    static func quoted(_ quote: String, in passage: String) -> Bool {
        let q = normalize(quote).trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,;: "))
        return q.split(separator: " ").count >= fewestWords && normalize(passage).contains(q) || locate(quote, in: passage) != nil
    }

    /// The model's filled-in form, accepted only when it decodes into the fixed form and its quote is in the passage.
    static func label(_ data: Data, passage: String) -> Verdict? {
        guard var l = try? JSONDecoder().decode(Verdict.self, from: data), quoted(l.quote, in: passage) else { return nil }
        // Only an answer short of the idea can hold a wrong one: \u{201C}idea\u{201D} means nothing contradicts the passage.
        if l.showed != .missing || (l.wrong ?? "").trimmingCharacters(in: .whitespaces).isEmpty { l.wrong = nil }
        return l
    }
}

extension Gateway {
    nonisolated static let labelForm = Form(name: "label_answer", description: "Record what the learner's answer showed.",
                                            schema: Data("""
        {"type": "object", "required": ["why", "showed", "quote", "missing", "wrong", "closer"], "additionalProperties": false,
         "properties": {
           "why": {"type": "string", "description": "One sentence: what his writing shows against the passage."},
           "showed": {"type": "string", "enum": ["missing", "idea", "terms"]},
           "quote": {"type": "string", "description": "Words copied exactly from the PASSAGE, never from the answer."},
           "missing": {"type": "string", "description": "What the answer left out, in a few words. Empty if nothing."},
           "wrong": {"type": "string", "description": "A claim in his LATEST REPLY (his answer, if nothing is earlier) the passage contradicts, in his words. Empty if none."},
           "closer": {"type": "boolean", "description": "Whether his LATEST REPLY got him closer to the idea than what he wrote before it."}}}
        """.utf8))

    /// The rules come from the socratic-tutor skill: label only what he wrote, never more, and never praise.
    nonisolated static let labelRules = """
        You read one learner's answer against one passage from the book he is studying, and record what the answer \
        shows about the concept. You do not teach, hint or praise.
        - "missing": the answer does not contain the idea.
        - "idea": it contains the idea in his own words, without the book's terms, or with them used loosely. The idea \
        means its point as the passage gives it, including why or how where the passage says, and it answers the \
        QUESTION he was asked: explaining the cause without the answer the passage gives to that question is not the \
        idea yet. What the QUESTION itself states he need not say again: to "why does X help?" the reason is the \
        answer, and that X helps is given. Nothing in the answer contradicts the passage's point. A vague gist that \
        leaves out the why, or any claim the passage contradicts (the wrong thing named, the wrong direction, a wrong \
        consequence), is "missing", however much else is right.
        - "terms": it uses the book's own terms for this idea, correctly.
        When a NEW CASE is given, he was asked to apply the idea to a situation the book doesn't describe, and the \
        label is about that case: "idea" if he applied the idea to it rightly in his own words, saying what happens \
        there or what to do and why, in the case's own terms (he need not tie it to the book or name the book's \
        idea), "terms" if he did using the book's terms for it correctly. Restating the idea without applying it to \
        the case, or applying it wrongly, is "missing". A NEW CASE that asks whether something would still have \
        happened had one thing been different is applied rightly only by saying whether it would AND why, through \
        this idea: a right yes or no without the why, or with a why this idea doesn't give, is "missing". When OTHER \
        IDEAS are listed, the case was set among them and \
        seeing which idea is at work is part of the answer: explaining the case with one of them instead is \
        "missing", and "wrong" names the idea he reached for.
        Count only what he wrote. A related word is not the term, and a term named without its meaning is not "terms".
        "quote" is copied exactly from the PASSAGE, never from his answer: the passage's words that state the idea \
        your label is about. "missing" names the one part of the idea, as the PASSAGE states it, that the answer \
        most lacks, in at most six plain words, or is empty. A missing name for an idea he has explained is not \
        missing: that is "idea". "wrong" is the one claim he holds that contradicts the passage's point about \
        this idea, in a few of his own words (the wrong thing named, the wrong direction, a wrong cause or \
        consequence), or is empty. Leaving something out is "missing", never "wrong", and so is a claim that is \
        true as far as it goes but vague (it keeps things steady, it helps you remember). A side detail the passage \
        doesn't settle (how fast, how far off before it acts, how exactly, an example of his own) is not "wrong" and \
        doesn't stop an answer being "idea", even when he floats it as a question.
        The label is for all he has written, read together as one answer: a right piece he gave earlier and hasn't \
        taken back counts as much as one in his latest reply. "wrong" and "closer" are about his LATEST REPLY alone. \
        "wrong" is a claim he makes there, never one only in what he wrote earlier, which he may have dropped since. \
        "closer" is true if his latest reply adds a right piece of the idea he hadn't given before, or drops or \
        corrects a wrong claim; false if it only repeats, guesses without reasoning, asks, or wanders. False when \
        there is nothing earlier.
        """

    /// For a chapter's connecting case, which takes two ideas at once.
    nonisolated static let pairRules = """
        The NEW CASE takes TWO ideas, both in the passage: it is applied rightly only when the answer uses both and \
        says how one bears on the other there. An answer that uses only one of them is "missing", and "missing" \
        names the other.
        """

    /// Reads one answer against its passage. Any refusal, failure or unchecked reply becomes self-rating.
    /// `earlier` is what he wrote before `answer`, his latest reply, in the same exchange. `pair` is a chapter's
    /// connecting case: `passage` holds both ideas.
    func label(_ answer: String, earlier: String = "", concept: String, passage: String, asked: String? = nil,
               question: String? = nil, among: [String] = [], pair: Bool = false) async -> Graded {
        let others = among.isEmpty ? "" : "\nOTHER IDEAS the case was set among: " + among.joined(separator: "; ")
        let text = """
            Concept: \(concept)\(question.map { "\nQUESTION he was asked: \($0)" } ?? "")\(asked.map { "\nNEW CASE he was asked: \($0)" } ?? "")\(others)

            Passage from the book:
            \(passage)

            \(earlier.isEmpty ? "The learner's answer, written without the book in front of him:" : "What he wrote earlier, without the book in front of him:\n\(earlier)\n\nHis LATEST REPLY:")
            \(answer)
            """
        // A reply that fails the checks, or a malformed one, gets one more try before he rates himself.
        var failed = "reply failed the checks"
        for _ in 0..<2 {
            do {
                let data = try await fill(Self.labelForm, tier: .live, system: Self.labelRules + (pair ? "\n" + Self.pairRules : ""),
                                          text: text)
                if var l = Grounding.label(data, passage: passage) {
                    // A first answer has nothing to be closer than.
                    if earlier.isEmpty { l.closer = nil }
                    return .model(l, model: config.quick, retention: config.retention)
                }
                failed = "reply failed the checks"
            } catch Gateway.Refusal.badReply {
                failed = "\(Gateway.Refusal.badReply)"
            } catch {
                return .selfRate("\(error)")
            }
        }
        return .selfRate(failed)
    }
}
