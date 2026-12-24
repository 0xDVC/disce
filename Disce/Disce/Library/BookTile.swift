import SwiftUI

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
    /// The menu's name for it, and Undo's.
    static let remove = "Remove from Library"

    let book: BookRecord
    let open: (String) -> Void

    var body: some View {
        Button("Open") { open(book.id) }
        Button("Rename\u{2026}") { Library.shared.renaming = book.id }
        Button(book.finished == nil ? "Mark as Finished" : "Mark as Still Reading") {
            withAnimation(.smooth(duration: 0.3)) { Library.shared.setFinished(book.id, book.finished == nil) }
        }
        Divider()
        Button(Self.remove, role: .destructive) {
            withAnimation(.smooth(duration: 0.3)) { Library.shared.remove(book.id) }
            let undo = undoManager ?? NSApp.keyWindow?.undoManager
            undo?.registerUndo(withTarget: Library.shared) { l in withAnimation(.smooth(duration: 0.3)) { l.restore() } }
            undo?.setActionName(Self.remove)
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
