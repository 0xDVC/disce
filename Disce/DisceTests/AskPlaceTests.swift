import CoreGraphics
import Testing
@testable import Disce

struct AskPlaceTests {
    private func place(_ x: CGFloat, y: CGFloat = 300, layout: ReaderSettings.Layout = .two) -> AskPlace {
        let words = CGRect(x: x, y: y, width: 200, height: 20)
        return AskPlace(size: CGSize(width: 900, height: 700), top: 0, words: words,
                        column: AskPlace.bookColumn(words: words, width: 900, layout: layout, type: 17))
    }

    @Test func theFacingPageIsTheMargin() {
        #expect(place(40).column == 0...394)
        #expect(place(40).side == .right)
        #expect(place(40).frame(CGSize(width: 300, height: 44), reserve: 119) == CGRect(x: 416, y: 293, width: 300, height: 44))
        #expect(place(500).column == 482...876)
        #expect(place(500).side == .left)
        #expect(place(500).frame(CGSize(width: 384, height: 200), reserve: 41).maxX == 460)
        // Low on the page it grows up and stays inside.
        #expect(place(40, y: 660).frame(CGSize(width: 384, height: 300), reserve: 41).maxY == 647)
    }

    @Test func singlePageOpensUnderTheWordsThenAboveThem() {
        func one(_ y: CGFloat) -> AskPlace { place(700, y: y, layout: .one) }
        #expect(one(100).side == .below)
        #expect(one(100).frame(CGSize(width: 384, height: 200), reserve: 41) == CGRect(x: 504, y: 132, width: 384, height: 200))
        #expect(one(600).side == .above)
        #expect(one(600).frame(CGSize(width: 384, height: 200), reserve: 41).maxY == 547)
    }

    @Test func wordsFillingThePageStandItAtTheFoot() {
        let p = AskPlace(size: CGSize(width: 600, height: 500), top: 52, words: CGRect(x: 0, y: 60, width: 560, height: 420), column: 0...576)
        #expect(p.side == .foot)
        #expect(p.frame(CGSize(width: 384, height: 200), reserve: 41).maxY == 447)
    }

    @Test func aWideScrollHasAMarginOfItsOwn() {
        let c = AskPlace.bookColumn(words: .zero, width: 1500, layout: .scroll, type: 17)
        #expect(abs(c.lowerBound - 444) < 0.01 && abs(c.upperBound - 1056) < 0.01)
    }
}
