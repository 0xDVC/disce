import SwiftUI

/// Today's practice, one card at a time with the book hidden: recall first (typing is optional), then the book's
/// own words, then an honest rating. The same voices as a Note: the book in New York italic hanging from a bar in its
/// meaning's colour, your words in SF Pro beside a grey bar.
struct PracticeView: View {
    @State private var practice = Practice.shared
    @State private var answer = ""
    @State private var shown = false
    @State private var started = Date()
    @FocusState private var typing: Bool
    @AppStorage(Practice.minutesKey) private var minutes = 15.0
    @Environment(\.openWindow) private var openWindow
    /// Practice wears the reading theme, so moving from the book to its cards feels like one place.
    private let theme = ReaderSettings.saved.theme

    var body: some View {
        Group {
            if !practice.loaded {
                ProgressView()
            } else if let card = practice.queue.first {
                CardView(card: card, answer: $answer, shown: shown, typing: $typing, reveal: reveal,
                         open: { practice.open(card) })
                    .id("\(card.id)#\(practice.done)")
            } else if practice.cards.isEmpty {
                ContentUnavailableView("Nothing to Practise Yet", systemImage: "rectangle.stack",
                                       description: Text("Highlight what you read, and it comes back here to recall."))
            } else {
                ContentUnavailableView {
                    Label("Done for Today", systemImage: "checkmark.circle")
                } description: {
                    Text(doneLine)
                }
            }
        }
        .frame(minWidth: 520, idealWidth: 640, minHeight: 460, idealHeight: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background)
        .preferredColorScheme(theme == .night ? .dark : .light)
        .navigationTitle("Practice")
        .quietTitle(practice.queue.isEmpty ? Text("Practice")
                    : Text("Practice  ") + Text("\(practice.done + 1) of \(practice.total)").foregroundStyle(.tertiary).monospacedDigit())
        .boundless()
        .safeAreaInset(edge: .bottom) {
            if let _ = practice.queue.first { controls.padding(.bottom, 22) }
        }
        .onAppear { Library.shared.opener = { openWindow(value: $0) } }
        .task { await practice.reload() }
        .onChange(of: minutes) { Task { await practice.reload() } }
    }

    /// Show Answer until the words are up, then the three ratings (1, 2, 3 on the keyboard).
    @ViewBuilder private var controls: some View {
        if shown {
            HStack(spacing: 10) {
                ForEach(Rating.allCases, id: \.self) { r in
                    Button { rate(r) } label: { Text(r.name).frame(width: 92) }
                        .keyboardShortcut(KeyEquivalent(Character(String(r.rawValue))), modifiers: [])
                        .help(practice.preview(r).map { $0 == 1 ? "Again tomorrow" : "Again in \($0) days" } ?? "")
                }
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
        } else {
            Button { reveal() } label: { Text("Show Answer").frame(width: 120) }
                .controlSize(.large)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var doneLine: String {
        let n = practice.answeredToday
        let did = n == 0 ? "" : "You practised \(n) card\(n == 1 ? "" : "s") today. "
        guard let next = practice.nextDue else { return did }
        return did + "The next one comes back \(next.formatted(.relative(presentation: .named)))."
    }

    private func reveal() {
        guard !shown else { return }
        shown = true
        typing = false
    }

    private func rate(_ r: Rating) {
        practice.answer(r, seconds: min(Date.now.timeIntervalSince(started), 120))
        answer = ""
        shown = false
        started = .now
        // Focus the next card's field once it is on screen; set in the same update, the old field takes it with it.
        Task { try? await Task.sleep(for: .milliseconds(30)); typing = true }
    }
}

private struct CardView: View {
    let card: Card
    @Binding var answer: String
    let shown: Bool
    var typing: FocusState<Bool>.Binding
    let reveal: () -> Void
    let open: () -> Void

    private var color: Color {
        if case .highlight(let m) = card.source { m.color } else { Meaning.key.color }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(card.context)
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .lineLimit(1)
                Text(card.cue)
                    .font(.system(size: 22, design: .serif))
                    .tracking(-0.2)
                    .lineSpacing(3)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                Text(card.prompt)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 10)

                // Once the book's words are up, an empty field has nothing left to say.
                if !shown || !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                    TextField("Say it in your own words", text: $answer, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .lineLimit(2...8)
                        .focused(typing)
                        .onSubmit(reveal)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 28)
                }

                if shown {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                        VStack(alignment: .leading, spacing: 8) {
                            words
                                .lineSpacing(3)
                                .textSelection(.enabled)
                            if let note = card.note {
                                Text(note).font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            Button("Open in Book", action: open)
                                .buttonStyle(.link).font(.system(size: 12))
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
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .task { typing.wrappedValue = true }
    }

    /// The book's words, with the bold idea it opens with set bold, as the book sets it.
    private var words: Text {
        let book = Font.system(size: 16, design: .serif).italic()
        guard let lead = card.lead, card.answer.hasPrefix(lead) else { return Text(card.answer).font(book) }
        return Text(lead).font(.system(size: 16, weight: .semibold, design: .serif).italic())
            + Text(card.answer.dropFirst(lead.count)).font(book)
    }
}

/// Settings ▸ Practice: the daily minutes are Neil's to choose.
struct PracticeSettings: View {
    @AppStorage(Practice.minutesKey) private var minutes = 15.0

    var body: some View {
        Form {
            Picker("Daily practice", selection: $minutes) {
                ForEach([5.0, 10, 15, 20, 30, 45, 60], id: \.self) { Text("\(Int($0)) minutes").tag($0) }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .scrollIndicators(.never)
        .frame(width: 380)
        .fixedSize()
    }
}
