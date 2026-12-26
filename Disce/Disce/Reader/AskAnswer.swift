import SwiftUI

/// What can follow an answer, as pebbles under the glass.
enum AskPebble: Equatable, Hashable {
    case explain, simpler, deeper, beyond, keep, foldAway
}

/// The pebbles under an answer, at most four. A case or a hint leaves the passage itself unexplained, so Explain It
/// comes first after one. Asked to go deeper, what the book leaves out is already open, so Beyond the Book isn't
/// offered. His own words checked can go to the note. Fold Away fills a short row. A failed turn has only Fold Away:
/// its Try Again is in the exchange.
nonisolated func askPebbles(after turn: AskTurn) -> [AskPebble] {
    if turn.failed { return [.foldAway] }
    var all: [AskPebble] = [[.simpler, .hint].contains(turn.depth) ? .explain : .simpler, .deeper]
    if !turn.beyond.isEmpty, turn.depth != .deeper { all.append(.beyond) }
    if turn.depth == .check { all.append(.keep) }
    if all.count < 3 { all.append(.foldAway) }
    return all
}

/// The exchange on the glass: each question in small grey words, the book's answer straight on the glass in its own
/// type, no bubbles and no passage repeated, since the passage is on the page beside it. A field for the next
/// question sits at the foot. Laid out at the glass's final size; the glass clips it while it grows.
struct AskAnswer: View {
    let model: ReaderModel
    let id: UUID
    /// The glass's width: 384, or less on a narrow page.
    let width: CGFloat
    /// The glass's height once it settles.
    let height: CGFloat
    /// Answers whose Beyond the Book is open: the pebble under the glass opens it.
    let wider: Set<UUID>
    /// The exchange and the field at their full height, for the glass to grow to.
    @Binding var natural: CGFloat
    @State private var text = ""
    @State private var focus = 0
    @State private var exchange: CGFloat = 0
    @State private var composer: CGFloat = 64
    /// Asks the exchange to bring its last question to the top.
    @State private var settle = 0
    @State private var settled = Date.distantPast

