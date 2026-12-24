import SwiftUI

/// Where a tutor's explanation or answer comes from, beside it, as a footnote marks its source: the page, which opens
/// it. When the book's words aren't on screen with it, pointing at the page shows them, so a claim can be checked
/// against the book without leaving the question. The tutor's quote is code-checked to be in the passage.
private struct PageCite: View {
    let page: String?
    let quote: String?
    let open: () -> Void
    @State private var over = false
    @State private var showing = false

    var body: some View {
        Button(page.map { "Page \($0)" } ?? "Open in Book", action: open)
            .buttonStyle(.coralLink).font(.system(size: 12))
            .focusEffectDisabled()
            .onHover { over = $0 }
            // The words come up after a short rest on the page, so passing over it shows nothing.
            .task(id: over) {
                guard quote != nil else { return }
                if over { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                showing = over
            }
            .popover(isPresented: $showing, arrowEdge: .trailing) {
                Text(quote ?? "")
                    .font(.system(size: 14, design: .serif)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 300, alignment: .leading)
                    .padding(16)
            }
    }
}

struct CardView: View {
    let card: Card
    /// The question: the card's own, or a new case for it.
    let cue: String
    var finding = false
    /// A case set among other ideas: where it's from would say which idea it is, so that waits for the book's words.
    var mixed = false
    /// What to do with the cue: it sits in the field, where he does it, and goes when he starts.
    let prompt: String
    @Binding var answer: String
    let shown: Bool
    var graded: Graded? = nil
    /// The miss went straight to the book's words: chance skipped the tutor.
    var skipped = false
    var reading = false
    /// His cold answer once the tutor has stepped in, and the exchange since.
    var first = ""
    var turns: [Turn] = []
    var asking = false
    var offers: [Move] = []
    @Binding var term: String
    var typing: FocusState<Bool>.Binding
    let check: () -> Void
    let ask: (Move) -> Void
    /// Names the bridge's current term; true gives it (Show Me).
    let name: (Bool) -> Void
    /// What he flagged the question for, and whether flagging it keeps it from being asked again.
    var flagged: Flagged?
    var retires = true
    let flag: (Int?, Flagged) -> Void
    let open: () -> Void
    /// The tutor's move the pointer is over, whose flag shows.
    @State private var over: Int?
    /// The tutor's move whose flag is open: it stays while the pointer is in the popover.
    @State private var flagging: Int?

