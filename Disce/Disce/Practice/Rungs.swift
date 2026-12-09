import Foundation

/// What Neil saw before he answered. Only an answer with no help can place a concept or move it up.
nonisolated enum Help: String, Sendable {
    case none, simpler, hint, explained
    /// The book's words were in front of him earlier: a card back after a miss.
    case shown
}

/// Where one concept stands: 0 new, 1 has the idea in his own words, 2 uses the book's terms, 3 applies it in the
/// book's terms to a case the book doesn't give.
nonisolated struct Rung: Equatable, Sendable {
    var level: Int
    /// When it was placed or last went up: the next step up needs a later day.
    var raised: Date
}

/// Every concept's rung, and where a book's unanswered concepts start, rebuilt from the answers in the event log.
/// Fixed rules, no model: the first unhelped answer places a concept; after that it climbs one rung at a time, only on
/// an unhelped answer on a later day than its last step up; a miss drops it one rung. Rung 3 is never placed, only
/// earned: an unhelped answer in the book's terms to a new case, on a later day than rung 2.
nonisolated struct Ladder: Equatable, Sendable {
    static let top = 3
    /// Below this chance of recall, a concept shows one rung lower until it's answered again.
    static let fade = 0.7
    /// How many first placements in a book decide where the rest of it starts.
    static let opening = 5

    private(set) var rungs: [String: Rung] = [:]
    /// Books whose first placements showed he already has the terms: their new concepts start at rung 2.
    private(set) var knowsTerms: Set<String> = []

    init() {}

    init(_ answers: [EventLog.Answer], calendar: Calendar = .current) {
        var placed: [String: Int] = [:]
        var atTwo: [String: Int] = [:]
        var off: Set<String> = []
        for a in answers {
            // A new case answered in the book's terms shows more than the terms: that the idea transfers.
            let label = a.rating.rawValue - 1 + (a.asked != nil && a.rating == .gotIt ? 1 : 0)
            guard var r = rungs[a.card] else {
                guard a.help == .none else { continue }
                rungs[a.card] = Rung(level: min(label, 2), raised: a.at)
                if placed[a.book, default: 0] < Self.opening {
                    placed[a.book, default: 0] += 1
                    if label >= 2 { atTwo[a.book, default: 0] += 1 }
                    if placed[a.book] == Self.opening, atTwo[a.book, default: 0] >= Self.opening - 1, !off.contains(a.book) {
                        knowsTerms.insert(a.book)
                    }
                }
                if a.rating == .missed { knowsTerms.remove(a.book); off.insert(a.book) }
                continue
            }
            if a.rating == .missed {
                r.level = max(0, r.level - 1)
                knowsTerms.remove(a.book); off.insert(a.book)
            } else if a.help == .none, label > r.level, r.level < Self.top,
                      calendar.startOfDay(for: a.at) > calendar.startOfDay(for: r.raised) {
                r.level += 1
                r.raised = a.at
            }
            rungs[a.card] = r
        }
    }

    /// The rung the tutor works from now: a faded memory shows one lower; a concept never answered starts where its
    /// book starts.
    func level(_ card: String, book: String, memory: Memory?, at t: Date) -> Int {
        guard let r = rungs[card] else { return knowsTerms.contains(book) ? 2 : 0 }
        let faded = memory.map { FSRS.retrievability($0, at: t) < Self.fade } ?? false
        return max(0, r.level - (faded ? 1 : 0))
    }
}
