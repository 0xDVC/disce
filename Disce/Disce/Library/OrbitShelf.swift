import SwiftUI

/// Bencho's Orbit cards (bencho.dev) as a shelf: the books he has read stand round a band seen from the front, the
/// last one read facing him and its neighbours turning away, fading as they go edge-on. Swipe it round with two
/// fingers, drag it, or use the arrow keys; it settles on whichever book the throw would carry it to, at the speed it
/// was thrown, with a tock each time a book comes to the front. Fingers on the trackpad catch it mid-turn. The front
/// book's name sits under it. Click it (or press Return) to open it, or click a side one to bring it round. With
/// fewer books than the band holds, it stops at the ends with some give.
struct OrbitShelf: View {
    let books: [BookRecord]
    let cover: (BookRecord) -> URL?
    let open: (String) -> Void

    static let w = 176.0, h = 264.0, gap = 22.0, depth = 1300.0
    /// Points of pointer travel that turn the band one book.
    private static let pitch = w + gap
    /// Where the shelf rests, or is heading, in books: 2 has the third book square to the front.
    @State private var pos = 0.0
    /// The shelf on its way to `pos`, worked out for every frame, so it goes round the band and can be caught.
    @State private var glide: Glide?
    /// The book that was at the front when the shelf last came to rest, and its place then. When books start,
    /// finish or leave, the shelf keeps this book where it was; when it's the one that left, the book closing up
    /// into its place takes the front.
    @State private var anchor: (id: String, at: Int)?
    @State private var held: Double?
    @State private var monitor: Any?
    @State private var swipe = Swipe()
    @State private var spot = Spot()
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// Eleven places at least, so two books show each side of the front one.
    private var slots: Int { max(11, books.count) }
    private var radius: Double { (Self.w + Self.gap) * Double(slots) / (2 * .pi) }
    private var per: Double { 360 / Double(slots) }
    /// A full band goes round for ever; a part-full one has two ends.
    private var wraps: Bool { books.count >= slots }
    /// How far the anchor book has moved along the shelf since the shelf came to rest on it.
    private var shift: Double {
        guard let anchor else { return 0 }
        return Double(Self.rest(anchor.id, at: anchor.at, in: books.map(\.id)) - anchor.at)
    }
    private var rest: Double { pos + shift }
    private func shown(_ t: TimeInterval) -> Double { (glide?.at(t) ?? pos) + shift }
    private static var now: TimeInterval { Date.timeIntervalSinceReferenceDate }
    private func front(_ p: Double) -> Int {
        let i = Int(p.rounded()), n = books.count
        return wraps ? ((i % n) + n) % n : min(n - 1, max(0, i))
    }
    /// Book `i` as a place to turn to, the short way round.
    private func nearest(_ i: Int) -> Double {
        wraps ? rest + remainder(Double(i) - rest, Double(books.count)) : Double(i)
    }

    /// Where the book `id`, at `at` when the shelf came to rest, now stands among `ids`; once it's gone, the book
    /// that closed up into its place.
    static func rest(_ id: String, at: Int, in ids: [String]) -> Int { ids.firstIndex(of: id) ?? min(at, ids.count - 1) }

    /// Whether the shelf changing from `old` to `new` (ids, last read first) put a book he has just opened or
    /// started first, rather than the first one leaving.
    static func opened(_ old: [String], _ new: [String]) -> Bool {
        guard let first = new.first, let was = old.first else { return false }
        return first != was && (!old.contains(first) || new.contains(was))
    }