    private var color: Color {
        if case .highlight(let m) = card.source { m.color } else { Meaning.key.color }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Where it's from, before answering: the section only. The page belongs with the book's words.
                Text(mixed && !shown ? "From this book" : chapterLabel(card.section))
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                // Once the book's words are up, the question steps back: the eye goes down the card, not back to the top.
                if finding {
                    Text(card.source == .concept ? "Finding a new case\u{2026}" : "Thinking of a question\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                        .padding(.top, 12)
                }
                HStack(alignment: .top, spacing: 4) {
                    Text(cue)
                        .font(.system(size: 22, design: .serif))
                        .tracking(-0.2)
                        .lineSpacing(3)
                        .foregroundStyle(shown || !turns.isEmpty ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    FlagButton(flagged: flagged, reasons: Flagged.question, retires: retires) { flag(nil, $0) }
                }
                    .padding(.trailing, -32)
                    .padding(.top, 10)
                    // The card's own question never shows before the new case replaces it.
                    .opacity(finding ? 0 : 1)

                if finding {
                } else if turns.isEmpty {
                    // Once the book's words are up, an empty field has nothing left to say.
                    if !shown || !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        field(prompt, lines: shown ? 1...8 : 2...8).padding(.top, 24)
                    }
                } else {
                    // The exchange reads down the page: his words beside a grey bar, the tutor's questions in the
                    // book's type, as a teacher writes in the margin of an essay.
                    mine(first).padding(.top, 24)
                    ForEach(Array(turns.enumerated()), id: \.offset) { i, t in
                        if t.move == .bridge {
                            bridge(t, now: i == turns.count - 1 && !shown).padding(.top, 16)
                                .transition(.opacity.combined(with: .offset(y: 6)))
                        } else {
                            flaggable(i, t) { said(t, now: i == turns.count - 1) }.padding(.top, 20)
                                .transition(.opacity.combined(with: .offset(y: 6)))
                            if i == turns.count - 1 && !shown && !asking {
                                if !offers.isEmpty { offering.padding(.top, 8) }
                                field(t.move == .explain ? "Now say it back in your own words"
                                      : t.move == .pushback ? "Defend it, or change it" : "Your answer", lines: 2...8)
                                    .padding(.top, 16)
                            } else if !t.reply.isEmpty, turns.indices.contains(i + 1) ? turns[i + 1].move != .bridge : true {
                                // A reply the bridge glosses is drawn by the bridge, underlined, instead.
                                mine(t.reply).padding(.top, 16)
                            }
                        }
                    }
                }

                // What the model is doing, and on a cold answer what it read: never praise, only what's missing.
                if reading || asking {
                    Text(asking ? "Thinking of a question\u{2026}" : "Reading your answer\u{2026}")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer())
                        .padding(.leading, 15).padding(.top, 10)
                } else if shown, turns.isEmpty, graded != nil {
                    verdict.padding(.leading, 15).padding(.top, 10)
                }

                if shown {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                        VStack(alignment: .leading, spacing: 8) {
                            words
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .modifier(Rising())
                            ForEach(card.also, id: \.self) { q in
                                Text(q).font(.system(size: 16, design: .serif).italic()).lineSpacing(3).textSelection(.enabled)
                            }
                            if let note = card.note {
                                Text(note).font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            // The citation is the way back to the page, as in Ask.
                            Button(card.page.map { "Page \($0)" } ?? "Open in Book", action: open)
                                .buttonStyle(.coralLink).font(.system(size: 12))
                                .focusEffectDisabled()
                                .padding(.top, 2)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 24)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 56)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // As the exchange grows, its newest line stays in view above the buttons.
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .task { typing.wrappedValue = true }
    }

    private func field(_ placeholder: String, lines: ClosedRange<Int>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
            TextField(placeholder, text: $answer, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(lines)
                .focused(typing)
                .onSubmit(check)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// His own words, written earlier: his voice, quieter once answered.
    private func mine(_ words: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
            Text(words).font(.system(size: 15)).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The tutor's move: a question in the book's type; an explanation in plain type over the book's words it rests on.
    /// Earlier questions step back, so the one he's answering leads.
    @ViewBuilder private func said(_ t: Turn, now: Bool) -> some View {
        if [.explain, .name].contains(t.move) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t.say).font(.system(size: 15)).lineSpacing(2)
                // Once the book's words are up below, a quote from them would only say them twice.
                if !(shown && Grounding.quoted(t.quote, in: card.answer)) {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t.quote).font(.system(size: 15, design: .serif).italic()).foregroundStyle(.secondary)
                            PageCite(page: card.page, quote: nil, open: open)
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else if t.move == .answer {
            // His question answered in plain type, then the tutor's question in the book's type.
            VStack(alignment: .leading, spacing: 10) {
                // His question's answer rests on the book's words: the citation shows them.
                Text(t.told)
                    .font(.system(size: 15)).lineSpacing(2).foregroundStyle(now && !shown ? .primary : .secondary)
                if !t.quote.isEmpty { PageCite(page: card.page, quote: t.quote, open: open) }
                Text(t.say)
                    .font(.system(size: 18, design: .serif)).tracking(-0.1).lineSpacing(2)
                    .foregroundStyle(now && !shown ? .primary : .secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(t.say)
                .font(.system(size: 18, design: .serif)).tracking(-0.1).lineSpacing(2)
                .foregroundStyle(now && !shown ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The tutor's move with his flag in the margin beside it, as a reader marks a teacher's note. The flag shows while
    /// the pointer is on the move, and stays once he has flagged it. Its row reaches into the margin, so the pointer
    /// stays on the move all the way to the flag.
    @ViewBuilder private func flaggable<Content: View>(_ i: Int, _ t: Turn, @ViewBuilder _ content: () -> Content) -> some View {
        // The line asking him to explain it again is the app's, not the tutor's.
        if t.move == .again {
            content()
        } else {
            HStack(alignment: .top, spacing: 4) {
                content().frame(maxWidth: .infinity, alignment: .leading)
                FlagButton(flagged: t.flag, reasons: Turn.Flag.allCases.map(\.name), retires: false,
                           opened: { flagging = $0 ? i : nil }) { flag(i, $0) }
                    .opacity(t.flag != nil || over == i || flagging == i ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onHover { on in withAnimation(.easeOut(duration: 0.15)) { over = on ? i : (over == i ? nil : over) } }
            .padding(.trailing, -32)
        }
    }

    /// The bridge: his own reply from the familiar world, with the phrase being asked about underlined and each term he
    /// has named written on the line after its phrase, in ink when he named it and grey when it was given. Under it one question
    /// at a time; a wrong try is struck through, followed by one narrower question, and Show Me after two.
    @ViewBuilder private func bridge(_ t: Turn, now: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                Text(glossed(t, now: now)).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            if now, let i = t.glosses.firstIndex(where: { !$0.done }) {
                let g = t.glosses[i]
                Text(g.ask)
                    .font(.system(size: 18, design: .serif)).tracking(-0.1).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                    .id("ask\(i)")
                    .transition(.opacity.combined(with: .offset(y: 4)))
                if let tried = g.tried.last {
                    (Text("Not ") + Text(tried).strikethrough() + Text(". ") + Text(g.hint))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .id("hint\(i).\(g.tried.count)")
                        .transition(.opacity)
                }
                if g.tried.count >= 2 {
                    Button("Show Me") { name(true) }
                        .buttonStyle(.coralLink).font(.system(size: 12)).focusEffectDisabled()
                        .padding(.top, 8)
                }
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3, height: 20)
                    TextField("The book\u{2019}s term", text: $term)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .medium))
                        .focused(typing)
                        .onSubmit { name(false) }
                }
                .padding(.top, 16)
            }
        }
    }

    /// His reply as the bridge draws it: the phrase being asked about underlined in the meaning's colour, and each
    /// named term on the same line right after its phrase (\u{201C}left over \u{2192} stock\u{201D}), the same size as
    /// his words so the line keeps its rhythm.
    private func glossed(_ t: Turn, now: Bool) -> AttributedString {
        var out = AttributedString(t.say)
        out.foregroundColor = .secondary
        let current = now ? t.glosses.firstIndex { !$0.done } : nil
        for (i, g) in t.glosses.enumerated() {
            guard let r = out.range(of: g.phrase, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            if g.done {
                out[r].foregroundColor = .primary
                // Glued to the phrase's last word with no-break spaces, so the term never wraps away from it.
                let word = (g.named ?? g.term).replacingOccurrences(of: " ", with: "\u{00A0}")
                var term = AttributedString(word)
                term.font = .system(size: 15, weight: .medium)
                term.foregroundColor = g.given ? Color.secondary.opacity(0.7) : .primary
                var arrow = AttributedString("\u{00A0}\u{2192}\u{00A0}")
                arrow.foregroundColor = Color.secondary.opacity(0.6)
                out.insert(arrow + term, at: r.upperBound)
            } else if i == current {
                out[r].foregroundColor = .primary
                out[r].underlineStyle = Text.LineStyle(pattern: .solid, color: color)
            }
        }
        return out
    }

    /// More help, only when he asks for it.
    private var offering: some View {
        HStack(spacing: 14) {
            ForEach(offers, id: \.self) { m in
                Button(m == .simpler ? "Simpler Case" : "Explain It") { ask(m) }
                    .buttonStyle(.coralLink).font(.system(size: 12))
                    .focusEffectDisabled()
            }
        }
    }

    @ViewBuilder private var verdict: some View {
        if case .model(let v, _, _)? = graded {
            // The suggested rating is already tinted below, so this line says only what isn't there yet.
            let gap = v.missing.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            VStack(alignment: .leading, spacing: 4) {
                Text(gap.isEmpty ? v.showed.rating.name : "Missing: \(gap)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(v.missing)
                // Questions were due, so say why none came: by chance, and for what.
                if skipped {
                    Text("No tutor this time. One miss in five goes straight to the book, so Disce can tell whether the tutor helps you remember.")
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 12))
            .transition(.opacity)
        }
    }

    /// The book's words, with the bold idea it opens with set bold, as the book sets it.
    private var words: Text {
        let book = Font.system(size: 16, design: .serif).italic()
        guard let lead = card.lead, card.answer.hasPrefix(lead) else { return Text(card.answer).font(book) }
        return Text(lead).font(.system(size: 16, weight: .semibold, design: .serif).italic())
            + Text(card.answer.dropFirst(lead.count)).font(book)
    }
}
