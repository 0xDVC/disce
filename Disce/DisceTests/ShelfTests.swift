import Testing
@testable import Disce

/// Which book faces him after the turning shelf changes. Ids are last read first.
struct ShelfTests {
    @Test func theFrontBookKeepsItsPlaceWhenAnotherLeaves() {
        // "c" was at the front, third on the shelf; "a" finishing moves it to second.
        #expect(OrbitShelf.rest("c", at: 2, in: ["b", "c", "d"]) == 1)
        #expect(OrbitShelf.rest("b", at: 1, in: ["a", "b", "c"]) == 1)
    }

    @Test func theNextBookClosesUpWhenTheFrontOneLeaves() {
        #expect(OrbitShelf.rest("c", at: 2, in: ["a", "b", "d"]) == 2)
        // The last book leaving: the one before it comes round.
        #expect(OrbitShelf.rest("d", at: 3, in: ["a", "b", "c"]) == 2)
    }

    @Test func aBookJustOpenedComesToTheFront() {
        #expect(OrbitShelf.opened(["a", "b", "c", "d"], ["c", "a", "b", "d"]))
        #expect(OrbitShelf.opened(["a", "b", "c", "d"], ["e", "a", "b", "c", "d"]))
        // The first book finishing isn't an opening, nor is another one leaving.
        #expect(!OrbitShelf.opened(["a", "b", "c", "d"], ["b", "c", "d"]))
        #expect(!OrbitShelf.opened(["a", "b", "c", "d"], ["a", "b", "d"]))
    }
}
