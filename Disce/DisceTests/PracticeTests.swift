import Foundation
import Testing
@testable import Disce

private let day = 86_400.0
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func card(_ id: String, _ spine: Int = 0) -> Card {
    Card(id: id, book: "b", source: .box, context: "", cue: "", prompt: "", answer: "", lead: nil, note: nil, spine: spine, offset: 0)
}

struct PracticeTests {
    @Test("practice asks only about places a spell of real reading passed over, not ones skimmed or skipped to")
    func readingGate() {
        let p = { (s: Int, o: Int) in Position(spine: s, offset: o) }
        // Read 5,000 characters of file 2 in five minutes; flicked through 40,000 characters of file 3 in ten seconds.
        let epub = Reading([.init(from: p(2, 1_000), to: p(2, 6_000), seconds: 300),
                            .init(from: p(3, 0), to: p(3, 40_000), seconds: 10)], pdf: false)
        #expect(epub.has(p(2, 3_000)))
        #expect(epub.has(p(2, 8_000)))        // on the last page of the spell, which starts at 6,000
        #expect(!epub.has(p(2, 500)))          // before he started
        #expect(!epub.has(p(2, 9_000)))        // past where he stopped
        #expect(!epub.has(p(3, 20_000)))       // skimmed
        #expect(!epub.has(p(7, 0)))            // never reached
        // PDF pages 10 to 12 over a minute and a half; pages 20 to 60 in twenty seconds.
        let pdf = Reading([.init(from: p(10, 0), to: p(12, 0), seconds: 90),
                           .init(from: p(20, 0), to: p(60, 0), seconds: 20)], pdf: true)
        #expect(pdf.has(p(12, 400)))
        #expect(!pdf.has(p(13, 0)))
        #expect(!pdf.has(p(40, 0)))
        // With its characters logged, a PDF page is judged by its words, as a book's is: Inference Engineering's
        // page 37, about 1,500 characters, skimmed in 12 seconds isn't read; in 40 seconds it is.
        let paced = Reading([.init(from: p(36, 0), to: p(36, 0), seconds: 12, chars: 1_500),
                             .init(from: p(38, 0), to: p(38, 0), seconds: 40, chars: 1_500)], pdf: true)
        #expect(!paced.has(p(36, 0)))
        #expect(paced.has(p(38, 0)))
        // Passed over at any pace is what practice says waits for the reading.
        #expect(Reading([.init(from: p(36, 0), to: p(36, 0), seconds: 12, chars: 1_500)], pdf: true, paced: false).has(p(36, 0)))
    }

    @Test func `a chapter set aside comes back only through reading done after it, and each missed question once`() {
        let p = { (s: Int, o: Int) in Position(spine: s, offset: o) }
        let aside = EventLog.Aside(at: t0, book: "b", chapter: "b/Stocks", title: "Stocks",
                                   missed: ["q1": p(2, 1_000), "q2": p(2, 9_000)])
        // The whole chapter, read before it was set aside: that reading already failed him, so it doesn't count.
        let before = Reading.Spell(from: p(2, 0), to: p(2, 10_000), seconds: 600, at: t0 - 60)
        #expect(aside.again(aside.since([before], pdf: false), answers: []).isEmpty)
        // Read again afterwards over the first passage only, at a reading pace.
        let after = Reading.Spell(from: p(2, 500), to: p(2, 2_000), seconds: 120, at: t0 + 60)
        #expect(Set(aside.again(aside.since([before, after], pdf: false), answers: []).keys) == ["q1"])
        // The miss that set it aside doesn't count as asked again; an answer after the reread does.
        let miss = EventLog.Answer(at: t0 - 1, book: "b", card: "q1", rating: .missed, seconds: 20)
        let retried = EventLog.Answer(at: t0 + 300, book: "b", card: "q1", rating: .partly, seconds: 20)
        #expect(Set(aside.again(aside.since([after], pdf: false), answers: [miss]).keys) == ["q1"])
        #expect(aside.again(aside.since([after], pdf: false), answers: [miss, retried]).isEmpty)
    }

