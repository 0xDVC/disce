import SwiftUI
import UniformTypeIdentifiers

/// The library window: covers in a grid; drop an EPUB or PDF anywhere on it.
struct LibraryView: View {
    @State private var library = Library.shared
    @State private var dropping = false
    @Environment(\.openWindow) private var openWindow

    /// The books he has read in, last read first.
    private var read: [BookRecord] {
        library.books.filter { $0.opened != nil }.sorted { $0.opened! > $1.opened! }
    }

    var body: some View {
        Group {
            if library.books.isEmpty {
                ContentUnavailableView {
                    Label("Drop an EPUB or PDF here", systemImage: "books.vertical")
                } description: {
                    Text("Or open one with \u{2318}O.")
                }
            } else {
                ScrollView {
                    if !read.isEmpty {
                        OrbitShelf(books: read, cover: library.coverURL) { openWindow(value: $0) }
                            .padding(.top, 24)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 160), spacing: 28)], spacing: 32) {
                        ForEach(library.books) { book in
                            BookTile(book: book, cover: library.coverURL(book))
                                .onTapGesture(count: 2) { openWindow(value: book.id) }
                                .contextMenu {
                                    Button("Open") { openWindow(value: book.id) }
                                    Button("Remove from Library", role: .destructive) { library.remove(book.id) }
                                }
                                .transition(.scale(scale: 0.95).combined(with: .opacity))
                        }
                    }
                    .padding(32)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 380)
        .navigationTitle("Library")
        .quietTitle(Text("Library"))
        .boundless()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Practice") { Practice.begin { openWindow(value: $0) } }.help("Practice (\u{21E7}\u{2318}P)")
            }
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3).padding(8).allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropping)
        .dropDestination(for: URL.self) { urls, _ in
            library.add(urls)
            return true
        } isTargeted: { dropping = $0 }
        .alert("Can\u{2019}t Open Book", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK") { library.error = nil }
        } message: { Text(library.error ?? "") }
        .onAppear { library.opener = { openWindow(value: $0) } }
    }
}

struct BookTile: View {
    let book: BookRecord
    let cover: URL?
    var coverOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let cover, let image = NSImage(contentsOf: cover) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .overlay(Text(book.title).font(.system(size: 13, weight: .semibold, design: .serif)).multilineTextAlignment(.center).padding(10))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .frame(height: coverOnly ? nil : 200, alignment: .bottom)
            if !coverOnly {
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                Text(book.position == nil ? "New" : book.author).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            }
        }
        .contentShape(Rectangle())
    }
}

/// File > Open (\u{2318}O): the third way in, through the same import as drop and Open With.
struct OpenCommand: View {
    var body: some View {
        Button("Open\u{2026}") {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.epub, .pdf]
            panel.allowsMultipleSelection = true
            if panel.runModal() == .OK { Library.shared.add(panel.urls) }
        }
        .keyboardShortcut("o")
    }
}

/// Bencho's Orbit cards (bencho.dev) as a shelf: the books he has read stand round a band seen from the front, the
/// last one read facing him and its neighbours turning away, fading as they go edge-on. Swipe it round with two
/// fingers, drag it, or use the arrow keys; it settles on whichever book the throw would carry it to, with a tock
/// each time a book comes to the front. The front book's name sits under it. Click it (or press Return) to open it,
/// or click a side one to bring it round. With fewer books than the band holds, it stops at the ends with some give.
struct OrbitShelf: View {
    let books: [BookRecord]
    let cover: (BookRecord) -> URL?
    let open: (String) -> Void

    static let w = 176.0, h = 264.0, gap = 22.0, depth = 1300.0
    @State private var turn = 0.0
    @State private var held: Double?
    @State private var inside = false
    @State private var monitor: Any?
    @State private var swipe = Swipe()
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// Eleven places at least, so two books show each side of the front one.
    private var slots: Int { max(11, books.count) }
    private var radius: Double { (Self.w + Self.gap) * Double(slots) / (2 * .pi) }
    private var per: Double { 360 / Double(slots) }
    /// A full band goes round for ever; a part-full one has two ends.
    private var wraps: Bool { books.count >= slots }
    private var last: Double { Double(books.count - 1) * per }
    /// Degrees the band turns for a point of pointer travel: a book's width moves it one book.
    private var perPoint: Double { per / (Self.w + Self.gap) }
    private func front(_ t: Double) -> Int {
        let i = Int((t / per).rounded())
        return wraps ? ((i % books.count) + books.count) % books.count : min(books.count - 1, max(0, i))
    }

