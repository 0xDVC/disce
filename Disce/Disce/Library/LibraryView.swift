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
    /// How tall the cards at the window's foot stand.
    @State private var notices: CGFloat = 0
    @Environment(\.openWindow) private var openWindow
    @State private var newName = ""

    private var adding: Bool { library.importing > 0 }

    /// The books he's in the middle of, last read first.
    private var reading: [BookRecord] {
        library.books.filter { $0.opened != nil && $0.finished == nil }.sorted { $0.opened! > $1.opened! }
    }
    /// The turning shelf holds the ten he read last: past that, turning through every paper he has open to find one
    /// is a chore. The rest stand on a shelf below, and come round to the front once he opens one.
    private static let turning = 10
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
                        OrbitShelf(books: Array(reading.prefix(Self.turning)), cover: library.coverURL) { openWindow(value: $0) }
                            .padding(.top, 24)
                    }
                    VStack(alignment: .leading, spacing: 44) {
                        shelf("Still Reading", Array(reading.dropFirst(Self.turning)))
                        shelf("Not Started", unopened)
                        shelf("Finished", done)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, reading.isEmpty ? 40 : 52)
                    .padding(.bottom, 40)
                }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 8 } action: { atTop = $1 }
                // The shelf scrolls on far enough to bring its last row up clear of the cards at the foot.
                .contentMargins(.bottom, notices, for: .scrollContent)
            }
        }
        // The whole window, so the title sits in the title bar's band and a drop lands anywhere.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 520, minHeight: 380)
        .navigationTitle("Library")
        // The book goes in with the alert: closing it clears `renaming` before Rename's action runs.
        .alert("Rename Book", isPresented: Binding(get: { library.renaming != nil }, set: { if !$0 { library.renaming = nil } }),
               presenting: library.renaming) { id in
            TextField("Name", text: $newName)
            Button("Rename") { library.rename(id, to: newName) }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: library.renaming) { _, id in newName = id.flatMap { library.record($0)?.title } ?? "" }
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
        .onAppear { library.opener = { openWindow(value: $0) } }
        // First-launch questions and Undo stand at the foot of the window, over it, so they never make it taller.
        .overlay(alignment: .bottom) {
            LibraryNotices().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notices = $0 }
        }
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
    /// How far the book is turned away on the orbit shelf, in degrees: the side it turns towards shows its thickness.
    var turn = 0.0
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
                if let cover, let image = Self.image(cover) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                        .aspectRatio(2 / 3, contentMode: .fit)
                        .overlay(Text(book.title).font(.system(size: 13, weight: .semibold, design: .serif)).multilineTextAlignment(.center).padding(10))
                }
            }
            .bookCover(turn: turn)
            .frame(height: coverOnly ? nil : 200, alignment: .bottom)
            if !coverOnly {
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.system(size: 12, weight: .medium)).lineLimit(2).help(book.title)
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

    /// Covers read from disk once, not each time a shelf is drawn: the turning shelf draws every frame of a swipe.
    @MainActor private static let covers = NSCache<NSURL, NSImage>()
    @MainActor private static func image(_ url: URL) -> NSImage? {
        if let i = covers.object(forKey: url as NSURL) { return i }
        guard let i = NSImage(contentsOf: url) else { return nil }
        covers.setObject(i, forKey: url as NSURL)
        return i
    }
}

/// What can be done with a book, the same from its right-click menu and its ⋯ button.
struct BookActions: View {
    let book: BookRecord
    let open: (String) -> Void

    var body: some View {
        Button("Open") { open(book.id) }
        Button("Rename\u{2026}") { Library.shared.renaming = book.id }
        Button(book.finished == nil ? "Mark as Finished" : "Mark as Still Reading") {
            withAnimation(.smooth(duration: 0.3)) { Library.shared.setFinished(book.id, book.finished == nil) }
        }
        Divider()
        Button("Remove from Library", role: .destructive) {
            withAnimation(.smooth(duration: 0.3)) { Library.shared.remove(book.id) }
            let undo = undoManager ?? NSApp.keyWindow?.undoManager
            undo?.registerUndo(withTarget: Library.shared) { l in withAnimation(.smooth(duration: 0.3)) { l.restore() } }
            undo?.setActionName("Remove from Library")
        }
    }

    @Environment(\.undoManager) private var undoManager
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
