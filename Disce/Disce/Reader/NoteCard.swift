import SwiftUI

/// A highlight's card: the passage in the book's type hanging from its meaning's ink, as Books' note sheet hangs it,
/// and the note under it in the reader's own voice.
/// It saves as you type; there is no Save.
struct NoteCard: View {
    let model: ReaderModel
    let mark: Highlight
    /// The height there is for the card on the side of the passage it opens on.
    let room: CGFloat
    @State private var note = ""
    @FocusState private var editing: Bool
    @State private var placed = false
    @Namespace private var swatches

    /// Note lines that fit beside the passage: the rest of the card (four lines of passage at most, the colours, the
    /// padding) takes about 160 points, and a line of the note about 16.
    private var lines: Int { min(14, max(3, Int((room - 160) / 16))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(mark.meaning.color).frame(width: 3)
                    .animation(.easeOut(duration: 0.16), value: mark.meaning)
                Text(mark.text).font(.system(size: 14, design: model.settings.serif ? .serif : .default)).lineSpacing(1).lineLimit(4)
            }
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                // A note is his own words, so it shows whole as far as the room beside the passage allows, and
                // scrolls past that.
                TextField(mark.meaning.prompt, text: $note, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...lines)
                    .focused($editing)
                    // Given focus, a field selects all it holds, and typing would replace the note: the first time,
                    // the cursor goes to its end instead. Later a click puts it where he clicks.
                    .onChange(of: editing) {
                        guard editing, !placed else { return }
                        placed = true
                        DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
                    }
                    .onChange(of: note) { model.setNote(mark.id, note) }
                    .onSubmit { model.openMark = nil }
            }
            HStack(spacing: 6) {
                ForEach(Meaning.allCases) { m in
                    // The ring slides to the meaning picked, as the colour changes on the page beside it.
                    Button { withAnimation(.spring(duration: 0.25, bounce: 0)) { model.recolor(mark.id, m) } } label: {
                        MeaningDot(meaning: m, size: 16)
                            .overlay {
                                if m == mark.meaning {
                                    Circle().strokeBorder(.primary, lineWidth: 1.5).padding(-3)
                                        .matchedGeometryEffect(id: "ring", in: swatches)
                                }
                            }
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(m.name)
                }
                Text(mark.meaning.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 2)
                    .lineLimit(1).fixedSize()
                Spacer()
                // Ask and More as one quiet control, split in two: a fill, never glass on glass.
                HStack(spacing: 0) {
                    Button { model.asking = true } label: {
                        HStack(spacing: 5) { Image(systemName: "text.bubble"); Text("Ask") }.font(.system(size: 13, weight: .medium))
                            .fixedSize()
                            .padding(.leading, 10).padding(.trailing, 8).frame(height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(.separator).frame(width: 0.5, height: 14)
                    MoreMenu(model: model, text: mark.text, rect: model.markRect, showMe: { model.showMe(mark) },
                             later: mark.wordless ? nil : { model.saveForLater(mark) }) { model.remove(mark.id) }
                        .padding(.horizontal, 3)
                }
                .background(.quaternary.opacity(0.7), in: Capsule())
                Button("Done") { model.openMark = nil }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(14)
        // Heavily frosted, so the book's words never ghost through behind the note.
        .background(model.paper.opacity(0.9), in: RoundedRectangle(cornerRadius: Corner.panel, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Corner.panel, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
        .onAppear {
            note = mark.note
            // The cursor waits in the note, as in Books, so typing adds to it instead of reaching the page.
            DispatchQueue.main.async { editing = true }
        }
        .onExitCommand { model.openMark = nil }
    }
}