    var body: some View {
        let shown = books[front(turn)]
        VStack(spacing: 18) {
            band
            // The front book's name, and when he was last in it: what a click on it opens.
            VStack(spacing: 3) {
                Text(shown.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text([shown.author, shown.opened.map(Self.when), shown.progress.map(Self.read)].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: " \u{00B7} "))
                    .monospacedDigit()
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: Self.w * 2.4)
            .id(shown.id)
            .transition(.opacity)
            .animation(.easeOut(duration: 0.15), value: shown.id)
            .accessibilityHidden(true)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.return) { open(shown.id); return .handled }
        .onHover { inside = $0 }
        .onAppear { turn = 0; focused = true; listen() }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }

    private var band: some View {
        ZStack {
            ForEach(Array(books.enumerated()), id: \.element.id) { i, b in
                // The book's place on the band, nearest the front of its turns, as one angle.
                let a = wraps
                    ? ((Double(i) * per - turn).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180
                    : Double(i) * per - turn
                let r = a * .pi / 180
                let facing = cos(r)
                let z = radius * facing - radius * 0.35
                let k = Self.depth / (Self.depth - z)
                // Full until a book is a third of the way round, gone once it's edge-on.
                let f = min(1, max(0, (facing - 0.05) / 0.6))
                BookTile(book: b, cover: cover(b), coverOnly: true)
                    .frame(width: Self.w, height: Self.h)
                    // Turned a little less than their place on the band, so the outer pair still shows its cover.
                    .rotation3DEffect(.degrees(a * 0.7), axis: (0, 1, 0), perspective: 0.12)
                    .scaleEffect(k)
                    .offset(x: radius * sin(r) * k)
                    .opacity(f * f * (3 - 2 * f))
                    .zIndex(facing)
                    .allowsHitTesting(facing > 0.3)
                    .onTapGesture {
                        if front(turn) == i { open(b.id) } else { settle(to: turn + a) }
                    }
                    .accessibilityLabel(b.title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open(b.id) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.h * 1.08)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { g in
                if held == nil { held = turn }
                move(to: held! - g.translation.width * perPoint)
            }
            .onEnded { g in
                held = nil
                fling(-g.velocity.width)
            })
        .accessibilityElement(children: .contain)
    }

    /// Follows the pointer, past an end only with growing resistance.
    private func move(to t: Double) {
        let was = front(turn)
        turn = wraps ? t : Self.band(t, 0, last, give: per * 1.5)
        if front(turn) != was { Sound.tock.play() }
    }

    /// Where the throw would carry it, as a scroll decelerates, capped so one flick doesn't spin it into a blur.
    private func fling(_ v: Double) {
        let pts = max(-2000, min(2000, v))
        settle(to: turn + pts / 1000 * 0.998 / (1 - 0.998) * 0.25 * perPoint, thrown: true)
    }

    private func step(_ d: Int) { settle(to: (turn / per).rounded() * per + Double(d) * per) }

    /// Comes to rest with a book square to the front: critically damped after a key or a click, with a little give
    /// after a throw, since only a throw carries momentum.
    private func settle(to t: Double, thrown: Bool = false) {
        var target = (t / per).rounded() * per
        if !wraps { target = min(last, max(0, target)) }
        if front(target) != front(turn) { Sound.tock.play() }
        withAnimation(reduce ? .easeOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: thrown ? 0.8 : 1)) { turn = target }
    }

    /// Two-finger swipes on the trackpad turn the band 1:1 while the pointer is over it; a swipe that starts
    /// mostly up or down is left to the library's scroll.
    private func listen() {
        guard monitor == nil else { return }
        let swipe = swipe
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            // The system's own coast after a lift: the shelf has already thrown itself, so it ignores this.
            if e.momentumPhase != [] { return swipe.horizontal ? nil : e }
            guard e.phase != [] else { return e }
            if e.phase == .began || e.phase == .mayBegin {
                swipe.start()
                guard inside else { return e }
            }
            if swipe.axis == nil, abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) > 2 {
                swipe.axis = inside && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY)
            }
            guard swipe.horizontal else { return e }
            if e.phase == .changed {
                if held == nil { held = turn }
                swipe.travel -= e.scrollingDeltaX
                swipe.sample(e.scrollingDeltaX, at: e.timestamp)
                move(to: held! + swipe.travel * perPoint)
            } else if e.phase == .ended || e.phase == .cancelled {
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

    /// \u{201C}42%\u{201D}, as Books puts it; never 100% until the last page, and \u{201C}Finished\u{201D} there.
    static func read(_ p: Double) -> String {
        p >= 1 ? "Finished" : "\(min(99, max(1, Int(p * 100))))%"
    }

    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.relative(presentation: .named)).capitalized(with: .current)
    }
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
