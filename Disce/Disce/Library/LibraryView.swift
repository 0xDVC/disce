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
