import Foundation

/// One thing to practise: a question about an idea, and the book's own words to check against after.
/// No card asks him to reproduce words. A model's concept comes with its cold question; an author's boxed principle or
/// his own highlight gets one from the tutor as it comes up. Without a model, it's shown whole with a fixed prompt.
nonisolated struct Card: Identifiable, Hashable, Sendable, Placed {
    /// A concept is an idea a model found in the book a chapter ahead, asked as a cold question.
    enum Source: Hashable, Sendable { case box, highlight(Meaning), concept }

    /// Stable across launches, and unique in the library: \u{201C}book/box:spine:offset\u{201D},
    /// \u{201C}book/concept:spine:offset\u{201D}, or the highlight's id. A place alone can be in two books.
    let id: String
    let book: String
    let source: Source
    /// Where it sits: \u{201C}Bathtubs 101 \u{00B7} page 17\u{201D}.
    let context: String
    /// What's shown: the question, or the whole idea to reason about.
    let cue: String
    let prompt: String
    /// The book's words, with the part to recall first when the book bolds one.
    let answer: String
    let lead: String?
    /// Neil's own note, shown under the book's words.
    let note: String?
    let spine: Int
    let offset: Int
    /// The idea's name, for a concept card: what his answer is read for.
    var concept: String? = nil
    /// A concept card about cause and effect: only these climb to what-ifs.
    var mechanism = true
    /// What he asked, said and noted about a highlight: its question goes for what he was unsure of.
    var his = ""
    /// The book's words Ask rested its answers to him on, beyond the highlight's own.
    var also: [String] = []

    /// All of the book this card's answer is read against, and shown with.
    var passage: String { ([answer] + also).joined(separator: "\n\n") }

    /// `context` in its two parts: \u{201C}Bathtubs 101\u{201D} and \u{201C}17\u{201D}.
    var section: String { context.components(separatedBy: " \u{00B7} page ").first ?? context }
    var page: String? {
        let parts = context.components(separatedBy: " \u{00B7} page ")
        return parts.count > 1 ? parts.last : nil
    }
}

/// Where something is in a book, in words: \u{201C}Bathtubs 101 \u{00B7} page 17\u{201D}.
nonisolated func placeName(_ section: String, page: String?) -> String {
    section + (page.map { " \u{00B7} page \($0)" } ?? "")
}

/// A boxed principle in a book's text, at its offset as the reader script counts it.
nonisolated struct BoxedIdea: Equatable, Sendable {
    let spine: Int
    let offset: Int
    let text: String
    let lead: String?
    let section: String
    let page: String?
}

nonisolated enum Deck {
    /// The cards in one book, in reading order.
    static func cards(book: String, boxes: [BoxedIdea], highlights: [Highlight], talks: [UUID: [AskTurn]] = [:],
                      chapter: (Highlight) -> String) -> [Card] {
        let fromBoxes = boxes.map { b in
            Card(id: "\(book)/box:\(b.spine):\(b.offset)", book: book, source: .box,
                 context: placeName(b.section, page: b.page),
                 cue: "\u{201C}\(b.text)\u{201D}", prompt: Self.why,
                 answer: b.text, lead: b.lead, note: nil, spine: b.spine, offset: b.offset)
        }
        // A figure with no caption has no words to ask about.
        let fromMarks = highlights.filter { !$0.wordless }.map { h in
            let words = h.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = h.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let cue = "\u{201C}\(Self.unquoted(words))\u{201D}"
            let prompt: String
            switch h.meaning {
            case .key: prompt = Self.why
            case .question: prompt = "You weren\u{2019}t sure about this. What does it mean?"
            case .example: prompt = "What is this an example of?"
            case .disagree: prompt = "Make the case against it, then the case for it."
            }
            var card = Card(id: h.id.uuidString, book: book, source: .highlight(h.meaning), context: chapter(h), cue: cue,
                            prompt: prompt, answer: words, lead: nil, note: note.isEmpty ? nil : note, spine: h.spine, offset: h.start)
            // The canned requests, such as Explain It, say nothing of what he was unsure of.
            let turns = (talks[h.id] ?? []).filter { !$0.failed }
            card.his = (turns.filter { [.question, .check].contains($0.depth) }.map { "\($0.depth == .check ? "Said" : "Asked"): \(squash($0.question).prefix(300))" }
                + (note.isEmpty ? [] : ["Noted: \(squash(note).prefix(300))"])).joined(separator: "\n")
            for q in turns.flatMap(\.cites).map(\.quote) where card.also.count < 3 && !Grounding.quoted(q, in: card.passage) { card.also.append(q) }
            return card
        }
        return (fromBoxes + fromMarks).inReadingOrder()
    }

    /// Cards nearest the reading place first: what he has just read, then further back, then what's still ahead.
    /// New cards are taken in this order, so a session follows his reading instead of starting from the preface.
    static func nearest(_ cards: [Card], to here: Position) -> [Card] {
        cards.sorted { a, b in
            func key(_ c: Card) -> (Int, Int, Int) {
                c.position <= here ? (0, here.spine - c.spine, -c.offset) : (1, c.spine - here.spine, c.offset)
            }
            return key(a) < key(b)
        }
    }

    /// Words taken from inside a quotation, ready for the card's own quotation marks: a mark at either end that has
    /// no partner in the words goes, so `the party.”` doesn't show as `“the party.””`. A whole quotation keeps its own.
    static func unquoted(_ words: String) -> String {
        var w = Substring(words)
        let open = w.count { $0 == "\u{201C}" }, close = w.count { $0 == "\u{201D}" }
        if close > open, w.last == "\u{201D}" { w = w.dropLast() }
        if open > close, w.first == "\u{201C}" { w = w.dropFirst() }
        return String(w)
    }

    /// Asked of an idea shown whole: understanding it, not remembering it.
    static let why = "Why is it true? Give a case of your own."

    /// A book's concept cards with its other cards. Where a concept states an idea the author boxed, the box goes:
    /// a question about the idea asks more of him than the idea's own words in front of him.
    static func concepts(book: String, _ concepts: [Concept], besides cards: [Card]) -> [Card] {
        let asked = concepts.map { $0.card(book: book) }
        let kept = cards.filter { b in
            !(b.book == book && b.source == .box && asked.contains { c in c.spine == b.spine
                && (Grounding.quoted(c.answer, in: b.answer) || Grounding.quoted(b.answer, in: c.answer)) })
        }
        return kept + asked
    }
}

/// What a session asks, decided by fixed rules: every due review, most forgotten first, then a round of new cards.
/// He can start another round for as long as cards he has read are left. There is no daily limit: one would only
/// keep later reviews few, and it would stop him most on the days he struggles.
nonisolated enum Planner {
    /// New cards in one round.
    static let round = 6

    static func plan(_ cards: [Card], memories: [String: Memory], now: Date) -> [Card] {
        let due = cards.filter { memories[$0.id].map { FSRS.due($0) <= now } ?? false }
            .sorted { FSRS.retrievability(memories[$0.id]!, at: now) < FSRS.retrievability(memories[$1.id]!, at: now) }
        return due + cards.filter { memories[$0.id] == nil }.prefix(round)
    }
}

/// A chapter's check: its name, the ideas it should have left you with, and the ideas he read in it.
nonisolated struct ChapterCheck: Identifiable, Equatable, Sendable {
    let entry: Int
    let title: String
    /// The author's boxed principles and his Key Ideas, ticked off against what he recalled.
    let ideas: [Card]
    /// Every idea practice asks about in the chapter that he really read: two of them are put together in a case.
    var read: [Card] = []
    var id: Int { entry }
}