    @Test func `two misses send him back only when both are from the chapter, wherever in the run they fall`() {
        let q = { (id: String, chapter: String) in
            Card(id: id, book: "b", source: .concept, context: "\(chapter) \u{00B7} 12", cue: "", prompt: "", answer: "",
                 lead: nil, note: nil, spine: 0, offset: 0)
        }
        let (a1, a2, b1, b2) = (q("a1", "Stocks"), q("a2", "Stocks"), q("b1", "Flows"), q("b2", "Flows"))
        #expect(Practice.setAside([a1]) == nil)
        #expect(Practice.setAside([a1, b1]) == nil)
        #expect(Practice.setAside([a1, b1, b2]) == "b/Flows")
        #expect(Practice.setAside([a1, b1, a2]) == "b/Stocks")
        // A miss that came straight back and was missed again is still two misses in its chapter.
        #expect(Practice.setAside([a1, a1]) == "b/Stocks")
    }

    @Test func `new cards come from nearest his place: just read, then further back, then ahead`() {
        func at(_ id: String, _ spine: Int, _ offset: Int) -> Card {
            Card(id: id, book: "b", source: .concept, context: "", cue: "", prompt: "", answer: "", lead: nil, note: nil,
                 spine: spine, offset: offset)
        }
        let cards = [at("preface", 1, 0), at("ch3-early", 9, 10), at("ch3-late", 9, 900), at("ahead", 9, 5_000), at("ch4", 12, 0)]
        #expect(Deck.nearest(cards, to: Position(spine: 9, offset: 1_000)).map(\.id) == ["ch3-late", "ch3-early", "preface", "ahead", "ch4"])
    }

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

    @Test func `the session puts every due review first, most forgotten first, then new cards`() {
        let now = t0.addingTimeInterval(10 * day)
        let memories = [
            "fresh": Memory(stability: 30, difficulty: 5, last: now.addingTimeInterval(-day)),   // not due
            "slight": Memory(stability: 3, difficulty: 5, last: now.addingTimeInterval(-4 * day)),
            "faded": Memory(stability: 1, difficulty: 5, last: now.addingTimeInterval(-9 * day)),
        ]
        let cards = ["fresh", "slight", "faded", "n1", "n2", "n3", "n4", "n5", "n6"].map { card($0) }
        let plan = { (newToday: Int) in
            Planner.plan(cards, memories: memories, recent: [], newToday: newToday, now: now).map(\.id)
        }
        #expect(plan(0) == ["faded", "slight", "n1", "n2", "n3", "n4", "n5"])
        #expect(plan(4) == ["faded", "slight", "n1"])
        // The day's new cards are used up, but due reviews still come: no clock cuts practice short.
        #expect(plan(9) == ["faded", "slight"])
    }

    @Test func `new cards slow down when answers go badly and speed up when they are too easy`() {
        #expect(Planner.newLimit(recent: Array(repeating: .gotIt, count: 20)) == 8)
        #expect(Planner.newLimit(recent: Array(repeating: .gotIt, count: 15) + Array(repeating: .missed, count: 5)) == 5)
        #expect(Planner.newLimit(recent: Array(repeating: .partly, count: 20)) == 2)
        #expect(Planner.newLimit(recent: [.missed, .missed]) == 5)
    }

    @Test func `a key idea is shown whole and asked why, never cued by its first words or a gap`() {
        let h = Highlight(spine: 0, start: 0, end: 72, text: "A stock is the memory of the history of changing flows within the system",
                          meaning: .key, prefix: "ntally, ", suffix: ". In a ")
        let c = Deck.cards(book: "b", boxes: [], highlights: [h]) { _ in "" }[0]
        #expect(c.cue == "\u{201C}\(h.text)\u{201D}")
        #expect(c.prompt == Deck.why)
    }
}

