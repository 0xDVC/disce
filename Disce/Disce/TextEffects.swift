import SwiftUI

/// Bencho's Text rise (bencho.dev), as one wave: the book's words come up out of a soft blur, down the passage mostly
/// and along each line a little, so the eye sees a sweep rather than a sequence. Eased out, never sprung: text that
/// overshoots its line reads as a glitch.
nonisolated private struct Rise: TextRenderer {
    static let sweep = 0.7, each = 0.9
    static var total: Double { sweep + each }
    var elapsed: Double
    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        guard elapsed < Self.total else { for line in layout { ctx.draw(line) }; return }
        let box = layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
        let w = max(box.width, 1), h = max(box.height, 1)
        func at(_ r: CGRect) -> Double { Double((r.midY - box.minY) / h) * 0.7 + Double((r.midX - box.minX) / w) * 0.3 }
        let glyphs = layout.flatMap { $0 }.flatMap { $0 }
        let first = glyphs.map { at($0.typographicBounds.rect) }.min() ?? 0
        for g in glyphs {
            let r = g.typographicBounds.rect
            let p = min(max((elapsed - (at(r) - first) * Self.sweep) / Self.each, 0), 1)
            let e = p >= 1 ? 1 : 1 - pow(2, -10 * p)
            var c = ctx
            c.opacity = e
            if e < 0.99 { c.addFilter(.blur(radius: 8 * (1 - e))) }
            c.translateBy(x: 0, y: r.height * 0.3 * (1 - e))
            c.draw(g)
        }
    }
}

/// A band of light passing over waiting text, so a few seconds of waiting reads as work going on, not a freeze.
/// It stops the moment the text goes; with Reduce Motion the text stays still.
struct Shimmer: ViewModifier {
    @State private var t: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduce {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .primary.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5)
                            .offset(x: (t * 1.5 - 0.5) * g.size.width)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { t = 1 } }
    }
}

extension View {
    /// A line that says what is being waited for.
    func waiting() -> some View { font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer()) }
}

/// Plays the rise once, as the words arrive; Reduce Motion shows them at once.
struct Rising: ViewModifier {
    @State private var elapsed = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .textRenderer(Rise(elapsed: reduce ? Rise.total : elapsed))
            .onAppear { withAnimation(.linear(duration: Rise.total)) { elapsed = Rise.total } }
    }
}

/// A blur for what is on its way in or out, so it softens instead of leaving as a sharp copy of itself.
struct Blurred: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}
