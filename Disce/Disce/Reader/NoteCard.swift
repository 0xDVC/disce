import SwiftUI

/// A highlight's card: Ask's field, kept for his note. His words sit on the glass as a question does, the colours and
/// ⋯ under them, and Ask rests apart below as one of the glass's pebbles. The passage isn't repeated: it is lit on the
/// page beside the card. It saves as you type, so there is no Done: Esc, ⌘↩ or a click away puts it away.
struct NoteCard: View {
    let model: ReaderModel
    let mark: Highlight
    /// The height there is for the card on the side of the passage it opens on.
    let room: CGFloat
    let hits: HitFrames
    @State private var note = ""
    @FocusState private var editing: Bool
    @State private var placed = false
    /// The colour under the pointer: its question waits in an empty note, as the glass's field names the colour.
    @State private var hovered: Meaning?
    @Namespace private var swatches
    @Environment(\.accessibilityReduceTransparency) private var solid

    static let width: CGFloat = 340
    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    /// Note lines that fit beside the passage: the colours, the pebble and the padding take about 130 points, and a
    /// line of the note about 20.
    private var lines: Int { min(14, max(2, Int((room - 130) / 20))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            card.hitFrame(hits, .card)
            Button { model.asking = true } label: {
                Text("Ask about this").font(.system(size: 14, weight: .medium)).foregroundStyle(.primary)
                    .padding(.horizontal, 14).frame(height: 32).contentShape(Capsule())
            }
            .buttonStyle(Pressed(scale: 0.96))
            .glassEffect(.regular.interactive(), in: .capsule)
            .clearing(model.paper)
            .hitFrame(hits, .cardPebble)
        }
        // ⌘↩ puts it away, as Done did.
        .background { Button("") { model.openMark = nil }.keyboardShortcut(.return, modifiers: .command).opacity(0).allowsHitTesting(false) }
        .onAppear {
            note = mark.note
            // The cursor waits in the note, as in Books, so typing adds to it instead of reaching the page.
            DispatchQueue.main.async { editing = true }
        }
        .onExitCommand { model.openMark = nil }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 2) {
            // A note is his own words, so it shows whole as far as the room beside the passage allows, and scrolls
            // past that.
            TextField((hovered ?? mark.meaning).prompt, text: $note, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 16)).kerning(-0.1).lineLimit(1...lines)
                .focused($editing)
                // Given focus, a field selects all it holds, and typing would replace the note: the first time, the
                // cursor goes to its end instead. Later a click puts it where he clicks.
                .onChange(of: editing) {
                    guard editing, !placed else { return }
                    placed = true
                    DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
                }
                .onChange(of: note) { model.setNote(mark.id, note) }
                .onSubmit { model.openMark = nil }
                .padding(.horizontal, 18).padding(.top, 15)
            HStack(spacing: 0) {
                ForEach(Meaning.allCases) { m in
                    // The ring slides to the meaning picked, as the colour changes on the page beside it.
                    Button { withAnimation(.spring(duration: 0.25, bounce: 0)) { model.recolor(mark.id, m) } } label: {
                        MeaningDot(meaning: m, size: 15)
                            .scaleEffect(hovered == m && m != mark.meaning ? 1.25 : 1)
                            .animation(.easeOut(duration: 0.14), value: hovered)
                            .overlay {
                                if m == mark.meaning {
                                    Circle().strokeBorder(.primary, lineWidth: 1.5).padding(-3.5)
                                        .matchedGeometryEffect(id: "ring", in: swatches)
                                }
                            }
                            .frame(width: 27, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(Pressed()).help(m.name).accessibilityLabel(m.name)
                    .accessibilityAddTraits(m == mark.meaning ? .isSelected : [])
                    .onPointer { hovered = $0 ? m : (hovered == m ? nil : hovered) }
                }
                Spacer(minLength: 8)
                MoreMenu(model: model, text: mark.text, rect: model.markRect, showMe: { model.showMe(mark) },
                         later: mark.wordless ? nil : { model.saveForLater(mark) }, remove: { model.remove(mark.id) }, height: 40)
            }
            .padding(.leading, 9).padding(.trailing, 6).padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(model.paper)
        .clipShape(Self.shape)
        .glassEffect(solid ? .identity : .regular, in: Self.shape)
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
    }
}