private func said(_ card: String, _ r: Rating, day d: Double, help: Help = .none, book: String = "b",
                  asked: String? = nil, label: Showed? = nil, caved: Bool = false, skipped: Bool = false) -> EventLog.Answer {
    EventLog.Answer(at: t0.addingTimeInterval(d * day), book: book, card: card, rating: r, seconds: 0, help: help, asked: asked,
                    label: label, caved: caved, skipped: skipped)
}

struct RungTests {
    private let utc = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
    private func level(_ l: Ladder, _ card: String, book: String = "b") -> Int {
        l.level(card, book: book, memory: nil, at: t0)
    }

    @Test func `the first unhelped answer places a concept, straight at the terms if he has them`() {
        let l = Ladder([said("a", .gotIt, day: 0), said("b", .partly, day: 0), said("c", .missed, day: 0)], calendar: utc)
        #expect(level(l, "a") == 2)
        #expect(level(l, "b") == 1)
        #expect(level(l, "c") == 0)
    }

    @Test func `a helped answer neither places nor raises, and a miss drops one rung`() {
        // Helped first answers don't place it: the later unhelped miss does, at 0.
        let helped = Ladder([said("a", .gotIt, day: 0, help: .shown), said("a", .missed, day: 1)], calendar: utc)
        #expect(level(helped, "a") == 0)
        let raised = Ladder([said("a", .partly, day: 0), said("a", .gotIt, day: 2, help: .hint)], calendar: utc)
        #expect(level(raised, "a") == 1)
        let dropped = Ladder([said("a", .gotIt, day: 0), said("a", .missed, day: 3, help: .shown)], calendar: utc)
        #expect(level(dropped, "a") == 1)
    }

    @Test func `it climbs one rung at a time, and only on a later day`() {
        // Placed at 0; two terms answers the same day as placing raise nothing; the next day raises one rung, not two.
        let l = Ladder([said("a", .missed, day: 0), said("a", .gotIt, day: 0.01), said("a", .gotIt, day: 0.02),
                        said("a", .gotIt, day: 1)], calendar: utc)
        #expect(level(l, "a") == 1)
        let next = Ladder([said("a", .missed, day: 0), said("a", .gotIt, day: 1), said("a", .gotIt, day: 1.01),
                           said("a", .gotIt, day: 2)], calendar: utc)
        #expect(level(next, "a") == 2)
    }

    @Test func `rung 3 is earned only by a new case in the book's terms, unhelped, on a later day`() {
        let terms = said("a", .gotIt, day: 0)
        // The book's own question in its terms again, however late, stays at 2.
        #expect(level(Ladder([terms, said("a", .gotIt, day: 3)], calendar: utc), "a") == 2)
        // A new case the same day, or with help, or only the idea: still 2.
        #expect(level(Ladder([terms, said("a", .gotIt, day: 0.1, asked: "q")], calendar: utc), "a") == 2)
        #expect(level(Ladder([terms, said("a", .gotIt, day: 3, help: .hint, asked: "q")], calendar: utc), "a") == 2)
        #expect(level(Ladder([terms, said("a", .partly, day: 3, asked: "q")], calendar: utc), "a") == 2)
        // A later day, unhelped, in the terms: 3. A first answer is never placed above 2.
        #expect(level(Ladder([terms, said("a", .gotIt, day: 3, asked: "q")], calendar: utc), "a") == 3)
        #expect(level(Ladder([said("a", .gotIt, day: 0, asked: "q")], calendar: utc), "a") == 2)
    }

