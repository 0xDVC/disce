import SwiftUI

extension View {
    /// A cover drawn as a book, the way Books draws one: the spine's crease down the left edge, square corners at the
    /// spine and slightly rounded ones at the fore-edge, a hairline so a white cover still has an edge, and two
    /// shadows, one tight where it touches the page and one soft below.
    func bookCover(turn: Double = 0) -> some View { modifier(BookCover(turn: turn)) }
}

private struct BookCover: ViewModifier {
    var turn = 0.0
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private static let shape = UnevenRoundedRectangle(topLeadingRadius: 1.5, bottomLeadingRadius: 1.5,
                                                       bottomTrailingRadius: 4, topTrailingRadius: 4, style: .continuous)

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { g in
                    // The crease: dark at the hinge, a thin catch of light, a shallow dip, then the flat board.
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.28), location: 0),
                        .init(color: .black.opacity(0.06), location: 0.022),
                        .init(color: .white.opacity(0.22), location: 0.036),
                        .init(color: .white.opacity(0.04), location: 0.055),
                        .init(color: .black.opacity(0.10), location: 0.07),
                        .init(color: .clear, location: 0.12),
                    ], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width)
                }
                .allowsHitTesting(false)
            }
            // Light falls from above: the top of the board a touch brighter than the foot.
            .overlay(LinearGradient(colors: [.white.opacity(0.06), .clear, .black.opacity(0.05)],
                                    startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
            .overlay { if turn != 0 { sheen.allowsHitTesting(false) } }
            .clipShape(Self.shape)
            .overlay(Self.shape.strokeBorder(.black.opacity(0.1), lineWidth: 0.5))
            .overlay { if turn != 0 { GeometryReader { g in edge(content, g.size) }.allowsHitTesting(false) } }
            .shadow(color: .black.opacity(0.16), radius: 1.5, x: 0, y: 1)
            // The soft one is cast: as the book turns it falls behind its far edge, and spreads and pales as it
            // lengthens. The tight one stays where the book touches.
            .shadow(color: .black.opacity(0.18 + min(0.08, abs(turn) * 0.002)), radius: 12 + abs(turn) * 0.2,
                    x: turn * 0.9, y: 8)
    }
}

extension BookCover {
    /// The book's thickness, as a share of its height: a technical book's, about three centimetres on twenty-three,
    /// drawn a little thinner so the shelf reads as books rather than boxes.
    private static let thickness = 0.08

    /// The light from above the window caught on the board: a soft band that slides across the cover as the book
    /// turns, and fades in as it leaves the front, so the book at rest looks as Books draws it.
    private var sheen: some View {
        GeometryReader { g in
            let c = 0.5 - turn / 50
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .white.opacity(0.75), location: 0.5),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: g.size.width * 0.55, height: g.size.height * 1.3)
            .rotationEffect(.degrees(12))
            .position(x: g.size.width * c, y: g.size.height / 2)
            .opacity((dark ? 0.12 : 0.18) * min(1, abs(turn) / 15))
            .blendMode(.screen)
        }
    }

    /// The side a turned book shows, drawn beside the cover in its own plane and narrowed to how much of that side
    /// the turn brings round: the page edges on a book turned left, whose fore-edge comes towards him, the spine on
    /// one turned right. It tapers towards its far edge, which lies deeper in the book.
    @ViewBuilder private func edge(_ content: Content, _ size: CGSize) -> some View {
        let r = min(abs(turn), 70) * .pi / 180
        let w = size.height * Self.thickness * tan(r)
        let pages = turn < 0
        Group {
            if pages {
                Pages(dark: dark)
            } else {
                // The cover's own art at its spine edge, stretched round the spine, which faces away from the light.
                content.frame(width: size.width, height: size.height)
                    .scaleEffect(x: max(1, w / (size.width * 0.03)), y: 1, anchor: .leading)
                    .frame(width: w, height: size.height, alignment: .leading)
                    .overlay(LinearGradient(stops: [
                        .init(color: .black.opacity(0.5), location: 0),
                        .init(color: .black.opacity(0.22), location: 0.55),
                        .init(color: .black.opacity(0.32), location: 1),
                    ], startPoint: .leading, endPoint: .trailing))
            }
        }
        .frame(width: w, height: size.height)
        // The boards stand proud of the pages by a few millimetres; the spine runs their full height.
        .clipShape(Taper(far: pages ? .trailing : .leading, near: pages ? 2 : 0, inset: pages ? 3.5 : 0.5))
        .offset(x: pages ? size.width : -w)
    }
}

/// The fore-edge of a book block: paper, ruled with the edges of its leaves, a touch darker at the back board.
private struct Pages: View {
    let dark: Bool
    var body: some View {
        Canvas { c, size in
            // Paper in the room's light: cream in Light Mode, a warm grey in a dark room.
            let paper = dark ? Color(red: 0.6, green: 0.57, blue: 0.53) : Color(red: 0.93, green: 0.91, blue: 0.86)
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
            var y = 0.0, n = 0
            while y < size.height {
                let a = [0.05, 0.09, 0.03, 0.07, 0.04][n % 5]
                c.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.black.opacity(a)))
                y += 1.1; n += 1
            }
        }
        .overlay(LinearGradient(colors: [.black.opacity(0.04), .black.opacity(0.16)], startPoint: .leading, endPoint: .trailing))
        // The back board, seen edge-on, closes the block.
        .overlay(alignment: .trailing) { Rectangle().fill(.black.opacity(0.55)).frame(width: 1.2) }
    }
}

/// A side of the book in perspective: shorter than the cover by `near` top and bottom where it meets it, and by
/// `inset` at its far edge, which lies deeper.
nonisolated private struct Taper: Shape {
    let far: HorizontalEdge
    let near: Double
    let inset: Double
    func path(in r: CGRect) -> Path {
        let (x0, x1) = far == .trailing ? (r.minX, r.maxX) : (r.maxX, r.minX)
        return Path { p in
            p.move(to: CGPoint(x: x0, y: r.minY + near))
            p.addLine(to: CGPoint(x: x1, y: r.minY + inset))
            p.addLine(to: CGPoint(x: x1, y: r.maxY - inset))
            p.addLine(to: CGPoint(x: x0, y: r.maxY - near))
            p.closeSubpath()
        }
    }
}
