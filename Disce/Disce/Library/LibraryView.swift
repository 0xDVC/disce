import SwiftUI
import UniformTypeIdentifiers

/// The library window: the books he's reading on the turning shelf, then the rest on named shelves below, each book
/// in one place only. Drop an EPUB or PDF anywhere on it.
struct LibraryView: View {
    @State private var library = Library.shared
    @State private var dropping = false
    /// The empty shelf has arrived: its four lines rise in one after another, once.
    @State private var settled = false
    /// The shelf is scrolled to its top. Scrolled down, the covers pass under the title band, so the title steps away.
    @State private var atTop = true
    @Environment(\.openWindow) private var openWindow

    private var adding: Bool { library.importing > 0 }

    /// The books he's in the middle of, last read first.
    private var reading: [BookRecord] {
        library.books.filter { $0.opened != nil && $0.finished == nil }.sorted { $0.opened! > $1.opened! }
    }
    /// Last finished first.
    private var done: [BookRecord] {
        library.books.compactMap { b in b.finished.map { (b, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }
    /// Added but never opened, newest first.
    private var unopened: [BookRecord] {
        library.books.filter { $0.opened == nil && $0.finished == nil }.sorted { $0.added > $1.added }
    }

    var body: some View {
        Group {
            if library.books.isEmpty {
                empty
            } else {
                ScrollView {
                    if !reading.isEmpty {
                        OrbitShelf(books: reading, cover: library.coverURL) { openWindow(value: $0) }
                            .padding(.top, 24)
                    }
                    VStack(alignment: .leading, spacing: 44) {
                        shelf("Not Started", unopened)
                        shelf("Finished", done)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, reading.isEmpty ? 40 : 52)
                    .padding(.bottom, 40)
                }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 8 } action: { atTop = $1 }
            }
        }
        // The whole window, so the title sits in the title bar's band and a drop lands anywhere.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 520, minHeight: 380)
        .navigationTitle("Library")
        .quietTitle(Text("Library"), shown: atTop || library.books.isEmpty)
        .boundless()
        .toolbar {
            // Practice asks about what he has read: until a book has been opened, there's nothing to ask.
            if library.books.contains(where: { $0.opened != nil }) {
                ToolbarItem(placement: .primaryAction) {
                    Button("Practice") { Practice.begin { openWindow(value: $0) } }.help("Practice (\u{21E7}\u{2318}P)")
                }
            }
        }
        .overlay {
            if dropping {
                // Concentric with the window's corner, 8pt in from its edge.
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.coral.opacity(0.85), lineWidth: 2).padding(8).allowsHitTesting(false)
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

    /// No books yet: one thing to do, said once, with a button for it. The window is the drop target; while a file is
    /// held over it, the shelf answers before it lands.
    private var empty: some View {
        VStack(spacing: 0) {
            Image(systemName: "books.vertical")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(dropping || adding ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                // While the book is read in, the shelf breathes: the system's own sign of work under way.
                .symbolEffect(.pulse, isActive: adding)
                .scaleEffect(dropping ? 1.08 : 1)
                .animation(.spring(duration: 0.3, bounce: 0), value: dropping)
                .frame(height: 56)
                .modifier(Arrive(on: settled, delay: 0))
            // The title answers the file held over the window; the swap blurs through, so it reads as one line changing.
            Text(dropping ? "Drop to Add" : adding ? "Adding Book\u{2026}" : "Add a Book")
                .font(.system(size: 22, weight: .semibold))
                .tracking(-0.3)
                .id(dropping ? 1 : adding ? 2 : 0)
                .transition(.opacity.combined(with: .modifier(active: Blurred(radius: 3), identity: Blurred(radius: 0))))
                .padding(.top, 18)
                .modifier(Arrive(on: settled, delay: 0.05))
            Text("Drop an EPUB or PDF anywhere in this window.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
                .modifier(Arrive(on: settled, delay: 0.09))
            Button { OpenCommand.choose() } label: {
                Text("Choose a Book\u{2026}").frame(minWidth: 132).foregroundStyle(.white)
            }
            .buttonStyle(.glassProminent).tint(.coralFill)
            .controlSize(.large).buttonBorderShape(.capsule)
            // No ring on arrival: \u{2318}O and Return already reach it.
            .focusEffectDisabled()
            .keyboardShortcut(.defaultAction)
            .padding(.top, 22)
            .opacity(dropping || adding ? 0 : 1)
            .modifier(Arrive(on: settled, delay: 0.12))
        }
        // In fast, out faster: a file held over the window gets its answer at once.
        .animation(.easeOut(duration: dropping ? 0.18 : 0.12), value: dropping)
        .animation(.easeOut(duration: 0.18), value: adding)
        // A touch above centre, where the eye rests in an empty window.
        .padding(.bottom, 40)
        .onAppear { settled = true }
    }

    /// A named shelf, as Books heads its rows: the name in the reading face, its count quiet beside it, then the
    /// covers standing on one line. An empty shelf isn't shown.
    @ViewBuilder private func shelf(_ name: String, _ books: [BookRecord]) -> some View {
        if !books.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(.system(size: 22, design: .serif)).tracking(-0.2)
                    Text("\(books.count)").font(.system(size: 13)).foregroundStyle(.tertiary).monospacedDigit()
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 140), spacing: 32, alignment: .top)],
                          alignment: .leading, spacing: 32) {
                    ForEach(books) { book in
                        BookTile(book: book, cover: library.coverURL(book)) { openWindow(value: $0) }
                            .onTapGesture(count: 2) { openWindow(value: book.id) }
                            .contextMenu { BookActions(book: book) { openWindow(value: $0) } }
                            .transition(.scale(scale: 0.95).combined(with: .opacity))
                    }
                }
            }
        }
    }
}

