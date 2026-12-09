import Foundation

/// One thing to practise: a question with the book hidden, and the book's own words as the answer.
/// Layer 2 makes cards without a model: from the author's boxed principles, and from Neil's highlights,
/// worded by the meaning he gave them.
nonisolated struct Card: Identifiable, Hashable, Sendable {
    /// A concept is an idea a model found in the book a chapter ahead, asked as a cold question.
    enum Source: Hashable, Sendable { case box, highlight(Meaning), concept }

    /// Stable across launches: \u{201C}box:spine:offset\u{201D}, \u{201C}concept:spine:offset\u{201D}, or the highlight's id.
    let id: String
    let book: String
    let source: Source
    /// Where it sits: \u{201C}Bathtubs 101 \u{00B7} page 17\u{201D}.
    let context: String
    /// What's shown: the first words, or the sentence with a gap.
    let cue: String
    /// What to do with it.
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

    var position: Position { Position(spine: spine, offset: offset) }

    /// `context` in its two parts: \u{201C}Bathtubs 101\u{201D} and \u{201C}17\u{201D}.
    var section: String { context.components(separatedBy: " \u{00B7} page ").first ?? context }
    var page: String? {
        let parts = context.components(separatedBy: " \u{00B7} page ")
        return parts.count > 1 ? parts.last : nil
    }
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
    static func cards(book: String, boxes: [BoxedIdea], highlights: [Highlight], chapter: (Highlight) -> String) -> [Card] {
        let fromBoxes = boxes.map { b in
            Card(id: "box:\(b.spine):\(b.offset)", book: book, source: .box,
                 context: [b.section, b.page.map { "page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} "),
                 cue: opening(b.lead ?? b.text), prompt: "Finish the idea, then say why it\u{2019}s true.",
                 answer: b.text, lead: b.lead, note: nil, spine: b.spine, offset: b.offset)
        }
        let fromMarks = highlights.map { h in
            let words = h.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = h.note.trimmingCharacters(in: .whitespacesAndNewlines)
            var cue = "\u{201C}\(words)\u{201D}"
            let prompt: String
            switch h.meaning {
            case .key:
                // A short key idea becomes a gap in its own sentence; a long one is cued by its first words.
                if let gap = gap(h) { cue = gap; prompt = "Fill the gap, then say why it matters." }
                else { cue = opening(words); prompt = "Finish the idea, then say why it matters." }
            case .question: prompt = "You marked this as a question. Can you answer it now?"
            case .example: prompt = "What is this an example of?"
            case .disagree: prompt = "Make the case against it, then the case for it."
            }
            return Card(id: h.id.uuidString, book: book, source: .highlight(h.meaning), context: chapter(h), cue: cue,
                        prompt: prompt, answer: words, lead: nil, note: note.isEmpty ? nil : note, spine: h.spine, offset: h.start)
        }
        return (fromBoxes + fromMarks).sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
    }

    /// Cards nearest the reading place first: what he has just read, then further back, then what's still ahead.
    /// New cards are taken in this order, so a session follows his reading instead of starting from the preface.
    static func nearest(_ cards: [Card], to here: Position) -> [Card] {
        cards.sorted { a, b in
            func key(_ c: Card) -> (Int, Int, Int) {
                (c.spine, c.offset) <= (here.spine, here.offset) ? (0, here.spine - c.spine, -c.offset) : (1, c.spine - here.spine, c.offset)
            }
            return key(a) < key(b)
        }
    }

    /// A book's concept cards, leaving out any the author already boxed: his box is the better wording of the same idea.
    static func concepts(book: String, _ concepts: [Concept], besides cards: [Card]) -> [Card] {
        concepts.map { $0.card(book: book) }.filter { c in
            !cards.contains { $0.book == book && $0.source == .box && $0.spine == c.spine
                && (Grounding.quoted(c.answer, in: $0.answer) || Grounding.quoted($0.answer, in: c.answer)) }
        }
    }

    /// The first few words, enough to cue the rest: \u{201C}A stock is the memory\u{2026}\u{201D}.
    static func opening(_ text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        let n = min(max(3, (words.count + 2) / 3), 6)
        guard words.count > n + 1 else { return "\u{201C}\(text)\u{201D}" }
        return "\u{201C}" + words.prefix(n).joined(separator: " ") + "\u{2026}\u{201D}"
    }

    /// The highlighted words as a blank in the text around them, when they are short enough to recall exactly.
    static func gap(_ h: Highlight) -> String? {
        let n = h.text.split(whereSeparator: \.isWhitespace).count
        guard n > 0, n <= 6, let pre = h.prefix, let suf = h.suffix,
              pre.contains(where: \.isLetter), suf.contains(where: \.isLetter) else { return nil }
        // Whole words only on the outside, so the gap never sits beside half a word.
        let before = pre.split(whereSeparator: \.isWhitespace).dropFirst(pre.first?.isWhitespace == false ? 1 : 0)
        let after = suf.split(whereSeparator: \.isWhitespace).dropLast(suf.last?.isWhitespace == false ? 1 : 0)
        let blank = String(repeating: "_", count: max(6, min(h.text.count, 14)))
        let lead = pre.last?.isWhitespace == true ? " " : ""
        let tail = suf.first?.isWhitespace == true ? " " : ""
        return "\u{2026}" + before.joined(separator: " ") + lead + blank + tail + after.joined(separator: " ") + "\u{2026}"
    }
}

/// How much to practise today, decided by fixed rules: due reviews first, most forgotten first; then new cards,
/// fewer when recent answers have been going badly and more when they have been too easy; all inside the minutes
/// Neil sets.
nonisolated enum Planner {
    static let reviewSeconds = 20.0
    static let newSeconds = 45.0

    /// New cards allowed per day, from how the last 20 answers went: aim for 70\u{2013}85% right.
    static func newLimit(recent: [Rating]) -> Int {
        let last = recent.suffix(20)
        guard last.count >= 5 else { return 5 }
        let score = last.reduce(0.0) { $0 + ($1 == .gotIt ? 1 : $1 == .partly ? 0.5 : 0) } / Double(last.count)
        return score > 0.85 ? 8 : score < 0.7 ? 2 : 5
    }

    /// Today's session: the cards to go through, in order.
    static func plan(_ cards: [Card], memories: [String: Memory], recent: [Rating], newToday: Int,
                     minutes: Double, spentToday: Double, now: Date) -> [Card] {
        var budget = minutes * 60 - spentToday
        let due = cards.filter { memories[$0.id].map { FSRS.due($0) <= now } ?? false }
            .sorted { FSRS.retrievability(memories[$0.id]!, at: now) < FSRS.retrievability(memories[$1.id]!, at: now) }
        var out: [Card] = []
        for c in due where budget >= reviewSeconds {
            out.append(c); budget -= reviewSeconds
        }
        let fresh = cards.filter { memories[$0.id] == nil }
        for c in fresh.prefix(max(0, newLimit(recent: recent) - newToday)) where budget >= newSeconds {
            out.append(c); budget -= newSeconds
        }
        return out
    }
}

/// A chapter's check: its name and the ideas it should have left you with.
nonisolated struct ChapterCheck: Identifiable, Equatable, Sendable {
    let entry: Int
    let title: String
    let ideas: [Card]
    var id: Int { entry }
}