    var body: some View {
        let shown = books[front(rest)]
        VStack(spacing: 18) {
            band
            // The front book's name, and when he was last in it: what a click on it opens. The ⋯ ends the line under
            // it, after how far he's read, as Books sets it.
            VStack(spacing: 3) {
                Text(shown.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .help(shown.title)
                    .accessibilityHidden(true)
                HStack(spacing: 4) {
                    Text([shown.author, shown.opened.map(Self.when), Self.read(shown)].compactMap { $0 }.filter { !$0.isEmpty }
                            .joined(separator: " \u{00B7} "))
                        .monospacedDigit()
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityHidden(true)
                    MoreButton(book: shown, open: open)
                }
            }
            .frame(maxWidth: Self.w * 2.4)
            .id(shown.id)
            .transition(.opacity)
            .animation(.easeOut(duration: 0.15), value: shown.id)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.return) { open(shown.id); return .handled }
        .onAppear {
            pos = 0; glide = nil; anchor = books.first.map { ($0.id, 0) }
            focused = true; listen()
        }
        // A book starting, finishing or leaving: the shelf has already kept its front book in place and closed up
        // round it, and takes that as where it rests now. A book he has just opened comes round to the front, as
        // the last one read. The swipe listener keeps the shelf it was made with, so it's made anew.
        .onChange(of: books.map(\.id)) { old, new in
            if let a = anchor, !books.isEmpty {
                let s = shift, i = Self.rest(a.id, at: a.at, in: new)
                anchor = (books[i].id, i)
                pos += s
                glide = glide?.moved(s)
            }
            if Self.opened(old, new) { settle(to: nearest(0)) }
            listen()
        }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }

    private var band: some View {
        TimelineView(.animation(paused: glide == nil)) { ctx in
            let p = shown(ctx.date.timeIntervalSinceReferenceDate)
            ZStack {
                ForEach(Array(books.enumerated()), id: \.element.id) { i, b in
                    // The book's place on the band, nearest the front of its turns, as one angle.
                    let d = Double(i) - p
                    let a = (wraps ? remainder(d, Double(books.count)) : d) * per
                    let r = a * .pi / 180
                    // A part-full band has two ends: a book more than half a turn away is round the back, not beside
                    // the front one (ten books on eleven places would put the last at the first one's left).
                    let facing = wraps || abs(a) < 180 ? cos(r) : -1
                    let z = radius * facing - radius * 0.35
                    let k = Self.depth / (Self.depth - z)
                    // Full until a book is a third of the way round, gone once it's edge-on.
                    let f = min(1, max(0, (facing - 0.05) / 0.6))
                    BookTile(book: b, cover: cover(b), coverOnly: true, turn: a * 0.7)
                        .frame(width: Self.w, height: Self.h)
                        // Turned a little less than their place on the band, so the outer pair still shows its cover.
                        .rotation3DEffect(.degrees(a * 0.7), axis: (0, 1, 0), perspective: 0.12)
                        .scaleEffect(k)
                        .offset(x: radius * sin(r) * k)
                        .opacity(f * f * (3 - 2 * f))
                        .zIndex(facing)
                        .allowsHitTesting(facing > 0.3)
                        .onTapGesture {
                            if front(rest) == i { open(b.id) } else { settle(to: nearest(i)) }
                        }
                        .contextMenu { BookActions(book: b, open: open) }
                        .accessibilityLabel(b.title)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open(b.id) }
                }
            }
        }
        // The books either side of one that finished or left close up on the spring a turn uses.
        .animation(reduce ? nil : .spring(response: 0.45, dampingFraction: 1), value: books.map(\.id))
        .frame(maxWidth: .infinity)
        .frame(height: Self.h * 1.08)
        .contentShape(Rectangle())
        .background(SpotView(spot: spot))
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { g in
                if held == nil { held = catchUp() }
                move(to: held! - g.translation.width / Self.pitch)
            }
            .onEnded { g in
                held = nil
                fling(-g.velocity.width)
            })
        // A turn ends once its spring has settled; a new turn or a catch replaces it first.
        .task(id: glide?.start) {
            guard let g = glide else { return }
            try? await Task.sleep(for: .seconds(max(0, g.end - Self.now)))
            if !Task.isCancelled, glide?.start == g.start { glide = nil }
        }
        .accessibilityElement(children: .contain)
    }

    /// Stops the shelf where it is now, mid-turn or not, and says where that is.
    private func catchUp() -> Double {
        let p = shown(Self.now)
        glide = nil
        pos = p - shift
        return p
    }

    /// Follows the pointer, past an end only with growing resistance.
    private func move(to t: Double) {
        let was = front(rest)
        pos = (wraps ? t : Self.band(t, 0, Double(books.count - 1), give: 1.5)) - shift
        if front(rest) != was { Sound.tock.play() }
    }

    /// Where the throw would carry it, as a scroll decelerates, capped so one flick doesn't spin it into a blur. It
    /// leaves the fingers at their speed.
    private func fling(_ v: Double) {
        let pts = max(-2000, min(2000, v))
        settle(to: shown(Self.now) + pts / 1000 * 0.998 / (1 - 0.998) * 0.25 / Self.pitch, speed: pts / Self.pitch, thrown: true)
    }

    /// A key turns one book on from where the shelf is heading, so pressing again mid-turn carries straight on.
    private func step(_ d: Int) { settle(to: rest.rounded() + Double(d)) }

    /// Comes to rest with a book square to the front, from wherever and however fast it's moving now: critically
    /// damped after a key or a click, with a little give after a throw, since only a throw carries momentum.
    private func settle(to t: Double, speed: Double? = nil, thrown: Bool = false) {
        guard !books.isEmpty else { return }
        let now = Self.now, from = shown(now)
        let v = speed ?? glide?.speed(now) ?? 0
        var target = t.rounded()
        if !wraps { target = min(Double(books.count - 1), max(0, target)) }
        if front(target) != front(rest) { Sound.tock.play() }
        let i = front(target)
        anchor = (books[i].id, i)
        pos = target
        glide = reduce || (from == target && v == 0) ? nil
            : Glide(from: from, to: target, v: v, start: now, spring: Spring(response: 0.45, dampingRatio: thrown ? 0.8 : 1))
    }

    /// Whether a swipe is over the band, in the band's own window: a book's window opened over the shelf keeps its
    /// own swipes.
    private func over(_ e: NSEvent) -> Bool {
        guard let w = spot.window, e.window === w else { return false }
        return spot.bounds.contains(spot.convert(e.locationInWindow, from: nil))
    }

    /// Two-finger swipes on the trackpad turn the band 1:1 while the pointer is over it; a swipe that starts
    /// mostly up or down is left to the library's scroll. Fingers set down on a turning shelf stop it; lifted
    /// without swiping, it settles on the nearest book.
    private func listen() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        let swipe = swipe
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            // The system's own coast after a lift: the shelf has already thrown itself, so it ignores this.
            if e.momentumPhase != [] { return swipe.horizontal ? nil : e }
            guard e.phase != [] else { return e }
            if e.phase == .began || e.phase == .mayBegin {
                swipe.start()
                guard over(e) else { return e }
                if glide != nil, held == nil { held = catchUp() }
            }
            if swipe.axis == nil, abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) > 2 {
                swipe.axis = over(e) && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY)
            }
            let lifted = e.phase == .ended || e.phase == .cancelled
            guard swipe.horizontal else {
                if lifted, held != nil { held = nil; settle(to: rest) }
                return e
            }
            if e.phase == .changed {
                if held == nil { held = catchUp() }
                swipe.travel -= e.scrollingDeltaX
                swipe.sample(e.scrollingDeltaX, at: e.timestamp)
                move(to: held! + swipe.travel / Self.pitch)
            } else if lifted {
                held = nil
                fling(swipe.velocity)
            }
            return nil
        }
    }

    /// Rubber-banding past an end: the further out, the less it follows.
    static func band(_ t: Double, _ lo: Double, _ hi: Double, give: Double) -> Double {
        func rubber(_ x: Double) -> Double { x * give * 0.55 / (give + 0.55 * abs(x)) }
        return t < lo ? lo + rubber(t - lo) : t > hi ? hi + rubber(t - hi) : t
    }

    /// \u{201C}42%\u{201D}, as Books puts it, and \u{201C}Finished\u{201D} once the book is: a paper finished at its
    /// references, or a PDF whose last spread starts a page before its end, is finished short of 100%, and a book
    /// put back among those he's reading says 99% at most.
    static func read(_ b: BookRecord) -> String? {
        if b.finished != nil { return "Finished" }
        return b.progress.map { "\(min(99, max(1, Int($0 * 100))))%" }
    }

    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.relative(presentation: .named)).capitalized(with: .current)
    }
}

