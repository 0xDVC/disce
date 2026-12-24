import SwiftUI

/// The flag beside a question or a tutor's message: what's off about it, picked, written or both, then sent.
struct FlagButton: View {
    let flagged: Flagged?
    let reasons: [String]
    /// Flagging it keeps the question from being asked again.
    let retires: Bool
    var opened: (Bool) -> Void = { _ in }
    let send: (Flagged) -> Void
    @State private var open = false

    private var name: String {
        flagged.map { "Flagged\($0.reason.map { ": \($0)" } ?? "")" } ?? "Flag This"
    }

    var body: some View {
        Button { open = true } label: {
            // The whole slot takes the click, not just the flag's pixels.
            Image(systemName: flagged == nil ? "flag" : "flag.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(flagged == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.coral))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .help(name).accessibilityLabel(name)
        .onChange(of: open) { opened(open) }
        .popover(isPresented: $open, arrowEdge: .trailing) {
            FlagForm(draft: flagged ?? Flagged(), reasons: reasons, retires: retires) { f in
                open = false
                if let f { send(f) }
            }
        }
    }
}

/// A view of its own, since focus in the popover's window is out of reach of the page's.
private struct FlagForm: View {
    @State var draft: Flagged
    let reasons: [String]
    let retires: Bool
    /// Nil when he cancels.
    let done: (Flagged?) -> Void
    @AppStorage(Reports.flagsKey) private var consent: Reports.Consent?
    @FocusState private var writing: Bool

    /// His first flag asks once where flags go. With no invite there's nowhere to send one, so nothing to ask.
    private var asks: Bool { Reports.invited && consent == nil }
    private var sends: Bool { Reports.invited && consent == .send }

    private var ready: Bool { draft.reason != nil || !draft.why.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard ready else { return }
        draft.why = draft.why.trimmingCharacters(in: .whitespacesAndNewlines)
        done(draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What\u{2019}s off?").font(.system(size: 13, weight: .semibold))
            Picker("What\u{2019}s off?", selection: $draft.reason) {
                ForEach(reasons, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.radioGroup).labelsHidden().focusEffectDisabled()
            TextField("Why? Optional", text: $draft.why, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5)
                // Return never answers where flags go: that takes one of the buttons.
                .focused($writing).onSubmit { if !asks { submit() } }
            if asks { Text("Send flags to Disce\u{2019}s makers?").font(.system(size: 13, weight: .semibold)) }
            Text([asks ? "Each goes under your name, with the words you flagged, which can quote the book or your answer, your reason, the page and how the question was made. You can change this in Settings."
                      : sends ? "Sends the words you flagged, your reason, the page and how the question was made."
                      : Reports.invited ? "Stays on this Mac, as you chose in Settings." : "Stays on this Mac.",
                  retires ? "This question won\u{2019}t come up again." : nil].compactMap { $0 }.joined(separator: " "))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                if asks {
                    Button("Keep on This Mac") { consent = .dont; submit() }.disabled(!ready)
                    Button("Send") { consent = .send; submit() }.disabled(!ready)
                } else {
                    Button(sends ? "Send" : "Save", action: submit)
                        .keyboardShortcut(.defaultAction).disabled(!ready)
                }
            }
        }
        .frame(width: 290)
        .padding(16)
        // The popover's window takes the keys only once it's up: focus asked for sooner is lost.
        .task { try? await Task.sleep(for: .milliseconds(100)); writing = true }
    }
}
