import Foundation

/// How a practice answer went, as the reader rates it (or, in layer 3, as the grader does). It is also what the answer
/// showed, which moves the concept's rung: missed it, had the idea in his own words, or had it in the book's terms.
nonisolated enum Rating: Int, Codable, CaseIterable, Sendable {
    case missed = 1, partly = 2, gotIt = 3

    var name: String {
        switch self { case .missed: "Missed It"; case .partly: "Had the Idea"; case .gotIt: "In the Book\u{2019}s Terms" }
    }
}

/// What the scheduler knows about one card's memory: how long it lasts (stability, in days), how hard it is
/// (difficulty, 1–10), when it was last practised, and how many days until it comes back.
nonisolated struct Memory: Equatable, Sendable {
    var stability: Double
    var difficulty: Double
    var last: Date
    var days: Int

    init(stability: Double, difficulty: Double, last: Date, days: Int? = nil) {
        self.stability = stability
        self.difficulty = difficulty
        self.last = last
        self.days = days ?? FSRS.interval(stability)
    }
}

/// The FSRS-6 scheduler with its published default weights, matching py-fsrs 6 answer for answer. Pure arithmetic:
/// the same answers always give the same review dates, fuzz included, so a card's memory is rebuilt from the event
/// log instead of stored.
nonisolated enum FSRS {
    static let w: [Double] = [0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
                              1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542]
    static let decay = -w[20]
    static let factor = pow(0.9, 1 / decay) - 1
    /// The chance of remembering a card on its review date.
    static let retention = 0.9
    static let longest = 36_500

    /// The chance of recalling a card `days` after it was last practised.
    static func retrievability(_ m: Memory, at t: Date) -> Double {
        pow(1 + factor * Double(days(from: m.last, to: t)) / m.stability, decay)
    }

    /// Days until recall falls to `retention`: at least one, so nothing comes back the same day except a miss in session.
    static func interval(_ stability: Double) -> Int {
        min(max(1, Int((stability / factor * (pow(retention, 1 / decay) - 1)).rounded())), longest)
    }

    static func due(_ m: Memory) -> Date { m.last.addingTimeInterval(Double(m.days) * 86_400) }

    /// The memory after an answer. `card` seeds the fuzz, so cards learned together spread out over a few days while
    /// the same answers still give the same dates.
    static func review(_ m: Memory?, _ rating: Rating, at t: Date, card: String) -> Memory {
        let g = Double(rating.rawValue)
        let seed = "\(card)|\(m.map { Int($0.last.timeIntervalSince1970) } ?? 0)|\(rating.rawValue)"
        guard let m else {
            let s = max(w[Int(g) - 1], minimum)
            return Memory(stability: s, difficulty: clamp(initialDifficulty(g)), last: t, days: fuzz(interval(s), seed))
        }
        let r = retrievability(m, at: t)
        var s: Double
        if days(from: m.last, to: t) < 1 {
            // Practised again the same day (a miss coming back in session): a small change that shrinks as the memory
            // grows, and a pass never lowers it.
            var grow = exp(w[17] * (g - 3 + w[18])) * pow(m.stability, -w[19])
            if g > 1 { grow = max(grow, 1) }
            s = m.stability * grow
        } else if g == 1 {
            let forgot = w[11] * pow(m.difficulty, -w[12]) * (pow(m.stability + 1, w[13]) - 1) * exp(w[14] * (1 - r))
            s = min(forgot, m.stability / exp(w[17] * w[18]))
        } else {
            let hard = g == 2 ? w[15] : 1
            s = m.stability * (exp(w[8]) * (11 - m.difficulty) * pow(m.stability, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hard + 1)
        }
        s = max(s, minimum)
        let step = -w[6] * (g - 3)
        let d = m.difficulty + step * (10 - m.difficulty) / 9
        let reverted = w[7] * initialDifficulty(4) + (1 - w[7]) * d
        return Memory(stability: s, difficulty: clamp(reverted), last: t, days: fuzz(interval(s), seed))
    }

    /// Every card's memory, rebuilt from its answers, oldest first.
    static func memories(_ answers: [EventLog.Answer]) -> [String: Memory] {
        answers.reduce(into: [:]) { $0[$1.card] = review($0[$1.card], $1.rating, at: $1.at, card: $1.card) }
    }

    private static let minimum = 0.001

    /// FSRS's fuzz: an interval of three days or more moves up to about 15% either way, less for long ones, so a
    /// handful of cards learned in one sitting don't all come back on one morning.
    static func fuzz(_ days: Int, _ seed: String) -> Int {
        guard days >= 3 else { return days }
        let d = Double(days)
        let delta = 1 + 0.15 * max(min(d, 7) - 2.5, 0) + 0.1 * max(min(d, 20) - 7, 0) + 0.05 * max(d - 20, 0)
        let hi = min(Int((d + delta).rounded()), longest)
        let lo = min(max(2, Int((d - delta).rounded())), hi)
        return min(lo + Int(unit(seed) * Double(hi - lo + 1)), longest)
    }

    /// A number in [0, 1) from a string, the same on every Mac and every launch (Swift's own hashing is not).
    private static func unit(_ s: String) -> Double {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return Double(h >> 11) / Double(1 << 53)
    }

    /// Before mean reversion pulls toward it, the easy start is left unclamped, as FSRS-6 has it.
    private static func initialDifficulty(_ g: Double) -> Double { w[4] - exp(w[5] * (g - 1)) + 1 }

    private static func clamp(_ d: Double) -> Double { min(max(d, 1), 10) }

    /// Whole days between two answers, as FSRS counts them.
    private static func days(from a: Date, to b: Date) -> Int { max(0, Int(b.timeIntervalSince(a) / 86_400)) }
}