    private var turns: [AskTurn] { model.talks[id] ?? [] }
    private var mark: Highlight? { model.mark(id) }
    private var busy: Bool { model.thinking == id }
    /// Questions he opened past their first three lines.
    @State private var whole: Set<UUID> = []
    @FocusState private var pointed: Cite?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(turns) { t in
                            // 14 pt above each turn, inside it, so one scrolled to the top clears the fade.
                            turn(t, last: t.id == turns.last?.id).padding(.top, 14).id(t.id)
                                .transition(.opacity.combined(with: .offset(y: 6)))
                        }
                    }
                    .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 10)
                    .frame(width: width, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { exchange = $0; natural = $0 + composer }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
                // The words soften as they pass under the glass's edge and the field, instead of stopping at a line.
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                    }
                }
                .frame(height: max(1, height - composer))
                // Back to an earlier conversation, it opens at the last question, where he left off. Each new question
                // settles at the top, once the exchange has been laid out with it, and again once its answer has made
                // the room to: before that there may be too little under it to scroll that far.
                .onAppear { if turns.count > 1, let last = turns.last?.id { proxy.scrollTo(last, anchor: .top) } }
                .onChange(of: turns.count) { settle += 1 }
                .onChange(of: settle) {
                    settled = .now
                    let last = turns.last?.id
                    DispatchQueue.main.async { withAnimation(.spring(duration: 0.4, bounce: 0)) { proxy.scrollTo(last, anchor: .top) } }
                }
                // The glass grows to the answer a moment after it lands; the question is set at the top again then.
                .onChange(of: height) {
                    guard Date.now.timeIntervalSince(settled) < 1 else { return }
                    let last = turns.last?.id
                    DispatchQueue.main.async { withAnimation(.spring(duration: 0.4, bounce: 0)) { proxy.scrollTo(last, anchor: .top) } }
                }
            }
            field
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composer = $0; natural = exchange + $0 }
        }
        .frame(width: width, height: max(1, height), alignment: .top)
        .overlay(alignment: .topTrailing) { close }
        .animation(.settling(0.3), value: turns)
        .onChange(of: pointed) { old, new in
            Task {
                if let old { await model.light(old, false) }
                if let new { await model.light(new, true) }
            }
        }
        // The field takes the caret once the answer has settled, and again as each one arrives.
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            focus += 1
        }
        .onChange(of: turns.last?.answer) { old, new in
            guard old?.isEmpty == true, let new, !new.isEmpty else { return }
            AccessibilityNotification.Announcement(new).post()
            focus += 1
            if turns.count > 1 { settle += 1 }
        }
    }

    private var close: some View {
        Button { model.putAwayAsk() } label: {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                // On the page's paper first, so the answer scrolls under it rather than through it.
                .background(Circle().fill(.primary.opacity(0.06)).background(Circle().fill(model.paper)))
                .contentShape(Circle())
        }
        .buttonStyle(Pressed(scale: 0.92))
        .help("Fold into the Margin").accessibilityLabel("Fold into the Margin")
        .padding(.top, 11).padding(.trailing, 11)
    }

    @ViewBuilder private func turn(_ t: AskTurn, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            question(t)
                .padding(.trailing, 38).padding(.bottom, 9)
            if t.failed && !ModelConfig.hasKey {
                SettingsButton { Text("Add a key in Settings to ask the book.") }
                    .buttonStyle(.link).font(.system(size: 14))
            } else if t.failed, let why = t.why {
                VStack(alignment: .leading, spacing: 4) {
                    Text(why).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    SettingsButton { Text("Open Settings") }.buttonStyle(.link).font(.system(size: 14))
                }
            } else if t.failed {
                HStack(spacing: 8) {
                    Text(t.trouble ?? "Couldn\u{2019}t answer this from the book just now.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if last, !busy {
                        Button("Try Again") { model.ask(t.depth, t.question) }.buttonStyle(.coralLink).fontWeight(.medium)
                    }
                }
                .font(.system(size: 14))
            } else if t.answer.isEmpty {
                Text("Reading the section\u{2026}").font(.system(size: 14)).waiting()
            } else {
                Text(answer(t))
                    .font(.system(size: 17, design: .serif)).lineSpacing(5)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Rising())
                cites(t)
                // Where the book takes the question up later: a pointer, never a preview.
                if let a = t.ahead {
                    Button { model.go(a) } label: {
                        // Two lines, cut in the middle if longer still, so the chapter's number and the page both stay.
                        Label("Comes back in \(a.chapter)\(a.page.map { ", page \($0)" } ?? "")", systemImage: "arrow.turn.down.right")
                            .font(.system(size: 13)).lineLimit(2).truncationMode(.middle)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("The book returns to this later. Ask won\u{2019}t say what it says there.")
                    .padding(.top, 4)
                }
                // Set apart by its label and space alone: no box inside the glass.
                if !t.beyond.isEmpty, t.depth == .deeper || wider.contains(t.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Beyond the book \u{00B7} general knowledge").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Text(t.beyond).font(.system(size: 14)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 14)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                }
                if let idea = t.show, let mark { offer(idea, on: mark).padding(.top, 10) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// His question, in at most three lines: a long one would push the answer, what he came back for, out of sight.
    /// Clicked, it opens in full, and closes again.
    @ViewBuilder private func question(_ t: AskTurn) -> some View {
        let text = Text(t.question).font(.system(size: 14)).foregroundStyle(.secondary)
        if Self.lines(t.question, width: width - 44 - 38) > 3 {
            let open = whole.contains(t.id)
            Button {
                withAnimation(.smooth(duration: 0.25)) { if open { whole.remove(t.id) } else { whole.insert(t.id) } }
            } label: {
                text.lineLimit(open ? nil : 3).truncationMode(.tail)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Show Less of Your Question" : "Show Your Whole Question")
            .accessibilityHint(open ? "Shows the first three lines" : "Shows the whole question")
        } else {
            text.fixedSize(horizontal: false, vertical: true)
        }
    }

    /// How many lines `s` takes at `width` in the question's type.
    private static func lines(_ s: String, width: CGFloat) -> Int {
        let font = NSFont.systemFont(ofSize: 14)
        let h = (s as NSString).boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin], attributes: [.font: font]).height
        return Int((h / ceil(font.ascender - font.descender + font.leading)).rounded())
    }

    /// Where it stands in the book: a page for each of the book's words it rests on, one link per page.
    private func cites(_ t: AskTurn) -> some View {
        // In rows that wrap; a long chapter name is cut at its end, and the page is never cut.
        PebbleRows(spacing: 14, rowSpacing: 4) {
            ForEach(t.cites.filter { c in t.cites.first { $0.page == c.page && $0.chapter == c.chapter } == c }, id: \.self) { c in
                Button { model.go(c) } label: {
                    // Words from an earlier chapter say which: that's where he read them.
                    HStack(spacing: 0) {
                        if let chapter = c.chapter {
                            Text(chapter + (c.page == nil ? "" : " \u{00B7} ")).lineLimit(1).truncationMode(.tail)
                        }
                        if let page = c.page { Text("Page \(page)").fixedSize() }
                        if c.chapter == nil, c.page == nil { Text("In the Book") }
                    }
                    .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.coralLink).help(c.quote)
                // Pointed at or focused, the words it rests on light up on the page.
                .onPointer { on in Task { await model.light(c, on) } }
                .focused($pointed, equals: c)
            }
        }
        .padding(.top, 10)
    }

    /// An idea in the answer that's easier to see: drawn only when he takes it up, and opened if it already was.
    private func offer(_ idea: String, on mark: Highlight) -> some View {
        let drawing = model.isDrawing(idea, on: mark)
        return Row { model.showMe(mark, idea: idea) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "play.circle").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.coral)
                Text(drawing ? "Drawing \(idea)" : "Show me \(idea)").font(.system(size: 14))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(drawing)
        .opacity(drawing ? 0.5 : 1)
        .padding(.horizontal, -8)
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

    /// The next question, in a soft well set 10 pt into the glass's foot. Words that couldn't be sent stay in it.
    private var field: some View {
        let ready = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return ZStack(alignment: .topTrailing) {
            AskField(text: $text, prompt: "Ask, or say it your way", focus: focus,
                     onSend: send, onCancel: { model.putAwayAsk() })
                .frame(width: width - 20 - 12 - 43)
                .padding(.leading, 12).padding(.vertical, 12.5)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(busy ? Color.secondary.opacity(0.5) : Color.coralFill))
                    .contentShape(Circle())
            }
            .buttonStyle(Pressed())
            .help(busy ? "Your last question is still being answered" : "Ask")
            .accessibilityLabel("Ask")
            .padding(.top, 7).padding(.trailing, 7)
            .opacity(ready ? 1 : 0)
            .scaleEffect(ready ? 1 : 0.5)
            .blur(radius: ready ? 0 : 3)
            .allowsHitTesting(ready)
            .animation(.spring(duration: 0.22, bounce: 0), value: ready)
        }
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 10)
    }

    private func send() {
        if model.ask(.question, text) { text = "" }
    }
}

/// A row on the glass that lights on hover, as a menu's rows do.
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
        .onPointer { over = $0 }
    }
}

/// Pebbles in rows that wrap, left to right, 7 pt apart.
struct PebbleRows: Layout {
    var spacing: CGFloat = 7
    var rowSpacing: CGFloat? = nil
    private var between: CGFloat { rowSpacing ?? spacing }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + between * CGFloat(max(0, rows.count - 1))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let s = Self.size(subviews[i], width: bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += row.height + between
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (i, v) in subviews.enumerated() {
            let s = Self.size(v, width: width)
            if let last = rows.last, last.width + spacing + s.width <= width {
                rows[rows.count - 1].items.append(i)
                rows[rows.count - 1].width += spacing + s.width
                rows[rows.count - 1].height = max(last.height, s.height)
            } else {
                rows.append(([i], s.width, s.height))
            }
        }
        return rows
    }

    /// An item at its own width, or the row's when it's wider: one that can shorten itself, such as a link to a long
    /// chapter, does so instead of running out of the row.
    private static func size(_ v: LayoutSubview, width: CGFloat) -> CGSize {
        let s = v.sizeThatFits(.unspecified)
        guard width.isFinite, s.width > width else { return s }
        return v.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
