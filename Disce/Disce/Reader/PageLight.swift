import SwiftUI

/// Light laid on the book's own lines, under the ask glass. While the book reads the words he asked about, a coral
/// band passes along each line in turn; a page link under an answer washes the words it rests on in Key Idea yellow.
/// Each line grows 3 pt at the sides and 1 pt above and below, as a highlight does. It takes no clicks.
struct PageLight: View {
    enum Kind { case reading, quote }
    let lines: [CGRect]
    let kind: Kind
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Group {
            if kind == .reading, !reduce {
                TimelineView(.animation) { t in boxes { i, w in sweep(i, w, at: t.date) } }
            } else {
                boxes { _, _ in kind == .quote ? Meaning.key.color.opacity(0.38) : Color.coral.opacity(0.14) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func boxes<S: View>(@ViewBuilder _ fill: @escaping (Int, CGFloat) -> S) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(lines.enumerated()), id: \.offset) { i, r in
                let box = r.insetBy(dx: -3, dy: -1)
                fill(i, box.width)
                    .frame(width: box.width, height: box.height)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .position(x: box.midX, y: box.midY)
            }
        }
    }

    /// A band 45% of the line wide, coral at its middle, crossing the line in 1.25 s, each line 0.12 s after the last.
    private func sweep(_ i: Int, _ width: CGFloat, at now: Date) -> some View {
        let k = AskTiming.k, t = now.timeIntervalSince(start) - Double(i) * 0.12 * k
        let band = width * 0.45
        // From its right edge at the line's start to its left edge past the line's end, as the design's background runs.
        let phase = t < 0 ? 0 : t.truncatingRemainder(dividingBy: 1.25 * k) / (1.25 * k)
        let x = -0.495 * width + phase * 1.54 * width
        return LinearGradient(colors: [.clear, Color.coral.opacity(0.42), .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: band)
            .offset(x: x)
            .frame(width: width, alignment: .leading)
            .opacity(t < 0 ? 0 : 1)
    }
}

/// The light that turns round the glass while an answer is on its way: 1.6 pt, once round every 1.7 s.
struct GlassEdgeLight: View {
    let corner: CGFloat
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation) { t in
            let turn = t.date.timeIntervalSince(start) / (1.7 * AskTiming.k)
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(AngularGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .clear, location: 0.52),
                    .init(color: Color(red: 1, green: 0.851, blue: 0.659), location: 0.66),
                    .init(color: .coral, location: 0.78),
                    .init(color: Color(red: 1, green: 0.608, blue: 0.706), location: 0.88),
                    .init(color: .clear, location: 0.97), .init(color: .clear, location: 1),
                ], center: .center, angle: .degrees(turn.truncatingRemainder(dividingBy: 1) * 360 - 90)), lineWidth: 1.6)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Debug builds take `DISCE_ASK_SLOW=5` to slow every movement of the margin ask, to compare with the design in slow motion.
enum AskTiming {
    static let k: Double = {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["DISCE_ASK_SLOW"], let k = Double(s), k > 0 { return k }
        #endif
        return 1
    }()
}