    @Test func `the grader's reading of the cold answer moves the rung, not a rating chosen after the reveal`() {
        // Rated up after seeing the book's words: the rung stays where his written answer was.
        let l = Ladder([said("a", .gotIt, day: 0, label: .idea), said("b", .gotIt, day: 0, label: .missing),
                        said("c", .partly, day: 0, label: .terms), said("d", .missed, day: 0, label: .terms),
                        said("e", .gotIt, day: 0, label: .terms, caved: true)], calendar: utc)
        #expect(level(l, "a") == 1)
        #expect(level(l, "b") == 0)
        #expect(level(l, "c") == 2)
        // A miss he owns to counts, whatever the grader read; terms that gave way under pushback count as the idea.
        #expect(level(l, "d") == 0)
        #expect(level(l, "e") == 1)
        // A cold answer the grader read as missing drops it, though he rated it Had the Idea.
        #expect(level(Ladder([said("a", .gotIt, day: 0, label: .terms), said("a", .partly, day: 2, label: .missing)],
                             calendar: utc), "a") == 1)
    }

    @Test func `a new case applied rightly in his own words is rung 3`() {
        let terms = said("a", .gotIt, day: 0, label: .terms)
        #expect(level(Ladder([terms, said("a", .partly, day: 3, asked: "q", label: .idea)], calendar: utc), "a") == 3)
        #expect(level(Ladder([terms, said("a", .gotIt, day: 3, asked: "q", label: .missing)], calendar: utc), "a") == 1)
        #expect(level(Ladder([terms, said("a", .gotIt, day: 3, asked: "q", label: .terms, caved: true)], calendar: utc), "a") == 2)
    }

    @Test func `a faded memory shows one rung lower`() {
        let l = Ladder([said("a", .gotIt, day: 0)], calendar: utc)
        let m = FSRS.review(nil, .gotIt, at: t0)   // about 3 days of stability
        #expect(l.level("a", book: "b", memory: m, at: t0.addingTimeInterval(day)) == 2)
        #expect(l.level("a", book: "b", memory: m, at: t0.addingTimeInterval(20 * day)) == 1)
    }

    @Test func `a book whose first five land at the terms starts the rest there, until he struggles`() {
        let first = (1...5).map { said("c\($0)", $0 == 3 ? .partly : .gotIt, day: 0) }
        let l = Ladder(first, calendar: utc)
        #expect(level(l, "new") == 2)
        #expect(level(l, "new", book: "other") == 0)
        #expect(level(Ladder(first + [said("c6", .missed, day: 1)], calendar: utc), "new") == 0)
        // Two of the first five short of the terms: the rest start new.
        let mixed = (1...5).map { said("c\($0)", $0 <= 2 ? .partly : .gotIt, day: 0) }
        #expect(level(Ladder(mixed, calendar: utc), "new") == 0)
    }
}

struct AfterHelpTests {
    private let utc = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
    private func tutored(_ card: String, day d: Double, explained: Bool = false, reached: Showed? = nil) -> EventLog.Tutored {
        EventLog.Tutored(at: t0.addingTimeInterval(d * day + 2), card: card, explained: explained, reached: reached)
    }

    @Test func `each miss is judged by the next unhelped answer on a later day, as the grader read it`() {
        let a = AfterHelp([
            said("a", .missed, day: 0),
            said("a", .gotIt, day: 0.1),                            // the same day: the passage is still with him
            said("a", .gotIt, day: 2, label: .idea),                // a later day, on his own
            said("b", .missed, day: 0),
            said("b", .gotIt, day: 1, help: .shown),                // helped: says nothing
            said("b", .gotIt, day: 3, label: .missing),             // rated up, but the grader read it missing
            said("c", .missed, day: 0),
            said("d", .missed, day: 0, skipped: true),
            said("d", .gotIt, day: 2, label: .idea),
        ], tutored: [tutored("a", day: 0, explained: true, reached: .terms), tutored("b", day: 0, reached: .idea),
                     tutored("c", day: 0.5, reached: .terms)], calendar: utc)
        #expect(a.misses.map(\.card) == ["a", "b", "b", "c", "d"])
        #expect(a.misses.map(\.since) == [.alone, .missed, .waiting, .waiting, .alone])
        // Explained beats what he reached; reaching the idea is reasoning; no tutoring that followed it is reading,
        // kept apart when chance skipped the tutor.
        #expect(a.misses.map(\.way) == [.explained, .reasoned, .read, .read, .skipped])
    }
}
