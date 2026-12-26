import CoreGraphics

/// Where the margin ask stands beside the words it's about, in the page layer's coordinates. In the margin when the
/// window has one; in Two Pages the facing page is the margin, so his passage stays in view and the book never moves.
/// Otherwise under the words, or above them, or at the foot of the page when they fill it.
nonisolated struct AskPlace: Equatable {
    enum Side: Equatable { case right, left, below, above, foot }
    static let gap: CGFloat = 22, edge: CGFloat = 12, answerWidth: CGFloat = 384
    /// The page layer.
    var size: CGSize
    /// The height the title bar covers: 0 for a paged book, else `PageArea.bar`.
    var top: CGFloat
    /// The passage.
    var words: CGRect
    /// The left and right edges of the text column holding it.
    var column: ClosedRange<CGFloat>

    /// Worked out for the answer's width, so the glass doesn't change sides as it grows from field to answer.
    var side: Side {
        let need = Self.answerWidth + Self.gap + Self.edge
        if size.width - column.upperBound >= need { return .right }
        if column.lowerBound >= need { return .left }
        if below >= 270 { return .below }
        if above >= 270 { return .above }
        return .foot
    }

    private var below: CGFloat { size.height - words.maxY - 24 }
    private var above: CGFloat { words.minY - top - 24 }

    /// The glass at `glass`'s size. `reserve` is the height kept under it for the pebbles.
    func frame(_ glass: CGSize, reserve: CGFloat) -> CGRect {
        let (w, h) = (glass.width, glass.height)
        var x = words.minX, y: CGFloat
        switch side {
        case .right: x = column.upperBound + Self.gap; y = words.minY - 7
        case .left: x = column.lowerBound - Self.gap - w; y = words.minY - 7
        case .below: y = words.maxY + Self.edge
        case .above: y = words.minY - Self.edge - reserve - h
        case .foot: y = size.height - Self.edge - reserve - h
        }
        x = max(Self.edge, min(size.width - w - Self.edge, x))
        // Kept clear of the title bar first, then of the window's foot: a glass too tall for both hangs off the foot.
        y = max(top + 8, min(size.height - reserve - h - Self.edge, y))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The tallest the answer may grow: half the window or so, less what its side has room for.
    func maxHeight(reserve: CGFloat) -> CGFloat {
        let free: CGFloat = switch side {
        case .below: below
        case .above: above
        case .right, .left, .foot: size.height - top - 20
        }
        return max(110, min(size.height * 0.52, free - reserve))
    }

    /// The text column a book's words are in, as the page script lays it out: two columns with a 64 pt gap, each
    /// keeping a 24 pt strip clear at its right for the marks; one; or Scroll's measure, centred.
    static func bookColumn(words: CGRect, width: CGFloat, layout: ReaderSettings.Layout, type: Double) -> ClosedRange<CGFloat> {
        let gap: CGFloat = 64, strip: CGFloat = 24
        switch layout {
        case .two where width >= 700:
            let w = (width - gap) / 2
            let left: CGFloat = words.midX < w + gap / 2 ? 0 : w + gap
            return left...(left + w - strip)
        case .one, .two:
            return 0...(width - strip)
        case .scroll:
            let body = min(width, 36 * CGFloat(type) + 0.16 * width)
            let right = (width + body) / 2 - 0.08 * width
            return (width - right)...right
        }
    }
}
