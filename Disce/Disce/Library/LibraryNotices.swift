import SwiftUI

/// What the library has to say, at the foot of its window, never in front of the shelf: the invite and the problem
/// reports question on first launch. Each is a small card that waits to be answered while the shelf stays usable,
/// instead of a sheet that blocks the window until it is.
struct LibraryNotices: View {
    @ObservedObject private var updates = Updates.shared
    @AppStorage(Reports.consentKey) private var consent: String?

    var body: some View {
        VStack(spacing: 8) {
            if updates.asking, Updates.signed { InviteCard().transition(Self.arrive) }
            if consent == nil { ReportsCard().transition(Self.arrive) }
        }
        .frame(width: 480)
        .padding(.bottom, 20)
        .animation(.smooth(duration: 0.35), value: updates.asking)
        .animation(.smooth(duration: 0.35), value: consent)
    }

    /// Rises a little from the foot of the window as it fades in.
    private static let arrive = AnyTransition.opacity.combined(with: .offset(y: 12))
}

/// The card's look: a rounded pane of glass, its text at the left, its buttons at the right.
private struct Notice<Buttons: View>: View {
    let title: String
    let detail: String?
    /// What went wrong, in red under the whole card, where a long message has room.
    var failure: String? = nil
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if let detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { buttons }.fixedSize()
            }
            if let failure {
                Text(failure).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ReportsCard: View {
    @AppStorage(Reports.consentKey) private var consent: String?

    var body: some View {
        Notice(title: "Send problem reports?",
             detail: "When something goes wrong, even something you didn\u{2019}t notice. Never your books, highlights, notes or answers.") {
            Button("Don\u{2019}t Send") { consent = "dont" }
            Button("Send") {
                consent = "send"
                Reports.shared.flush()
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

/// Paste the invite link, or, when the tester page opened Disce, one button for the link it brought.
private struct InviteCard: View {
    @ObservedObject private var updates = Updates.shared
    @State private var link = ""
    @State private var checking = false
    @State private var failure: String?
    @State private var on = false

    var body: some View {
        if on {
            Notice(title: "Test builds are on", detail: "Disce looks for a new build once a day.") { EmptyView() }
                .task {
                    try? await Task.sleep(for: .seconds(4))
                    updates.asked()
                }
        } else if let offered = updates.offered {
            Notice(title: "Get test builds?", detail: "From your invite at \(URL(string: offered)?.host ?? "your link").",
                 failure: failure) { actions(offered) }
        } else {
            Notice(title: "Get test builds", detail: nil, failure: failure) {
                TextField("Invite link", text: $link, prompt: Text("Paste your invite link"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .frame(width: 160)
                    // Never disabled while checking: that takes the caret away, and a wrong link should be one retype.
                    .onSubmit { turnOn(link) }
                    .onChange(of: link) { failure = nil }
                actions(link)
            }
        }
    }

    @ViewBuilder private func actions(_ link: String) -> some View {
        Button("Not Now") { updates.asked() }
        Button { turnOn(link) } label: {
            // The label keeps its width while the spinner stands in, so the buttons don't shift.
            Text("Turn On").opacity(checking ? 0 : 1).overlay { if checking { ProgressView().controlSize(.small) } }
        }
        .buttonStyle(.borderedProminent)
        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || checking)
    }

    /// The server is asked before the card says yes, so a mistyped link is caught here and not a day later.
    private func turnOn(_ link: String) {
        guard !checking, !link.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        checking = true
        Task {
            do {
                try await updates.turnOn(link)
                withAnimation(.smooth(duration: 0.3)) { on = true }
            } catch {
                failure = error.localizedDescription
            }
            checking = false
        }
    }
}
