/// Where something is in a book: a spine file and a character offset in it (EPUB), or a page index (PDF, offset 0).
public struct Position: Codable, Hashable, Comparable, Sendable {
    public var spine: Int
    public var offset: Int

    public init(spine: Int, offset: Int) {
        self.spine = spine
        self.offset = offset
    }

    /// Reading order.
    public static func < (a: Position, b: Position) -> Bool { (a.spine, a.offset) < (b.spine, b.offset) }
}
