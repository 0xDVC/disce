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
/// (difficulty, 1–10), and when it was last practised.
nonisolated struct Memory: Equatable, Sendable {
    var stability: Double
    var difficulty: Double
    var last: Date
}

/// The FSRS-5 scheduler with its published default weights. Pure arithmetic: the same reviews always give the same
/// review dates, so a card's memory is rebuilt from the event log instead of stored.
nonisolated enum FSRS {
    static let w: [Double] = [0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192,
                              1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621]
    static let decay = -0.5
    static let factor = 19.0 / 81
    /// The chance of remembering a card on its review date.
    static let retention = 0.9

    /// The chance of recalling a card `days` after it was last practised.
    static func retrievability(_ m: Memory, at t: Date) -> Double {
        pow(1 + factor * days(from: m.last, to: t) / m.stability, decay)
    }

    /// Days until recall falls to `retention`: at least one, so nothing comes back the same day except a miss in session.
    static func interval(_ stability: Double) -> Int {
        max(1, Int((stability / factor * (pow(retention, 1 / decay) - 1)).rounded()))
    }

    static func due(_ m: Memory) -> Date { m.last.addingTimeInterval(Double(interval(m.stability)) * 86_400) }

    static func review(_ m: Memory?, _ rating: Rating, at t: Date) -> Memory {
        let g = Double(rating.rawValue)
        guard let m else {
            return Memory(stability: w[Int(g) - 1], difficulty: initialDifficulty(g), last: t)
        }
        let elapsed = days(from: m.last, to: t)
        let s: Double
        if elapsed < 1 {
            // Practised again the same day (a miss coming back in session): a small, bounded change.
            s = m.stability * exp(w[17] * (g - 3 + w[18]))
        } else if g == 1 {
            let r = retrievability(m, at: t)
            let forgot = w[11] * pow(m.difficulty, -w[12]) * (pow(m.stability + 1, w[13]) - 1) * exp(w[14] * (1 - r))
            s = min(forgot, m.stability)
        } else {
            let r = retrievability(m, at: t)
            let hard = g == 2 ? w[15] : 1
            s = m.stability * (exp(w[8]) * (11 - m.difficulty) * pow(m.stability, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hard + 1)
        }
        let step = -w[6] * (g - 3)
        let d = m.difficulty + step * (10 - m.difficulty) / 9
        let reverted = w[7] * initialDifficulty(4) + (1 - w[7]) * d
        return Memory(stability: max(s, 0.01), difficulty: min(max(reverted, 1), 10), last: t)
    }

    /// Every card's memory, rebuilt from its answers, oldest first.
    static func memories(_ answers: [EventLog.Answer]) -> [String: Memory] {
        answers.reduce(into: [:]) { $0[$1.card] = review($0[$1.card], $1.rating, at: $1.at) }
    }

    private static func initialDifficulty(_ g: Double) -> Double {
        min(max(w[4] - exp(w[5] * (g - 1)) + 1, 1), 10)
    }

    private static func days(from a: Date, to b: Date) -> Double { max(0, b.timeIntervalSince(a) / 86_400) }
}
