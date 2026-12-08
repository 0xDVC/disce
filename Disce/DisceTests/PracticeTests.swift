import Foundation
import Testing
@testable import Disce

private let day = 86_400.0
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func card(_ id: String, _ spine: Int = 0) -> Card {
    Card(id: id, book: "b", source: .box, context: "", cue: "", prompt: "", answer: "", lead: nil, note: nil, spine: spine, offset: 0)
}

struct PracticeTests {
    @Test func `a first answer schedules by how well it went, and later answers grow or shrink the memory`() {
        // At 90% retention FSRS's interval equals its stability: Got It starts at 3.17 days, Missed at 0.4 (so tomorrow).
        let got = FSRS.review(nil, .gotIt, at: t0)
        #expect(FSRS.interval(got.stability) == 3)
        #expect(FSRS.interval(FSRS.review(nil, .missed, at: t0).stability) == 1)
        #expect(FSRS.interval(FSRS.review(nil, .partly, at: t0).stability) == 1)

        let later = t0.addingTimeInterval(3 * day)
        let again = FSRS.review(got, .gotIt, at: later)
        let partly = FSRS.review(got, .partly, at: later)
        let missed = FSRS.review(got, .missed, at: later)
        #expect(again.stability > partly.stability && partly.stability > got.stability)
        #expect(missed.stability < got.stability)
        #expect(missed.difficulty > got.difficulty && again.difficulty <= got.difficulty)
        #expect(FSRS.due(got) == t0.addingTimeInterval(3 * day))
    }

    @Test func `the session puts the most forgotten reviews first, then new cards, inside the minutes`() {
        let now = t0.addingTimeInterval(10 * day)
        let memories = [
            "fresh": Memory(stability: 30, difficulty: 5, last: now.addingTimeInterval(-day)),   // not due
            "slight": Memory(stability: 3, difficulty: 5, last: now.addingTimeInterval(-4 * day)),
            "faded": Memory(stability: 1, difficulty: 5, last: now.addingTimeInterval(-9 * day)),
        ]
        let cards = ["fresh", "slight", "faded", "n1", "n2", "n3", "n4", "n5", "n6"].map { card($0) }
        let plan = { (minutes: Double, spent: Double, newToday: Int) in
            Planner.plan(cards, memories: memories, recent: [], newToday: newToday, minutes: minutes, spentToday: spent, now: now).map(\.id)
        }
        #expect(plan(15, 0, 0) == ["faded", "slight", "n1", "n2", "n3", "n4", "n5"])
        #expect(plan(15, 0, 4) == ["faded", "slight", "n1"])
        // 60 seconds left: two reviews (20s each) leave 20s, not enough for a new card's 45.
        #expect(plan(15, 14 * 60, 0) == ["faded", "slight"])
        #expect(plan(15, 15 * 60, 0) == [])
    }

    @Test func `new cards slow down when answers go badly and speed up when they are too easy`() {
        #expect(Planner.newLimit(recent: Array(repeating: .gotIt, count: 20)) == 8)
        #expect(Planner.newLimit(recent: Array(repeating: .gotIt, count: 15) + Array(repeating: .missed, count: 5)) == 5)
        #expect(Planner.newLimit(recent: Array(repeating: .partly, count: 20)) == 2)
        #expect(Planner.newLimit(recent: [.missed, .missed]) == 5)
    }

    @Test func `a short key idea becomes a gap in its own sentence, a long one is cued by its first words`() {
        var h = Highlight(spine: 0, start: 0, end: 5, text: "stock", meaning: .key, prefix: "ntally, a ", suffix: " is the memory of th")
        #expect(Deck.gap(h) == "\u{2026}a ______ is the memory of\u{2026}")
        h.text = "A stock is the memory of the history of changing flows within the system"
        let c = Deck.cards(book: "b", boxes: [], highlights: [h]) { _ in "" }[0]
        #expect(c.cue == "\u{201C}A stock is the memory\u{2026}\u{201D}")
        #expect(c.answer == h.text)
    }
}
