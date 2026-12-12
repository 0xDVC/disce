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

    @Test func `figures ask easier after three first picks miss, and harder after three right`() {
        #expect(FigureWriter.level(book: "b", answers: [], picks: []) == 1)
        #expect(FigureWriter.level(book: "b", answers: [], picks: [true, false, false, false]) == 0)
        #expect(FigureWriter.level(book: "b", answers: [], picks: [false, true, true, true]) == 2)
    }
}
