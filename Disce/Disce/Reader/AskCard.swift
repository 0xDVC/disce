import SwiftUI

/// Ask, grown out of a passage's card. The book answers: every answer rests on its words, with their page, and
/// anything from beyond the book is kept apart and labelled. Hints before answers, and he chooses how far: a simple
/// case, a hint, the explanation. Or he says what he understood and is told what he has right and what he missed;
/// those words he can keep as the passage's note.
struct AskCard: View {
    let model: ReaderModel
    let mark: Highlight
    /// The height there is beside the words: the exchange scrolls inside what's left after the passage and composer.
    var room: CGFloat = 480
    @State private var text = ""
    @State private var wider: Set<UUID> = []
    @FocusState private var typing: Bool

    private var turns: [AskTurn] { model.talks[mark.id] ?? [] }
    private var busy: Bool { model.thinking == mark.id }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Corner.panel, style: .continuous) }

    /// The passage stays pinned at the top and the composer at the bottom, as a conversation in Messages does; the
    /// exchange scrolls between them and softens under each edge instead of being cut off by a line.
    var body: some View {
        VStack(spacing: 0) {
        passage
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if turns.isEmpty { starters }
                    ForEach(turns) { t in
                        turn(t, last: t.id == turns.last?.id).padding(.top, t.id == turns.first?.id ? 2 : 18).id(t.id)
                            .transition(.opacity.combined(with: .offset(y: 6)))
                    }
                }
                // Clear of the fade at the foot, or the last line sits half faded.
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
            // The words soften as they pass under the passage and the field, instead of stopping at a line.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
                }
            }
            .frame(maxHeight: max(110, min(400, room - 130)))
            .fixedSize(horizontal: false, vertical: true)
            // Back to an earlier conversation, it opens at the last question, where he left off.
            .onAppear { if let last = turns.last?.id { proxy.scrollTo(last, anchor: .top) } }
            .onChange(of: turns) {
                // Each new question settles at the top, with its answer arriving under it.
                // After this layout pass, so the scroll knows how tall the exchange has become.
                let last = turns.last?.id
                DispatchQueue.main.async { withAnimation(.spring(duration: 0.4, bounce: 0)) { proxy.scrollTo(last, anchor: .top) } }
            }
        }
        composer
        }
        .background(model.paper.opacity(0.9), in: shape)
        .glassEffect(.regular, in: shape)
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.3), value: turns)
        .onAppear { Task { try? await Task.sleep(for: .milliseconds(120)); typing = true } }
        .onExitCommand { model.openMark = nil }
    }

    private var passage: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(mark.meaning.color).frame(width: 3)
            Text(mark.text).font(.system(size: 14, design: model.settings.serif ? .serif : .default)).foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Before any question: how far to go, from least help to most.
    private var starters: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach([Depth.simpler, .hint, .explain], id: \.self) { d in
                Row { model.ask(d, d.asked) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        Text(d.asked).font(.system(size: 13.5))
                    }
                }
            }
        }
        .padding(.horizontal, -8)
    }

    @ViewBuilder private func turn(_ t: AskTurn, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t.question)
                .font(.system(size: 13.5)).lineSpacing(2)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Corner.panel - 8, style: .continuous))
                .frame(maxWidth: 300, alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if t.failed && !ModelConfig.hasKey {
                SettingsButton { Text("Add a key in Settings to ask the book.") }
                    .buttonStyle(.link).font(.system(size: 13)).padding(.top, 10)
            } else if t.failed, let why = t.why {
                VStack(alignment: .leading, spacing: 4) {
                    Text(why).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    SettingsButton { Text("Open Settings") }.buttonStyle(.link).font(.system(size: 13))
                }
                .padding(.top, 10)
            } else if t.failed {
                HStack(spacing: 8) {
                    Text(t.trouble ?? "Couldn\u{2019}t answer this from the book just now.").foregroundStyle(.secondary)
                    if last, !busy {
                        Button("Try Again") { model.ask(t.depth, t.question) }.buttonStyle(.coralLink).fontWeight(.medium)
                    }
                }
                .font(.system(size: 13)).padding(.top, 10)
            } else if t.answer.isEmpty {
                Text("Reading the section\u{2026}")
                    .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer()).padding(.top, 10)
            } else {
                Text(answer(t))
                    .font(.system(size: 15.5, design: .serif)).lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Rising())
                    .padding(.top, 10)
                // Where it stands in the book: a page for each of the book's words it rests on.
                HStack(spacing: 12) {
                    // One link per page: two quotes from the same page go to the first.
                    ForEach(t.cites.filter { c in t.cites.first { $0.page == c.page && $0.chapter == c.chapter } == c }, id: \.self) { c in
                        Button { model.go(c) } label: {
                            // Words from an earlier chapter say which: that's where he read them.
                            let where_ = [c.chapter, c.page.map { "Page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
                            Text(where_.isEmpty ? "In the Book" : where_)
                                .font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.coralLink).help(c.quote)
                    }
                }
                .padding(.top, 6)
                // Where the book takes the question up later: a pointer, never a preview.
                if let a = t.ahead {
                    Button { model.go(a) } label: {
                        Label("Comes back in \(a.chapter)\(a.page.map { ", page \($0)" } ?? "")", systemImage: "arrow.turn.down.right")
                            .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("The book returns to this later. Ask won\u{2019}t say what it says there.")
                    .padding(.top, 4)
                }
                if !t.beyond.isEmpty, t.depth == .deeper || wider.contains(t.id) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Beyond the book \u{00B7} general knowledge").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        Text(t.beyond).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Corner.panel - 8, style: .continuous))
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                }
                if let idea = t.show { offer(idea).padding(.top, 8) }
                if last, !busy { actions(t).padding(.top, t.show == nil ? 10 : 2) }
            }
        }
    }

    /// An idea in the answer that's easier to see: drawn only when he takes it up, and opened if it already was.
    private func offer(_ idea: String) -> some View {
        let drawing = model.isDrawing(idea, on: mark)
        return Row { model.showMe(mark, idea: idea) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "play.circle").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.coral)
                Text(drawing ? "Drawing \(idea)" : "Show me \(idea)").font(.system(size: 13.5))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(drawing)
        .opacity(drawing ? 0.5 : 1)
        .padding(.horizontal, -8)
    }

    private func actions(_ t: AskTurn) -> some View {
        HStack(spacing: 2) {
            // A case or a hint leaves the passage itself unexplained, so that is offered beside going under it.
            if [.simpler, .hint].contains(t.depth) {
                Chip(title: "Explain It", symbol: "text.alignleft") { model.ask(.explain, Depth.explain.asked) }
            }
            Chip(title: "Go Deeper", symbol: "arrow.down") { model.ask(.deeper, Depth.deeper.asked) }
            // Asked to go deeper, what the book leaves out is the answer he wants, so it's already open.
            if !t.beyond.isEmpty, t.depth != .deeper {
                Chip(title: "Beyond the Book", symbol: "globe", on: wider.contains(t.id)) {
                    withAnimation(.easeOut(duration: 0.2)) { if wider.contains(t.id) { wider.remove(t.id) } else { wider.insert(t.id) } }
                }
            }
            Spacer(minLength: 0)
            if t.depth == .check {
                let kept = mark.note.contains(t.question)
                Chip(title: kept ? "In Your Note" : "Keep as Note", symbol: kept ? "bookmark.fill" : "bookmark", on: kept) {
                    if !kept { model.keep(t.question) }
                }
                .help(kept ? "Your words are in this passage\u{2019}s note" : "Add your words to this passage\u{2019}s note")
            }
        }
        .padding(.horizontal, -9)
    }

    /// The answer with the book's words lit where it quotes them, in Key Idea yellow, as the page does: whatever it
    /// puts in quotation marks that one of its checked quotes covers, whole or in part.
    private func answer(_ t: AskTurn) -> AttributedString {
        var a = AttributedString(t.answer)
        let book = t.cites.map { Grounding.normalize($0.quote) }
        for m in t.answer.matches(of: /\u{201C}([^\u{201D}]{6,})\u{201D}/) {
            let inner = String(m.1)
            let key = Grounding.normalize(inner).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!? "))
            guard book.contains(where: { $0.contains(key) }), let r = a.range(of: inner) else { continue }
            a[r].backgroundColor = Meaning.key.color.opacity(0.38)
        }
        return a
    }

    /// A field set into the card's foot, a soft fill rather than a box or a rule above it. The send disc is always
    /// there, muted until there are words to send.
    private var composer: some View {
        // One question at a time, whichever passage it's about: it lights again once the answer is in.
        let ready = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.thinking == nil
        return HStack(alignment: .bottom, spacing: 10) {
            TextField(!turns.isEmpty ? "Ask, or say it in your own words" : mark.figure == nil ? "Ask about this passage" : "Ask about this figure", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14.5)).lineLimit(1...4)
                .focused($typing)
                .onSubmit(send)
                .padding(.vertical, 5)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(ready ? 1 : 0.9))
                    .frame(width: 28, height: 28)
                    .background(ready ? AnyShapeStyle(Color.coralFill) : AnyShapeStyle(.gray.opacity(0.32)), in: Circle())
            }
            .buttonStyle(Pressed())
            .help("Ask")
            .animation(.easeOut(duration: 0.15), value: ready)
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        // Concentric with the card: its 22pt corner less the 8pt it sits in.
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: Corner.panel - 8, style: .continuous))
        .padding(8)
    }

    private func send() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Words that couldn't be sent stay in the field.
        if model.ask(.question, words) { text = "" }
    }
}

/// A row of the card that lights on hover, as a menu's rows do.
private struct Row<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var over = false

    var body: some View {
        Button(action: action) {
            label.padding(.horizontal, 8).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(over ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: Corner.row, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(Pressed(scale: 0.98))
        .onHover { over = $0 }
    }
}

/// A quiet action under an answer: grey until hovered or on.
private struct Chip: View {
    let title: String
    let symbol: String
    var on = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Label { Text(title) } icon: { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(on || over ? .primary : .secondary)
                .padding(.horizontal, 9).frame(height: 28)
                .background(on || over ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(Pressed(scale: 0.97))
        .animation(.easeOut(duration: 0.18), value: on)
        .onHover { over = $0 }
    }
}