struct BookTile: View {
    let book: BookRecord
    let cover: URL?
    var coverOnly = false
    /// Given, the name gets a ⋯ beside it with what can be done with the book: right-clicking is never the only way.
    var open: ((String) -> Void)?

    /// "New" until opened, then how far he read, or "Finished".
    private var status: String {
        guard book.opened != nil || book.finished != nil else { return "New" }
        return OrbitShelf.read(book) ?? ""
    }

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
            .bookCover()
            .frame(height: coverOnly ? nil : 200, alignment: .bottom)
            if !coverOnly {
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                    // Under the name, as Books sets it: how far he got, then the ⋯ at the line's end.
                    // A long name gives way before the status does.
                    HStack(spacing: 0) {
                        Text(book.author).lineLimit(1)
                        if !status.isEmpty {
                            Text((book.author.isEmpty ? "" : " \u{00B7} ") + status).fixedSize().layoutPriority(1)
                        }
                        Spacer(minLength: 4)
                        if let open { MoreButton(book: book, open: open) }
                    }
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

/// What can be done with a book, the same from its right-click menu and its ⋯ button.
struct BookActions: View {
    let book: BookRecord
    let open: (String) -> Void

    var body: some View {
        Button("Open") { open(book.id) }
        Button(book.finished == nil ? "Mark as Finished" : "Mark as Still Reading") {
            withAnimation(.smooth(duration: 0.3)) { Library.shared.setFinished(book.id, book.finished == nil) }
        }
        Divider()
        Button("Remove from Library", role: .destructive) { Library.shared.remove(book.id) }
    }
}

/// A quiet ⋯ beside a book's name that opens `BookActions` as a menu.
struct MoreButton: View {
    let book: BookRecord
    let open: (String) -> Void
    @State private var hover = false

    var body: some View {
        Menu { BookActions(book: book, open: open) } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hover ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 24, height: 18)
                .background(Capsule().fill(.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hover = $0 }
        .help("More")
        .accessibilityLabel("More")
    }
}

extension View {
    /// A cover drawn as a book, the way Books draws one: the spine's crease down the left edge, square corners at the
    /// spine and slightly rounded ones at the fore-edge, a hairline so a white cover still has an edge, and two
    /// shadows, one tight where it touches the page and one soft below.
    func bookCover() -> some View { modifier(BookCover()) }
}

private struct BookCover: ViewModifier {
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
            .clipShape(Self.shape)
            .overlay(Self.shape.strokeBorder(.black.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.16), radius: 1.5, x: 0, y: 1)
            .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 8)
    }
}

/// File > Open (\u{2318}O): the third way in, through the same import as drop and Open With.
struct OpenCommand: View {
    var body: some View {
        Button("Open\u{2026}", action: Self.choose).keyboardShortcut("o")
    }

    static func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.epub, .pdf]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { Library.shared.add(panel.urls) }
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
            // The front book's name, and when he was last in it: what a click on it opens. The ⋯ ends the line under
            // it, after how far he's read, as Books sets it.
            VStack(spacing: 3) {
                Text(shown.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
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
        .onHover { inside = $0 }
        .onAppear { turn = 0; focused = true; listen() }
        // The swipe listener keeps the shelf it was made with, so a book starting or finishing makes it anew; a band
        // that lost books comes back to its last one.
        .onChange(of: books.map(\.id)) {
            if !wraps, turn > last { turn = last }
            listen()
        }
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
                    .contextMenu { BookActions(book: b, open: open) }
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
        if let monitor { NSEvent.removeMonitor(monitor) }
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

/// One line of the empty shelf rising into place: a short way up, from nearly there, never from nothing.
private struct Arrive: ViewModifier {
    let on: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0)
            .offset(y: on || reduce ? 0 : 6)
            .animation(reduce ? .easeOut(duration: 0.2) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.4).delay(delay), value: on)
    }
}

struct Blurred: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}
