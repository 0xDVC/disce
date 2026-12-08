import SwiftUI
import UniformTypeIdentifiers

/// The library window: covers in a grid; drop an EPUB or PDF anywhere on it.
struct LibraryView: View {
    @State private var library = Library.shared
    @State private var dropping = false
    @Environment(\.openWindow) private var openWindow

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
                Button("Practice") { openWindow(id: "practice") }.help("Practice (\u{21E7}\u{2318}P)")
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
            .frame(height: 200, alignment: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                Text(book.position == nil ? "New" : book.author).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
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
