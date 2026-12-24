import SwiftUI

/// What the library has to say, at the foot of its window, never in front of the shelf: the invite and the problem
/// reports question on first launch, a new build when one is out, and Undo after a book is removed. Each is a small card that waits to be answered
/// while the shelf stays usable, instead of a sheet that blocks the window until it is.
struct LibraryNotices: View {
    @ObservedObject private var updates = Updates.shared
    @AppStorage(Reports.consentKey) private var consent: Reports.Consent?
    @State private var library = Library.shared
    /// The removal whose Undo card has timed out: ⌘Z still brings it back.
    @State private var faded: String?
    @Environment(\.undoManager) private var undoManager

    private var removal: BookRecord? { library.removed.flatMap { $0.id == faded ? nil : $0 } }

    var body: some View {
        VStack(spacing: 8) {
            if let failed = library.error { FailedCard(why: failed).transition(Self.arrive) }
            if updates.asking, Updates.signed { InviteCard().transition(Self.arrive) }
            if consent == nil { ReportsCard().transition(Self.arrive) }
            if let build = updates.waiting { UpdateCard(build: build).transition(Self.arrive) }
            if let r = removal { RemovedCard(book: r, undo: undo).id(r.id).transition(Self.arrive) }
        }
        .frame(width: 480)
        .padding(.bottom, 20)
        .animation(.smooth(duration: 0.35), value: updates.asking)
        .animation(.smooth(duration: 0.35), value: consent)
        .animation(.smooth(duration: 0.35), value: updates.waiting)
        .animation(.smooth(duration: 0.35), value: removal?.id)
        .animation(.smooth(duration: 0.35), value: library.error == nil)
        .task(id: library.removed?.id) {
            // A book removed again after Undo is a new removal, with its own card.
            faded = nil
            guard let id = library.removed?.id, (try? await Task.sleep(for: .seconds(8))) != nil else { return }
            faded = id
        }
    }

    /// Rises a little from the foot of the window as it fades in.
    private static let arrive = AnyTransition.opacity.combined(with: .offset(y: 12))

    /// Undo from the card takes the menu's Undo with it, so ⌘Z doesn't try to bring the book back twice.
    private func undo() {
        if let u = undoManager, u.canUndo, u.undoActionName == BookActions.remove { u.undo() } else { library.restore() }
    }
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
                HStack(spacing: 8) { buttons }.fixedSize().buttonBorderShape(.capsule)
            }
            if let failure {
                Text(failure).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Corner.panel, style: .continuous))
    }
}

private struct ReportsCard: View {
    @AppStorage(Reports.consentKey) private var consent: Reports.Consent?

    var body: some View {
        Notice(title: "Send problem reports?",
             detail: "When something goes wrong, even something you didn\u{2019}t notice. Never your books, highlights, notes or answers.") {
            Button("Don\u{2019}t Send") { consent = .dont }
            Button("Send") {
                consent = .send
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
            Notice(title: "Test builds are on", detail: "Disce tells you when there\u{2019}s a new build.") { EmptyView() }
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

    /// The server is asked before the card says yes, so a mistyped link is caught here and not later.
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

/// A new build, found by the hourly check: Update shows its notes and installs it, Later leaves it until Disce next opens.
private struct UpdateCard: View {
    let build: String

    var body: some View {
        Notice(title: "\(build) is ready", detail: "A new test build. Update to keep testing the latest.") {
            Button("Later") { Updates.shared.later() }
            Button("Update\u{2026}") { Updates.shared.install() }.buttonStyle(.borderedProminent)
        }
    }
}

/// Files that couldn't be added, each named with its reason. A card, not an alert: an alert keeps the words it opened
/// with, so a file that failed while it was up went unsaid, and OK cleared it unseen.
private struct FailedCard: View {
    let why: String

    var body: some View {
        Notice(title: why.contains("\n") ? "Can\u{2019}t Open These Books" : "Can\u{2019}t Open Book", detail: why) {
            Button("OK") { Library.shared.error = nil }
        }
    }
}

private struct RemovedCard: View {
    let book: BookRecord
    let undo: () -> Void

    var body: some View {
        Notice(title: "Removed \u{201C}\(book.title)\u{201D}", detail: nil) {
            Button("Undo", action: undo)
        }
    }
}
