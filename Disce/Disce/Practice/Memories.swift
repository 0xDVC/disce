import SwiftUI

/// What he recalled on a day, as a small hand of cards (Bencho's Card stack): it opens as a pile and fans out, each
/// card turning about one point below the hand, so travel, drop and tilt are one rotation. A card's meaning runs down
/// its left edge, the strip that shows when the next card covers the rest. The card under the pointer is drawn up
/// out of the hand along its own axis, without coming forward; a click opens its words in the book.
struct Memories: View {
    let date: Date
    let cards: [Card]
    let book: String
    let go: (Card) -> Void

    static let w = 136.0, h = 182.0, pivot = 228.0, arc = 34.0, deep = 5.0, lift = 18.0, most = 6
    /// Written down, not random: how far each card sits off its share of the arc, how late it leaves the pile, and
    /// how much livelier or heavier its spring is, so the cards don't all land on the same frame.
    static let seed: [(rot: Double, beat: Double, tune: Double)] = [
        (-0.62, 0.34, -0.22), (0.83, -0.47, 0.31), (-0.24, 0.71, -0.44),
        (0.47, -0.18, 0.58), (-0.91, 0.52, -0.36), (0.36, -0.66, 0.27),
    ]

    @State private var lit: Set<Int> = []
    @State private var near: Int?
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var hand: [Card] { Array(cards.prefix(Self.most)) }

    var body: some View {
        let n = hand.count
        let step = n > 1 ? Self.arc / Double(n - 1) : 0
        let anchor = UnitPoint(x: 0.5, y: (Self.h / 2 + Self.pivot) / Self.h)
        VStack(spacing: 4) {
            Text(Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            ZStack {
                ForEach(Array(hand.enumerated()), id: \.element.id) { i, c in
                    let centre = Double(i) - Double(n - 1) / 2, back = Double(n - 1 - i)
                    let open = lit.contains(i), s = Self.seed[i]
                    let rot = open ? centre * step + s.rot * 0.22 * step : centre * step * 0.4 + s.rot * 1.5
                    MemoryCard(card: c, book: book)
                        .offset(y: open && near == i ? -Self.lift : 0)
                        .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.32), value: near)
                        .scaleEffect(open ? 1 : 1 - back * 0.016)
                        .rotationEffect(.degrees(rot), anchor: anchor)
                        .offset(y: open ? 0 : -back * Self.deep)
                        .zIndex(Double(i))
                        .onHover { near = $0 ? i : (near == i ? nil : near) }
                        .onTapGesture { go(c) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { go(c) }
                }
            }
            .frame(width: 380, height: 286)
            if cards.count > Self.most {
                Text("and \(cards.count - Self.most) more").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 12).padding(.bottom, 8)
        .task { await fan(n) }
    }

    /// Out from the top of the pile down, so the card he can see leads.
    private func fan(_ n: Int) async {
        guard !reduce else { lit = Set(0..<n); return }
        Sound.fan.play()
        let order = (0..<n).map { (i: Int) -> (Int, Double) in
            let beat: Double = Self.seed[i].beat * 0.6
            return (i, max(0, 55 * (Double(n - 1 - i) + beat)))
        }.sorted { $0.1 < $1.1 }
        var at = 0.0
        for (i, when) in order {
            try? await Task.sleep(for: .milliseconds(Int(when - at)))
            at = when
            withAnimation(.spring(response: 0.42 * (1 - Self.seed[i].tune * 0.2), dampingFraction: 0.82)) { _ = lit.insert(i) }
        }
    }
}

/// One recalled idea as a card: where it is, then the book's words, with its meaning down the left edge.
private struct MemoryCard: View {
    let card: Card
    let book: String

    private var color: Color {
        if case .highlight(let m) = card.source { m.color } else { Meaning.key.color }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.book == book ? card.context : Library.shared.record(card.book)?.title ?? card.context)
                .font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(2)
            Text(card.answer).font(.system(size: 13, design: .serif)).lineSpacing(1).lineLimit(7)
            Spacer(minLength: 0)
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
        .frame(width: Memories.w, height: Memories.h, alignment: .topLeading)
        .background(alignment: .leading) { Rectangle().fill(color).frame(width: 4) }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        .help(card.answer)
    }
}
