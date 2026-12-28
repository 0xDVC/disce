import Foundation
import Testing
@testable import BookKit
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
        // Paged back from 40 to 36: the pages were passed over, and checking them doesn't stop the app.
        let back = Reading([.init(from: p(40, 0), to: p(36, 0), seconds: 5, chars: 7_500)], pdf: true, paced: false)
        #expect(back.has(p(38, 0)))
        #expect(!back.has(p(41, 0)))
    }

    /// Ten chapters of 60,000 characters and an index: how much was read decides whether the end finishes the book.
    @Test func `flicking to the end of a book isn't reading it, even straight after an hour's reading`() {
        let p = { (s: Int, o: Int) in Position(spine: s, offset: o) }
        let text = String(repeating: "x", count: 1_000)
        let book = (0..<11).flatMap { s in
            (0..<60).map { Passage(spine: s, start: $0 * 1_000, text: text, chapter: s == 10 ? "Index" : "C\(s)", chapterKey: s, page: nil) }
        }
        let share = { Reading.share(of: book, $0, pdf: false) }
        let chapter = { (s: Int) in Reading.Spell(from: p(s, 0), to: p(s, 59_000), seconds: 3_000) }
        #expect(share([]) == 0)
        // Every chapter read, and the index never opened.
        #expect(share((0..<10).map(chapter)) == 1)
        #expect(abs(share((0..<4).map(chapter)) - 0.4) < 0.001)
        // Read twice counts once.
        #expect(abs(share([chapter(0), chapter(0)]) - 0.1) < 0.001)
        // Flicked through on its own.
        #expect(share([.init(from: p(0, 0), to: p(10, 0), seconds: 60)]) == 0)
        // 3,000 seconds that took in one chapter and then the other nine at a flick: at most 180,000 of 600,000.
        let ending = Reading.Spell(from: p(0, 0), to: p(10, 0), seconds: 3_000)
        #expect(abs(share([ending]) - 0.3) < 0.001)
        // Going back to read what was flicked over counts in full.
        #expect(share([ending] + (0..<10).map(chapter)) == 1)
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

    @Test func `memories match py-fsrs 6 answer for answer, including a miss whose drop is capped`() {
        // From py-fsrs 6.3.4 with no learning steps and no fuzz: hours after the first answer, the rating, then its
        // stability, difficulty and days until it comes back. 65 hours counts as two days; 1004 and 1006 are the same
        // day as 1001, and the pass at 1006 may not lower the memory.
        let reference: [(Double, Rating, Double, Double, Int)] = [
            (0, .gotIt, 2.3065, 2.118103970459016, 2),
            (65, .gotIt, 10.964332335820698, 2.111214235785395, 11),
            (281, .partly, 29.30715296754634, 4.748284761594571, 29),
            (1001, .missed, 2.314285118711539, 8.259025282096594, 2),
            (1004, .missed, 0.777527707302414, 9.412981818150069, 1),
            (1006, .gotIt, 0.8306038185830088, 9.398797205628757, 1),
            (1966, .gotIt, 4.671592811955006, 9.384626777719966, 5),
        ]
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-9 * max(1, abs(b)) }
        var m: Memory?
        for (hours, r, s, d, days) in reference {
            m = FSRS.review(m, r, at: t0.addingTimeInterval(hours * 3_600), card: "c")
            #expect(near(m!.stability, s) && near(m!.difficulty, d) && FSRS.interval(m!.stability) == days, "at \(hours)h")
        }
        // Missed, then missed again a year later: forgetting would leave 0.2112 days, but a miss may keep at most the
        // old stability over e^(w17·w18), so 0.2018.
        let first = FSRS.review(nil, .missed, at: t0, card: "c")
        let year = FSRS.review(first, .missed, at: t0.addingTimeInterval(365 * day), card: "c")
        #expect(near(year.stability, 0.20176633585888237) && near(year.difficulty, 8.806304468856837))
    }

    @Test func `cards learned together come back over a few days, the same days every time`() {
        let got = (0..<200).map { FSRS.review(Memory(stability: 10, difficulty: 5, last: t0, days: FSRS.interval(10)), .gotIt, at: t0 + 10 * day, card: "c\($0)") }
        let days = Set(got.map(\.days)), plain = FSRS.interval(got[0].stability)
        // py-fsrs's range for a 32-day interval is 28 to 36; under three days nothing moves.
        #expect(plain == 32 && days.count >= 7 && days.allSatisfy { (28...36).contains($0) })
        #expect(FSRS.fuzz(2, "c0") == 2 && FSRS.fuzz(32, "c0") == FSRS.fuzz(32, "c0"))
        #expect(FSRS.due(got[0]) == t0.addingTimeInterval(Double(10 + got[0].days) * day))
    }

    @Test func `the session puts every due review first, most forgotten first, then new cards`() {
        let now = t0.addingTimeInterval(10 * day)
        let memories = [
            "fresh": Memory(stability: 30, difficulty: 5, last: now.addingTimeInterval(-day), days: FSRS.interval(30)),   // not due
            "slight": Memory(stability: 3, difficulty: 5, last: now.addingTimeInterval(-4 * day), days: FSRS.interval(3)),
            "faded": Memory(stability: 1, difficulty: 5, last: now.addingTimeInterval(-9 * day), days: FSRS.interval(1)),
        ]
        let cards = ["fresh", "slight", "faded", "n1", "n2", "n3", "n4", "n5", "n6"].map { card($0) }
        let plan = Planner.plan(cards, memories: memories, now: now).map(\.id)
        #expect(plan == ["faded", "slight", "n1", "n2", "n3", "n4", "n5", "n6"])
    }

    @Test func `a new session asks what he hasn't been asked yet, however many he missed today`() {
        let cards = (1...9).map { card("n\($0)") }
        var memories: [String: Memory] = [:]
        var rounds: [[String]] = []
        for _ in 0..<3 {
            let round = Planner.plan(cards, memories: memories, now: t0).map(\.id)
            rounds.append(round)
            for id in round { memories[id] = FSRS.review(nil, .missed, at: t0, card: id) }
        }
        #expect(rounds == [["n1", "n2", "n3", "n4", "n5", "n6"], ["n7", "n8", "n9"], []])
    }

    @Test func `a key idea is shown whole and asked why, never cued by its first words or a gap`() {
        let h = Highlight(spine: 0, start: 0, end: 70, text: "A stock keeps a running total of everything that has flowed in and out",
                          meaning: .key, prefix: "ntally, ", suffix: ". In a ")
        let c = Deck.cards(book: "b", boxes: [], highlights: [h]) { _ in "" }[0]
        #expect(c.cue == "\u{201C}\(h.text)\u{201D}")
        #expect(c.prompt == Deck.why)
    }

    @Test func `a highlight he asked about carries his questions and the book's words that answered them`() {
        let h = Highlight(spine: 0, start: 0, end: 9, text: "Figure 0.1: A complete inference stack", meaning: .question, note: "is tooling part of it?")
        let turns = [
            AskTurn(depth: .explain, question: "Explain it", answer: "a", cites: [Cite(quote: "Runtime is one model on one instance", spine: 0, offset: 40, page: nil)]),
            AskTurn(depth: .question, question: "Why isn't adding GPUs enough?", answer: "b", cites: [Cite(quote: "Runtime is one model on one instance", spine: 0, offset: 40, page: nil)]),
            AskTurn(depth: .question, question: "Lost to the network", failed: true),
        ]
        let c = Deck.cards(book: "b", boxes: [], highlights: [h], talks: [h.id: turns]) { _ in "" }[0]
        #expect(c.his == "Asked: Why isn't adding GPUs enough?\nNoted: is tooling part of it?")
        #expect(c.also == ["Runtime is one model on one instance"])
    }

    @Test func `a flagged question is never asked again, and a flagged case or message leaves its card`() {
        let log = EventLog(at: URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite"))
        log.add(.flagged, book: "b", at: nil, ref: "bad", data: ["retired": true])
        log.add(.flagged, book: "b", at: nil, ref: "case", data: ["retired": false])
        #expect(log.retired() == ["bad"])
    }

    @Test func `a figure highlighted itself makes no card, and joins no highlight but its own`() {
        let words = Highlight(spine: 0, start: 5, end: 20, text: "words round it", meaning: .key)
        let a = Highlight(spine: 0, start: 10, end: 10, text: "Figure", meaning: .question, figure: "a.png")
        let b = Highlight(spine: 0, start: 10, end: 10, text: "Figure", meaning: .question, figure: "b.png")
        #expect(Deck.cards(book: "b", boxes: [], highlights: [words, a]) { _ in "" }.map(\.answer) == ["words round it"])
        #expect(ReaderModel.overlap(a, a) && !ReaderModel.overlap(a, b) && !ReaderModel.overlap(a, words))
    }

    @Test func `words cut from a quotation are quoted once, and a whole quotation keeps its marks`() {
        func cue(_ text: String) -> String {
            Deck.cards(book: "b", boxes: [], highlights: [Highlight(spine: 0, start: 0, end: 1, text: text, meaning: .key)]) { _ in "" }[0].cue
        }
        #expect(cue("might like you the best of the party.\u{201D}") == "\u{201C}might like you the best of the party.\u{201D}")
        #expect(cue("\u{201C}But, my dear, you must") == "\u{201C}But, my dear, you must\u{201D}")
        #expect(cue("He said \u{201C}stop\u{201D}") == "\u{201C}He said \u{201C}stop\u{201D}\u{201D}")
        #expect(cue("\u{201C}Stop,\u{201D} he said") == "\u{201C}\u{201C}Stop,\u{201D} he said\u{201D}")
    }
}

