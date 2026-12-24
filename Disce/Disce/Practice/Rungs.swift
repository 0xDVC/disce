import Foundation

/// What the reader saw before he answered. Only an answer with no help can place a concept or move it up.
nonisolated enum Help: String, Sendable {
    case none, simpler, hint, explained
    /// The book's words were in front of him earlier: a card back after a miss.
    case shown
}

/// Where one concept stands: 0 new, 1 has the idea in his own words, 2 uses the book's terms, 3 applies it rightly to
/// a case the book doesn't give, 4 could teach it: says whether a case would turn out the same had one thing been
/// different, and why.
nonisolated struct Rung: Equatable, Sendable {
    var level: Int
    /// An unhelped answer that showed more than `level`, waiting for a second on a later day to confirm it.
    var check: Check?

    struct Check: Equatable, Sendable {
        let level: Int
        let at: Date
    }
}

/// Every concept's rung, and where a book's unanswered concepts start, rebuilt from the answers in the event log.
/// Fixed rules, no model, after the socratic-tutor skill's: a level is earned, not given, by two independent checks.
/// A rung goes up only when two unhelped answers in a row, on different days, both showed more than it: to the lower of
/// the two. The second is then recall a day on, not what the book or the tutor had just told him. A concept's first
/// unhelped answer is the first check, from where its book starts; a miss drops it one rung and the checks start over.
/// Rungs 3 and 4 are only earned: two new cases applied rightly, then two what-ifs.
nonisolated struct Ladder: Equatable, Sendable {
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
            let shown = Self.shows(a)
            guard var r = rungs[a.card] else {
                guard a.help == .none else { continue }
                // Where the book starts is all that's given; the answer checks it, and above it waits for a second.
                let start = knowsTerms.contains(a.book) ? 2 : 0
                rungs[a.card] = Rung(level: min(shown, start), check: shown > start ? .init(level: shown, at: a.at) : nil)
                if placed[a.book, default: 0] < Self.opening {
                    placed[a.book, default: 0] += 1
                    if shown >= 2 { atTwo[a.book, default: 0] += 1 }
                    if placed[a.book] == Self.opening, atTwo[a.book, default: 0] >= Self.opening - 1, !off.contains(a.book) {
                        knowsTerms.insert(a.book)
                    }
                }
                if shown == 0 { knowsTerms.remove(a.book); off.insert(a.book) }
                continue
            }
            if shown == 0 {
                r.level = max(0, r.level - 1)
                r.check = nil
                knowsTerms.remove(a.book); off.insert(a.book)
            } else if a.help == .none {
                if shown <= r.level {
                    // Not more than it has: the two checks above it weren't in a row.
                    r.check = nil
                } else if let c = r.check, calendar.startOfDay(for: a.at) > calendar.startOfDay(for: c.at) {
                    r.level = min(shown, c.level)
                    // What this answer showed beyond the rung it just confirmed is the first check for the next.
                    r.check = shown > r.level ? .init(level: shown, at: a.at) : nil
                } else if r.check == nil {
                    r.check = .init(level: shown, at: a.at)
                }
                // Above it again the same day: not a check of its own.
            }
            rungs[a.card] = r
        }
    }

    /// What one answer showed, as a rung. The grader's reading of his cold answer when there is one: a rating chosen
    /// with the book's words in front of him reads higher than what he wrote. His own rating when there isn't, and a
    /// miss he owns to whatever the grader read. On a new case the idea applied rightly, in his words or the book's,
    /// is rung 3: the rung asks whether the idea transfers, not whether its vocabulary came with it. On a what-if it
    /// is rung 4. A right answer that gave way under pushback counts one lower. Rating himself, he can claim a new case
    /// but not a what-if, whose why only the grader can read.
    static func shows(_ a: EventLog.Answer) -> Int {
        guard a.rating != .missed else { return 0 }
        guard let label = a.label else { return a.rating.rawValue - 1 + (a.asked != nil && a.rating == .gotIt ? 1 : 0) }
        let level = switch label { case .missing: 0; case .idea: 1; case .terms: 2 }
        guard level > 0 else { return 0 }
        return (a.whatIf ? 4 : a.asked != nil ? 3 : level) - (a.caved ? 1 : 0)
    }

    /// The rung the tutor works from now: a faded memory shows one lower; a concept never answered starts where its
    /// book starts.
    func level(_ card: String, book: String, memory: Memory?, at t: Date) -> Int {
        guard let r = rungs[card] else { return knowsTerms.contains(book) ? 2 : 0 }
        let faded = memory.map { FSRS.retrievability($0, at: t) < Self.fade } ?? false
        return max(0, r.level - (faded ? 1 : 0))
    }
}

/// What became of each idea he missed cold: how he was helped through it, and whether it came back to him on his own,
/// in an unhelped answer on a later day that showed it. The check on help that only carries him through practice,
/// as a tutor can (Bastani and colleagues, 2025: practice scores up, the exam without it down). That kind of help
/// shows here as ideas that stop coming back alone. Code counts, from the event log; no model.
nonisolated struct AfterHelp: Equatable, Sendable {
    /// What followed the miss: he reasoned his way to the idea with the tutor's questions, the tutor explained it, the
    /// book's words came up and he read them, or they came up because chance skipped the tutor. Only the last is a fair
    /// match for the first two together: \u{201C}read\u{201D} is mostly second misses in a row, the harder ones.
    enum Way: CaseIterable, Sendable { case reasoned, explained, read, skipped }
    /// Since the miss: answered on his own on a later day, answered on a later day and missed again, or not asked yet.
    enum Since: Equatable, Sendable { case alone, missed, waiting }
    /// One miss and what followed it. An idea missed twice is two of these: each help is judged by what came after it.
    struct Miss: Equatable, Sendable, Identifiable {
        let card: String
        let at: Date
        let way: Way
        var since: Since = .waiting
        var id: String { "\(card)#\(at.timeIntervalSince1970)" }
    }

    private(set) var misses: [Miss] = []

    init(_ answers: [EventLog.Answer], tutored: [EventLog.Tutored], calendar: Calendar = .current) {
        var open: [String: Int] = [:]
        for a in answers where a.help == .none {
            let shown = Ladder.shows(a)
            if let i = open[a.card] {
                // The same day, the passage is still with him: only a later day says whether it stayed.
                guard calendar.startOfDay(for: a.at) > calendar.startOfDay(for: misses[i].at) else { continue }
                misses[i].since = shown > 0 ? .alone : .missed
                open[a.card] = nil
            }
            guard shown == 0 else { continue }
            // The tutor's work on a card is logged just after the answer it followed.
            let t = tutored.first { $0.card == a.card && $0.at >= a.at && $0.at < a.at.addingTimeInterval(300) }
            let way: Way = if a.skipped { .skipped } else if t?.explained == true { .explained }
                else if t?.reached.map({ $0 != .missing }) == true { .reasoned } else { .read }
            open[a.card] = misses.count
            misses.append(Miss(card: a.card, at: a.at, way: way))
        }
    }
}
