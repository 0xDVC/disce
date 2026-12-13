import Foundation
import Testing
@testable import Disce

/// The check is all that stands between a figure the model wrote and the reader: it has to pass the hand-made figures
/// and catch the mistakes a written one makes.
@MainActor struct FigureTests {
    @Test(arguments: ["caravan", "diffie-hellman", "two-d-parity"])
    func `hand-made figures pass the check`(name: String) async {
        let script = FigureKit.example(name)
        #expect(!script.isEmpty)
        #expect(await FigureCheck.problems(script) == [])
    }

    @Test func `the check catches a hint at the right answer, a lost number, broken SVG, values in a heap and too many words`() async {
        let caravan = FigureKit.example("caravan")
        let broken = [
            caravan.replacingOccurrences(of: "right: 1,", with: "right: 0,"),
            caravan.replacingOccurrences(of: "return { h, svg: out }", with: "return { h, svg: out + `<circle r=\"${t / 0 - t / 0}\"/>` }"),
            caravan.replacingOccurrences(of: "return { h, svg: out }", with: "return { h, svg: out + '<g>' }"),
            caravan.replacingOccurrences(of: "return { h, svg: out }", with: "return { h, svg: out + P.chip(200, 100, 'L', 12000) + P.chip(215, 104, 'R', 10) }"),
            caravan.replacingOccurrences(of: "title: 'The caravan',", with: "title: 'The caravan of ten cars on the road',"),
        ]
        for script in broken {
            #expect(script != caravan)
            #expect(await !FigureCheck.problems(script).isEmpty)
        }
    }

    /// The look-back's pictures come from a web view with no window, which gets no animation frames: the run has to
    /// reach its end without them, or the model would be shown the question twice.
    @Test(arguments: zip(["caravan", "diffie-hellman"], ["At 10 min the last car leaves the first booth", "both get 2"]))
    func `the look-back sees a figure at its question and at its end`(name: String, end: String) async throws {
        let s = ShowMe(id: name, title: name, mechanism: name, opens: "", spine: 0, offset: 0, length: 0, quote: "", quoteSpine: 0,
                       quoteOffset: 0, page: nil, section: "", level: 1, script: FigureKit.example(name))
        let shots = try #require(await FigureShots.take(s))
        #expect(shots.done.contains(end))
        #expect(!shots.ask.contains(end))
        #expect(shots.run.count >= 3)
        #expect(shots.pictures.count == 2 && shots.pictures[0] != shots.pictures[1])
    }

    /// A mark beside the sentence a mechanism opens on reads as being about what came before it, and asks about what
    /// he hasn't read yet: it goes after the sentence the explanation ends on, and never before the opening one.
    @Test func `a figure's mark goes where its explanation ends, or at the section's end, never before it opens`() throws {
        let opens = "When a loss is detected, the sender halves its congestion window."
        let ends = "The rate traces a saw: a slow climb, then a sudden drop."
        let first = "TCP\u{2019}s sender watches for loss. " + opens + " It then grows the window again, one segment per round trip. " + ends
        let turn = "Nothing else about the connection changes.", last = "Only the sender keeps the window."
        let second = turn + " " + last
        let chunk = try #require(Chunk.cut([
            Passage(spine: 4, start: 0, text: first, chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "264"),
            Passage(spine: 5, start: 0, text: second, chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "265"),
        ]).first)
        func mark(_ after: String?) throws -> ShowMe.Spot? {
            var item: [String: Any] = ["mechanism": "Halving on loss", "opens": opens, "shape": "stepped", "changes": "When a loss happens"]
            item["after"] = after
            let data = try JSONSerialization.data(withJSONObject: ["figures": [item], "why": "It runs."])
            return try #require(FigureWriter.picks(data, in: chunk)?.picks.first).after
        }
        /// The mark lands after the sentence's last word, before or after its full stop: the page steps over the stop.
        func lands(_ s: ShowMe.Spot?, after sentence: String, in text: String, spine: Int) -> Bool {
            guard let s else { return false }
            let r = (text as NSString).range(of: sentence)
            return s.spine == spine && s.offset == r.location && (r.upperBound - 1...r.upperBound).contains(s.offset + s.length)
        }
        #expect(try lands(mark(ends), after: ends, in: first, spine: 4))
        #expect(try lands(mark(turn), after: turn, in: second, spine: 5))
        // Before the opening sentence, not in the section, or not given: after the section's last sentence.
        #expect(try lands(mark("TCP\u{2019}s sender watches for loss."), after: last, in: second, spine: 5))
        #expect(try lands(mark("A sentence the book doesn\u{2019}t have."), after: last, in: second, spine: 5))
        #expect(try lands(mark(nil), after: last, in: second, spine: 5))
    }

    /// Figures are written for the sections that start within reach of his section's start, not those that end within
    /// it, and always for the next section, however long his is.
    @Test func `figures are written for the sections that start within reach, and the next one at least`() {
        func chunks(_ sizes: [Int]) -> [Chunk] {
            sizes.enumerated().map { i, n in
                Chunk(key: "\(i):0", section: "\(i)", passages: [Passage(spine: i, start: 0, text: String(repeating: "x", count: n),
                                                                         chapter: "\(i)", chapterKey: i, page: nil)])
            }
        }
        func keys(_ s: ArraySlice<Chunk>) -> [String] { s.map(\.section) }
        // The fourth starts 19,500 characters on, inside the reach, though it ends past it; the fifth starts past it.
        #expect(keys(FigureWriter.within(chunks([9_000, 9_000, 1_500, 5_000, 100]), from: 0, reach: 20_000)) == ["0", "1", "2", "3"])
        #expect(keys(FigureWriter.within(chunks([30_000, 30_000, 30_000]), from: 0, reach: 20_000)) == ["0", "1"])
        #expect(keys(FigureWriter.within(chunks([30_000, 30_000, 30_000]), from: 2, reach: 20_000)) == ["2"])
        #expect(FigureWriter.within(chunks([100]), from: 1).isEmpty)
    }

    @Test func `figures ask easier after three first picks miss, and harder after three right`() {
        #expect(FigureWriter.level(book: "b", answers: [], picks: []) == 1)
        #expect(FigureWriter.level(book: "b", answers: [], picks: [true, false, false, false]) == 0)
        #expect(FigureWriter.level(book: "b", answers: [], picks: [false, true, true, true]) == 2)
        // Ideas he answered once, in the book's terms, pitch it at the terms though no rung is earned yet.
        let once = (1...3).map { EventLog.Answer(at: Date(timeIntervalSince1970: Double($0)), book: "b", card: "c\($0)",
                                                  rating: .gotIt, seconds: 0, help: .none, asked: nil, label: .terms) }
        #expect(FigureWriter.level(book: "b", answers: once, picks: []) == 2)
    }
}
