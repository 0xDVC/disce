import SwiftUI

/// A meaning's ink as a plain dot, as Books shows its colours: its name goes beside it in words, not a symbol in it.
struct MeaningDot: View {
    let meaning: Meaning
    let size: CGFloat

    var body: some View {
        Circle().fill(meaning.color).frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
    }
}

struct MoreMenu: View {
    let model: ReaderModel
    let text: String
    let rect: CGRect
    let showMe: () -> Void
    let later: (() -> Void)?
    let remove: (() -> Void)?
    var height: CGFloat = 40
    /// Add Note, first, for words not yet kept: the margin ask's ⋯ holds what the old bar had.
    var note: (() -> Void)? = nil
    /// He just copied from it: the dots give way to a tick for a moment.
    @State private var copied: Int?

    var body: some View {
        Menu {
            if let note {
                Button("Add Note", systemImage: "note.text", action: note)
                Divider()
            }
            Button("Show Me", systemImage: "play.circle", action: showMe)
            if let later { Button("Save for Later", systemImage: "clock", action: later) }
            Divider()
            Button("Look Up \u{201C}\(text.prefix(24))\(text.count > 24 ? "\u{2026}" : "")\u{201D}", systemImage: "character.book.closed") {
                model.lookUp(text, at: rect)
            }
            .keyboardShortcut("d", modifiers: [.control, .command])
            Button("Copy", systemImage: "doc.on.doc") { model.copy(text, cite: false) }
            Button("Copy with Citation", systemImage: "quote.opening") { model.copy(text, cite: true) }
            if let remove {
                Divider()
                Button("Remove Highlight", systemImage: "trash", role: .destructive, action: remove)
            }
        } label: {
            // The whole slot takes the click, not just the three dots' pixels.
            Image(systemName: copied != nil ? "checkmark" : "ellipsis").font(.system(size: 14, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: height).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More")
        .animation(.easeOut(duration: 0.18), value: copied != nil)
        .onChange(of: model.copies) { _, n in copied = n }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.1))
            if !Task.isCancelled { copied = nil }
        }
    }
}