private func said(_ card: String, _ r: Rating, day d: Double, help: Help = .none, book: String = "b",
                  asked: String? = nil, whatIf: Bool = false, label: Showed? = nil, caved: Bool = false,
                  skipped: Bool = false) -> EventLog.Answer {
    EventLog.Answer(at: t0.addingTimeInterval(d * day), book: book, card: card, rating: r, seconds: 0, help: help, asked: asked,
                    whatIf: whatIf, label: label, caved: caved, skipped: skipped)
}

struct RungTests {
    private let utc = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
    private func level(_ l: Ladder, _ card: String, book: String = "b") -> Int {
        l.level(card, book: book, memory: nil, at: t0)
    }

    /// The rule: a level is earned by two independent checks, one of them recall later on.
    @Test func `a rung takes two unhelped answers on different days, so one right answer earns nothing yet`() {
        let once = Ladder([said("a", .gotIt, day: 0), said("b", .partly, day: 0), said("c", .missed, day: 0)], calendar: utc)
        #expect(level(once, "a") == 0)
        #expect(level(once, "b") == 0)
        #expect(level(once, "c") == 0)
        // Twice the same day is one check; the next day confirms it, straight at the terms when both showed them.
        #expect(level(Ladder([said("a", .gotIt, day: 0), said("a", .gotIt, day: 0.5)], calendar: utc), "a") == 0)
        #expect(level(Ladder([said("a", .gotIt, day: 0), said("a", .gotIt, day: 1)], calendar: utc), "a") == 2)
        // Two checks earn the lower of the two, and the higher waits for its own second.
        let mixed = Ladder([said("a", .gotIt, day: 0), said("a", .partly, day: 1), said("b", .partly, day: 0),
                            said("b", .gotIt, day: 1)], calendar: utc)
        #expect(level(mixed, "a") == 1)
        #expect(level(mixed, "b") == 1)
        #expect(level(Ladder([said("b", .partly, day: 0), said("b", .gotIt, day: 1), said("b", .gotIt, day: 2)],
                             calendar: utc), "b") == 2)
    }

    @Test func `the two checks are in a row: an answer no higher than the rung between them starts over`() {
        let a = [said("a", .partly, day: 0), said("a", .partly, day: 1)]   // rung 1
        #expect(level(Ladder(a + [said("a", .gotIt, day: 2), said("a", .partly, day: 3), said("a", .gotIt, day: 4)],
                             calendar: utc), "a") == 1)
        #expect(level(Ladder(a + [said("a", .gotIt, day: 2), said("a", .partly, day: 3), said("a", .gotIt, day: 4),
                                  said("a", .gotIt, day: 5)], calendar: utc), "a") == 2)
    }

    @Test func `a helped answer is no check, and a miss drops one rung and starts the checks over`() {
        // Helped first answers don't place it: the later unhelped miss does, at 0.
        let helped = Ladder([said("a", .gotIt, day: 0, help: .shown), said("a", .missed, day: 1)], calendar: utc)
        #expect(level(helped, "a") == 0)
        #expect(level(Ladder([said("a", .partly, day: 0), said("a", .gotIt, day: 2, help: .hint)], calendar: utc), "a") == 0)
        let two = [said("a", .gotIt, day: 0), said("a", .gotIt, day: 1)]   // rung 2
        #expect(level(Ladder(two + [said("a", .missed, day: 3, help: .shown)], calendar: utc), "a") == 1)
        // A check above it before the miss doesn't carry over: back to 2 needs two more.
        #expect(level(Ladder([said("a", .partly, day: 0), said("a", .partly, day: 1), said("a", .gotIt, day: 2),
                              said("a", .missed, day: 3), said("a", .gotIt, day: 4)], calendar: utc), "a") == 0)
    }

    @Test func `rung 3 is earned only by two new cases in the book's terms, unhelped, on different days`() {
        let terms = [said("a", .gotIt, day: 0), said("a", .gotIt, day: 1)]
        // The book's own question in its terms again, however late, stays at 2.
        #expect(level(Ladder(terms + [said("a", .gotIt, day: 3), said("a", .gotIt, day: 9)], calendar: utc), "a") == 2)
        // One new case, or two the same day, or one with help, or only the idea: still 2.
        #expect(level(Ladder(terms + [said("a", .gotIt, day: 3, asked: "q")], calendar: utc), "a") == 2)
        #expect(level(Ladder(terms + [said("a", .gotIt, day: 3, asked: "q"), said("a", .gotIt, day: 3.1, asked: "r")],
                             calendar: utc), "a") == 2)
        #expect(level(Ladder(terms + [said("a", .gotIt, day: 3, asked: "q"), said("a", .gotIt, day: 8, help: .hint, asked: "r")],
                             calendar: utc), "a") == 2)
        #expect(level(Ladder(terms + [said("a", .partly, day: 3, asked: "q"), said("a", .partly, day: 8, asked: "r")],
                             calendar: utc), "a") == 2)
        // Two later days, unhelped, in the terms: 3.
        #expect(level(Ladder(terms + [said("a", .gotIt, day: 3, asked: "q"), said("a", .gotIt, day: 8, asked: "r")],
                             calendar: utc), "a") == 3)
    }

    /// The skill's top level, "can teach it": asked as a what-if, whose why only the grader can read.
    @Test func `rung 4 is earned only by two what-ifs answered with the why, on different days`() {
        let three = [said("a", .gotIt, day: 0), said("a", .gotIt, day: 1), said("a", .gotIt, day: 3, asked: "q"),
                     said("a", .gotIt, day: 8, asked: "r")]
        let whatIf = { (d: Double, r: Rating, label: Showed?) in said("a", r, day: d, asked: "w\(d)", whatIf: true, label: label) }
        #expect(level(Ladder(three, calendar: utc), "a") == 3)
        #expect(level(Ladder(three + [whatIf(12, .gotIt, .idea)], calendar: utc), "a") == 3)
        #expect(level(Ladder(three + [whatIf(12, .gotIt, .idea), whatIf(20, .gotIt, .terms)], calendar: utc), "a") == 4)
        // Rating himself, a what-if counts as a new case at most; read as missing, it drops a rung.
        #expect(level(Ladder(three + [whatIf(12, .gotIt, nil), whatIf(20, .gotIt, nil)], calendar: utc), "a") == 3)
        #expect(level(Ladder(three + [whatIf(12, .gotIt, .missing)], calendar: utc), "a") == 2)
    }

    @Test func `the grader's reading of the cold answer moves the rung, not a rating chosen after the reveal`() {
        // Rated up after seeing the book's words: the rung stays where his written answer was.
        let twice = { (card: String, r: Rating, label: Showed, caved: Bool) in
            [0.0, 1].map { said(card, r, day: $0, label: label, caved: caved) }
        }
        let l = Ladder(twice("a", .gotIt, .idea, false) + twice("b", .gotIt, .missing, false) + twice("c", .partly, .terms, false)
                       + twice("d", .missed, .terms, false) + twice("e", .gotIt, .terms, true), calendar: utc)
        #expect(level(l, "a") == 1)
        #expect(level(l, "b") == 0)
        #expect(level(l, "c") == 2)
        // A miss he owns to counts, whatever the grader read; terms that gave way under pushback count as the idea.
        #expect(level(l, "d") == 0)
        #expect(level(l, "e") == 1)
        // A cold answer the grader read as missing drops it, though he rated it Had the Idea.
        #expect(level(Ladder(twice("a", .gotIt, .terms, false) + [said("a", .partly, day: 2, label: .missing)],
                             calendar: utc), "a") == 1)
    }

    @Test func `a new case applied rightly in his own words is rung 3`() {
        let terms = [said("a", .gotIt, day: 0, label: .terms), said("a", .gotIt, day: 1, label: .terms)]
        let idea = [said("a", .partly, day: 3, asked: "q", label: .idea), said("a", .partly, day: 8, asked: "r", label: .idea)]
        #expect(level(Ladder(terms + idea, calendar: utc), "a") == 3)
        #expect(level(Ladder(terms + [said("a", .gotIt, day: 3, asked: "q", label: .missing)], calendar: utc), "a") == 1)
        #expect(level(Ladder(terms + [idea[0], said("a", .gotIt, day: 8, asked: "r", label: .terms, caved: true)],
                             calendar: utc), "a") == 2)
    }

    @Test func `a faded memory shows one rung lower`() {
        let l = Ladder([said("a", .gotIt, day: 0), said("a", .gotIt, day: 1)], calendar: utc)
        let m = FSRS.review(nil, .gotIt, at: t0, card: "a")   // about 2.3 days of stability
        #expect(l.level("a", book: "b", memory: m, at: t0.addingTimeInterval(day)) == 2)
        #expect(l.level("a", book: "b", memory: m, at: t0.addingTimeInterval(30 * day)) == 1)
    }

    @Test func `a book whose first five land at the terms starts the rest there, until he struggles`() {
        let first = (1...5).map { said("c\($0)", $0 == 3 ? .partly : .gotIt, day: 0) }
        let l = Ladder(first, calendar: utc)
        #expect(level(l, "new") == 2)
        #expect(level(l, "new", book: "other") == 0)
        #expect(level(Ladder(first + [said("c6", .missed, day: 1)], calendar: utc), "new") == 0)
        // Where the book starts is given; a first answer there only checks it. A new case right stays at 2 until a
        // second one, and the idea alone takes it down to 1.
        let n = [said("n", .gotIt, day: 1, asked: "q"), said("i", .partly, day: 1, label: .idea)]
        #expect(level(Ladder(first + n, calendar: utc), "n") == 2)
        #expect(level(Ladder(first + n, calendar: utc), "i") == 1)
        #expect(level(Ladder(first + n + [said("n", .gotIt, day: 4, asked: "r")], calendar: utc), "n") == 3)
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

/// The event log, read for practice.
struct PracticeLogTests {
    /// A log in a file of its own, removed after the test.
    private func withLog(_ body: (EventLog) throws -> Void) rethrows {
        let url = FileManager.default.temporaryDirectory.appending(path: "events-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try body(EventLog(at: url))
    }

    private func aside(_ log: EventLog, _ book: String = "b", at: Date, missed: [String: [Int]]) {
        log.add(.setAside, book: book, at: nil, ref: "\(book)/Stocks", data: ["title": "Stocks", "missed": missed], time: at)
    }

    private func answer(_ log: EventLog, _ card: String, _ book: String = "b", at: Date, _ r: Rating = .partly) {
        log.add(.answered, book: book, at: nil, ref: card, seconds: 20, data: ["rating": r.rawValue], time: at)
    }

    private func read(_ log: EventLog, _ book: String = "b", from: Position, to: Position, seconds: Double, at: Date) {
        log.add(.read, book: book, at: from, seconds: seconds, data: ["to": [to.spine, to.offset]], time: at)
    }

    @Test func `the log gives back only the kinds asked for, in the order they came, and a book's asides alone`() {
        withLog { log in
            let p = Position(spine: 2, offset: 0)
            read(log, from: p, to: p, seconds: 60, at: t0)
            log.add(.highlighted, book: "b", at: p, ref: "H1", time: t0 + 1)
            log.add(.finishedSection, book: "b", at: p, data: ["entry": 3], time: t0 + 2)
            log.add(.recalled, book: "b", at: p, data: ["entry": 1], time: t0 + 3)
            read(log, "c", from: p, to: p, seconds: 60, at: t0 + 4)
            aside(log, at: t0 + 5, missed: ["q1": [2, 0]])
            aside(log, "c", at: t0 + 6, missed: ["q2": [2, 0]])
            #expect(log.events(book: "b").map(\.kind) == ["read", "highlighted", "finishedSection", "recalled", "setAside"])
            #expect(log.events(book: "b", kinds: [.recalled, .finishedSection]).map(\.kind) == ["finishedSection", "recalled"])
            #expect(log.reads(book: "b").count == 1)
            #expect(log.asides(book: "b").map(\.missed.keys.first) == ["q1"])
            #expect(log.asides().map(\.book) == ["b", "c"])
        }
    }

    @Test func `logging an answer or a chapter set aside marks what was read about practice out of date, and reading doesn't`() {
        withLog { log in
            let p = Position(spine: 0, offset: 0)
            #expect(log.answers().isEmpty)
            read(log, from: p, to: p, seconds: 60, at: t0)
            #expect(log.practiced == 0)
            answer(log, "q1", at: t0 + 1)
            #expect(log.practiced == 1)
            #expect(log.answers().map(\.card) == ["q1"])
            aside(log, at: t0 + 2, missed: ["q1": [0, 0]])
            #expect(log.practiced == 2)
            answer(log, "q2", at: t0 + 3)
            #expect(log.answers().map(\.card) == ["q1", "q2"])
        }
    }

    @Test func `an event the log couldn't take is reported lost`() {
        let log = EventLog(at: FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID())/events.sqlite"))
        #expect(!log.add(.read, book: "b", at: nil, seconds: 60))
        withLog { log in #expect(log.add(.read, book: "b", at: nil, seconds: 60)) }
    }

    @Test func `a log from before card ids carried their book is renamed to match the cards, once`() {
        let url = FileManager.default.temporaryDirectory.appending(path: "events-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let highlight = UUID().uuidString
        let old = EventLog(at: url)
        answer(old, "concept:2:100", at: t0)
        answer(old, "box:3:0", "c", at: t0 + 1)
        answer(old, highlight, at: t0 + 2)
        old.add(.tutored, book: "b", at: nil, ref: "concept:2:100", time: t0 + 3)
        aside(old, at: t0 + 4, missed: ["concept:2:100": [2, 100], highlight: [2, 400]])
        // Card ids name the book, so two books with an idea at the same place don't share one.
        let concept = Concept(name: "n", quote: "q", question: "?", spine: 2, offset: 100, passage: "p", section: "s", page: nil)
        let box = BoxedIdea(spine: 3, offset: 0, text: "t", lead: nil, section: "s", page: nil)
        let boxes = ["b", "c"].map { Deck.cards(book: $0, boxes: [box], highlights: [], chapter: { _ in "" })[0].id }
        #expect(boxes[0] != boxes[1])
        // Opened again, and again: the second finds nothing left to rename.
        for _ in 0..<2 {
            let log = EventLog(at: url)
            #expect(log.answers().map(\.card) == [concept.card(book: "b").id, boxes[1], highlight])
            #expect(log.tutored(book: "b").map(\.card) == [concept.card(book: "b").id])
            let a = log.asides(book: "b")
            #expect(a.map(\.title) == ["Stocks"])
            #expect(a.first?.missed == [concept.card(book: "b").id: Position(spine: 2, offset: 100),
                                        highlight: Position(spine: 2, offset: 400)])
        }
    }

    @Test func `a chapter set aside is kept only while it has questions not asked again, with the passages reread`() {
        withLog { log in
            let p = { (s: Int, o: Int) in Position(spine: s, offset: o) }
            read(log, from: p(2, 0), to: p(2, 10_000), seconds: 600, at: t0 - 600)
            answer(log, "q1", at: t0 - 1, .missed)
            aside(log, at: t0, missed: ["q1": [2, 1_000], "q2": [2, 9_000]])
            read(log, from: p(2, 500), to: p(2, 2_000), seconds: 120, at: t0 + 60)
            var r = EventLog.Rereads(log, book: "b", pdf: false)
            // The miss that set it aside isn't asking again; the reading before it doesn't count.
            #expect(r.asides.map { Set($0.missed.keys) } == [["q1", "q2"]])
            #expect(r.reread == [["q1"]])
            #expect(r.due(nil) == [p(2, 1_000)])
            // Pages turned faster than anyone reads, or read before the chapter was set aside, pass over nothing.
            r.read(Reading.Spell(from: p(2, 8_000), to: p(2, 9_500), seconds: 5, at: t0 + 200))
            r.read(Reading.Spell(from: p(2, 8_000), to: p(2, 9_500), seconds: 120, at: t0 - 100))
            #expect(r.due(nil) == [p(2, 1_000)])
            // Reading on, logged or still under way, passes over the second passage.
            let on = Reading.Spell(from: p(2, 8_000), to: p(2, 9_500), seconds: 120, at: t0 + 300)
            #expect(r.due(on) == [p(2, 1_000), p(2, 9_000)])
            r.read(on)
            #expect(r.due(nil) == [p(2, 1_000), p(2, 9_000)])
            // Asked again: the first is done with, and once both are, so is the chapter.
            answer(log, "q1", at: t0 + 400)
            #expect(r.practiced != log.practiced)
            r = EventLog.Rereads(log, book: "b", pdf: false)
            #expect(r.asides.map { Set($0.missed.keys) } == [["q2"]])
            #expect(r.due(on) == [p(2, 9_000)])
            answer(log, "q2", at: t0 + 500)
            r = EventLog.Rereads(log, book: "b", pdf: false)
            #expect(r.asides.isEmpty && r.reread.isEmpty)
            r.read(on)
            #expect(r.due(on).isEmpty)
        }
    }

    @Test func `what is kept in memory finds the same passages due as reading the whole log does`() {
        withLog { log in
            let p = { (s: Int, o: Int) in Position(spine: s, offset: o) }
            aside(log, at: t0, missed: ["q1": [2, 1_000], "q2": [3, 0]])
            aside(log, at: t0 + day, missed: ["q3": [5, 4_000]])
            answer(log, "q2", at: t0 + 10)
            var r = EventLog.Rereads(log, book: "b", pdf: false)
            for (i, s) in [(p(2, 0), p(2, 3_000)), (p(3, 0), p(3, 500)), (p(5, 3_000), p(5, 5_000))].enumerated() {
                let at = t0 + day * Double(i) + 60
                read(log, from: s.0, to: s.1, seconds: 120, at: at)
                r.read(Reading.Spell(from: s.0, to: s.1, seconds: 120, at: at))
            }
            let spells = log.reads(book: "b"), answers = log.answers()
            let whole = log.asides(book: "b").flatMap { $0.again($0.since(spells, pdf: false), answers: answers).values }
                .sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
            #expect(whole == [p(2, 1_000), p(5, 4_000)])
            #expect(r.due(nil) == whole)
            #expect(EventLog.Rereads(log, book: "b", pdf: false).due(nil) == whole)
        }
    }

    @Test func `going over a chapter asks what was never asked first, then what was answered longest ago, from that chapter only`() {
        let chunk = Chunk(key: "2:0", section: "Inference", passages: [Passage(spine: 2, start: 0, text: String(repeating: "x", count: 500), chapter: "", chapterKey: 1, page: nil)])
        let cards = [card("old", 2), card("new1", 2), card("older", 2), card("new2", 2), card("elsewhere", 3)]
        let got = Practice.drilled(cards, in: [chunk], last: ["old": t0, "older": t0 - day])
        #expect(got.map(\.id) == ["new1", "new2", "older", "old"])
        let many = (0..<9).map { card("n\($0)", 2) }
        #expect(Practice.drilled(many, in: [chunk], last: [:]).count == Practice.Drill.most)
    }

    @Test func `key ideas inside a question keep their place in it, and the question is drawn around them`() {
        func h(_ a: Int, _ b: Int, _ m: Meaning, _ s: Int = 1, to e: Int? = nil) -> Highlight { Highlight(spine: s, start: a, end: b, endSpine: e, text: "", meaning: m) }
        let q = h(10, 100, .question), k1 = h(20, 30, .key), k2 = h(90, 100, .key)
        #expect(q.holds(k1) && q.holds(k2) && !k1.holds(q))
        #expect(!q.holds(h(20, 30, .question)))   // the same meaning joins
        #expect(!q.holds(h(10, 100, .key)))       // the same words change colour
        #expect(!q.holds(h(5, 30, .key)))         // running over an edge joins
        #expect(q.around([k2, q, k1]).map { [$0.start, $0.end] } == [[10, 20], [30, 90]])
        // Over a page break in a PDF.
        let long = h(50, 40, .question, 1, to: 2)
        #expect(long.holds(h(5, 9, .key, 2)))
        #expect(long.around([h(5, 9, .key, 2)]).map { [$0.spine, $0.start, $0.endSpine ?? -1, $0.end] } == [[1, 50, 2, 5], [2, 9, -1, 40]])
    }
}
