import SwiftUI

/// Two cold misses in a row: the questions he missed go back to the book with him. Questions met before reading steer
/// attention to what answers them (the prequestion effect, Carpenter and Toftness), where rereading alone does little;
/// asked again afterwards, cold, they show whether the reading did it.
struct ReadAgainStep: View {
    let sent: Practice.SentBack
    let go: (Card) -> Void
    /// The reasons come in one after another once the questions are up, so each is read with its question.
    @State private var told = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(chapterLabel(sent.title))
                    .font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
                Text("Read it again")
                    .font(.system(size: 30, design: .serif)).tracking(-0.4)
                    .padding(.top, 10)
                Text("More questions would only ask you to guess. Read it again with \(sent.missed.count == 1 ? "this" : "these") in mind; \(sent.missed.count == 1 ? "it comes" : "they come") back once you have.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(sent.missed.enumerated()), id: \.element.id) { i, c in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(sent.questions[c.id] ?? c.cue)
                                .font(.system(size: 18, design: .serif)).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                            // Why it goes back: what his answer lacked, as the grader read it. Something to read for.
                            if let why = sent.why[c.id] {
                                Text(why)
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .opacity(told ? 1 : 0)
                                    .offset(y: told || reduce ? 0 : 4)
                                    .animation(.spring(response: 0.4, dampingFraction: 1).delay(0.3 + Double(i) * 0.12), value: told)
                            }
                            Button(c.page.map { "Page \($0)" } ?? "Open in Book") { go(c) }
                                .buttonStyle(.coralLink).font(.system(size: 12))
                                .focusEffectDisabled()
                        }
                    }
                }
                .padding(.top, 28)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 56)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { told = true }
    }
}
