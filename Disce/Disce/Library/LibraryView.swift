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
/// last one read facing him and its neighbours turning away, fading as they go edge-on. Drag it round and fling it;
/// it settles on whichever book the throw would carry it to, with a tock each time a book comes to the front.
/// Click the front book to open it, or a side one to bring it round.
struct OrbitShelf: View {
    let books: [BookRecord]
    let cover: (BookRecord) -> URL?
    let open: (String) -> Void

    static let w = 190.0, h = 285.0, gap = 14.0, depth = 1100.0
    @State private var turn = 0.0
    @State private var held: Double?
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// Seven places at least, so the side books sit about 51 degrees round and end before the band's edge.
    private var slots: Int { max(7, books.count) }
    private var radius: Double { (Self.w + Self.gap) * Double(slots) / (2 * .pi) }
    private var per: Double { 360 / Double(slots) }
    private func front(_ t: Double) -> Int { ((Int((t / per).rounded()) % books.count) + books.count) % books.count }

    var body: some View {
        ZStack {
            ForEach(Array(books.enumerated()), id: \.element.id) { i, b in
                // The book's place on the band, nearest the front of its turns, as one angle.
                let a = ((Double(i) * per - turn).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180
                let r = a * .pi / 180
                let facing = cos(r)
                let z = radius * facing - radius * 0.35
                let k = Self.depth / (Self.depth - z)
                let f = min(1, max(0, (facing - 0.2) / 0.42))
                BookTile(book: b, cover: cover(b), coverOnly: true)
                    .frame(width: Self.w, height: Self.h)
                    .rotation3DEffect(.degrees(a), axis: (0, 1, 0), perspective: 0.35)
                    .scaleEffect(k)
                    .offset(x: radius * sin(r) * k)
                    .opacity(f * f * (3 - 2 * f))
                    .zIndex(facing)
                    .allowsHitTesting(facing > 0.5)
                    .onTapGesture {
                        if front(turn) == i { open(b.id) } else { settle(to: turn + a) }
                    }
                    .accessibilityLabel(b.title)
                    .accessibilityAddTraits(.isButton)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.h * 1.1)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { g in
                if held == nil { held = turn }
                let was = front(turn)
                // A drag the width of a book moves the band by about one book.
                turn = held! - g.translation.width * per / (Self.w + Self.gap)
                if front(turn) != was { Sound.tock.play() }
            }
            .onEnded { g in
                held = nil
                // Where the throw would carry it, as a scroll decelerates, capped so one flick doesn't spin it into a blur.
                let v = max(-1800, min(1800, -g.velocity.width)) * per / (Self.w + Self.gap)
                settle(to: turn + v / 1000 * 0.998 / (1 - 0.998) * 0.25)
            })
        .onAppear { turn = 0 }
        .accessibilityElement(children: .contain)
    }

    /// Comes to rest with a book square to the front.
    private func settle(to t: Double) {
        let target = (t / per).rounded() * per
        if front(target) != front(turn) { Sound.tock.play() }
        withAnimation(reduce ? .easeOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.85)) { turn = target }
    }
}
