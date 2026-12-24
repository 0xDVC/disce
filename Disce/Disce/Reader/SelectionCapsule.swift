import SwiftUI

/// The small glass bar above selected words, as quiet as Books' own menu row: four plain ink dots, the meaning they'd
/// give named beside them, then Note, Ask and More. Every part of it takes the click, the gaps between controls
/// included, so a click that misses a control never falls through and drops the selection.
struct SelectionCapsule: View {
    let model: ReaderModel
    let selection: PageSelection
    nonisolated static let height: CGFloat = 32
    /// The colour under the pointer. Its name takes the place of the last one given, at once, with no tooltip wait:
    /// the colours mean something here, and the colour alone doesn't say what.
    @State private var hovered: Meaning?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Meaning.allCases) { m in
                Button { model.mark(m) } label: {
                    MeaningDot(meaning: m, size: 15)
                        .scaleEffect(hovered == m ? 1.15 : 1)
                        .animation(.easeOut(duration: 0.12), value: hovered)
                        .frame(width: 22, height: Self.height).contentShape(Rectangle())
                }
                .buttonStyle(Pressed()).accessibilityLabel(m.name)
                .onHover { hovered = $0 ? m : (hovered == m ? nil : hovered) }
            }
            Text((hovered ?? model.lastMeaning).name)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading).padding(.leading, 6).padding(.trailing, 2)
                .allowsHitTesting(false)
            Button { model.mark(model.lastMeaning, openNote: true) } label: {
                Text("Note").padding(.horizontal, 7).frame(height: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(Pressed())
            // Asking marks the words as a question: they come back in practice tomorrow.
            Button { model.mark(.question, ask: true) } label: {
                Label("Ask", systemImage: "text.bubble").padding(.horizontal, 7).frame(height: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(Pressed())
            MoreMenu(model: model, text: selection.text, rect: selection.rect, showMe: { model.showMe(selection) }, later: { model.saveForLater(selection) }, remove: nil, height: Self.height)
        }
        .font(.system(size: 13))
        .padding(.leading, 6).padding(.trailing, 2)
        .frame(height: Self.height)
        .glassEffect(.regular.interactive(), in: .capsule)
        // The page's own paper under the glass, so the glass bends a blank page and the line the bar sits on doesn't
        // show through behind its words: Books' menus hide what's under them.
        .background { Capsule().fill(model.paper).contentShape(Capsule()).onTapGesture {} }
        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        .fixedSize()
    }
}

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
    let showMe: (() -> Void)?
    let later: (() -> Void)?
    let remove: (() -> Void)?
    var height: CGFloat = 40
    /// He just copied from it: the dots give way to a tick for a moment.
    @State private var copied: Int?

    var body: some View {
        Menu {
            if let showMe {
                Button("Show Me", systemImage: "play.circle", action: showMe)
                if let later { Button("Save for Later", systemImage: "clock", action: later) }
                Divider()
            }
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