/// The shelf moving to rest on a spring, worked out for any moment, so it can be drawn, or caught, at any frame.
private struct Glide {
    var from: Double, to: Double
    let v: Double, start: TimeInterval, spring: Spring
    func at(_ t: TimeInterval) -> Double { from + spring.value(target: to - from, initialVelocity: v, time: max(0, t - start)) }
    func speed(_ t: TimeInterval) -> Double { spring.velocity(target: to - from, initialVelocity: v, time: max(0, t - start)) }
    var end: TimeInterval { start + spring.settlingDuration(target: to - from, initialVelocity: v, epsilon: 0.002) }
    func moved(_ d: Double) -> Glide { var g = self; g.from += d; g.to += d; return g }
}

/// An empty view behind the band that clicks pass through: where the band is, and in which window.
private final class Spot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct SpotView: NSViewRepresentable {
    let spot: Spot
    func makeNSView(context: Context) -> Spot { spot }
    func updateNSView(_ view: Spot, context: Context) {}
}

/// One two-finger swipe over the shelf: which way it went, how far, and how fast at the lift.
private final class Swipe {
    var axis: Bool?
    var travel = 0.0
    private var samples: [(t: Double, dx: Double)] = []
    var horizontal: Bool { axis == true }

    func start() { axis = nil; travel = 0; samples = [] }

    func sample(_ dx: Double, at t: Double) {
        samples.append((t, dx))
        samples.removeAll { t - $0.t > 0.08 }
    }

    /// Points a second over the last few events, in the band's direction.
    var velocity: Double {
        guard let first = samples.first, let last = samples.last, last.t > first.t else { return 0 }
        return -samples.dropFirst().reduce(0) { $0 + $1.dx } / (last.t - first.t)
    }
}
