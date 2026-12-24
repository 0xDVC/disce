import SwiftUI

/// Disce › Settings (⌘,), laid out as the Mac's own System Settings: a sidebar of pages
/// that a search narrows, and the chosen page as a grouped form beside it. It is a window of its own rather than
/// SwiftUI's Settings scene, whose older window keeps the sidebar flat; in this one it floats as a book's does.
struct SettingsWindow: View {
    static let id = "settings"

    enum Page: String, CaseIterable, Identifiable {
        case models, practice, showMe, usage, privacy
        var id: Self { self }

        var title: String {
            switch self {
            case .models: "Models"
            case .practice: "Practice"
            case .showMe: "Show Me"
            case .usage: "Usage"
            case .privacy: "Privacy"
            }
        }

        /// What a search finds the page by, besides its name.
        var words: String {
            switch self {
            case .models: "api key anthropic openrouter quick careful provider ask tutor grading keychain"
            case .practice: "questions recall concepts cards written ahead"
            case .showMe: "figures diagrams visuals cost"
            case .usage: "tokens cost spending money requests models monitor"
            case .privacy: "problem reports crashes hangs send flags practice"
            }
        }
    }

    /// The pages shown so far, and which of them is showing: Back and Forward go along it.
    @State private var trail: [Page] = [.models]
    @State private var at = 0
    @State private var search = ""
    @FocusState private var inPages: Bool

    private var page: Page { trail[at] }

    private func go(_ p: Page) {
        guard p != page else { return }
        trail = trail[...at] + [p]
        at += 1
    }

    private func step(_ way: MoveCommandDirection) {
        guard way == .up || way == .down, let i = shown.firstIndex(of: page) else { return }
        let next = way == .down ? i + 1 : i - 1
        if shown.indices.contains(next) { go(shown[next]) }
    }

    private var shown: [Page] {
        let words = search.lowercased().split(separator: " ")
        return Page.allCases.filter { p in words.allSatisfy { "\(p.title) \(p.words)".lowercased().contains($0) } }
    }

    var body: some View {
        NavigationSplitView {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shown) { p in
                        PageRow(title: p.title, selected: p == page) { go(p); inPages = true }
                    }
                    // A search that finds nothing says so, as System Settings does, instead of leaving the sidebar blank.
                    if shown.isEmpty {
                        Text("No Results").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 12)
                    }
                }
                .padding(.horizontal, 10)
                // The arrow keys go through the pages, as in a list, once one has been clicked.
                .focusable(interactions: .edit)
                .focusEffectDisabled()
                .focused($inPages)
                .onMoveCommand { step($0) }
            }
            .scrollBounceBehavior(.basedOnSize)
            // A book's sidebar's search field. Esc clears it.
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarField(text: $search) {
                    TextField("Search Settings", text: $search)
                        .onKeyPress(.escape) { search = ""; return .handled }
                }
            }
            // The first page a search finds is the one it shows.
            .onChange(of: search) { if let first = shown.first, !shown.contains(page) { go(first) } }
            // A window that can't be resized sets its sidebar to 144pt whatever the column asks for, which cuts off
            // the search; a fixed frame is the one width it keeps.
            .frame(width: 215)
            .navigationSplitViewColumnWidth(215)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page {
                case .models: KeySettings()
                case .practice: PracticeSettings()
                case .showMe: ShowMeSettings()
                case .usage: UsageSettings()
                case .privacy: PrivacySettings()
                }
            }
            .navigationTitle(page.title)
            // As in System Settings. They also give the window a toolbar, and only with one does macOS run the
            // sidebar's panel up around the window buttons; without, it stops short beneath them.
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { at -= 1 } label: { Label("Back", systemImage: "chevron.left") }
                        .help("Back").disabled(at == 0)
                    Button { at += 1 } label: { Label("Forward", systemImage: "chevron.right") }
                        .help("Forward").disabled(at == trail.count - 1)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 760, height: 520)
    }
}

/// A page in the sidebar. The one showing sits on a soft grey pill with its name in bold, as in System Settings; the
/// system's own list would fill it with coral once clicked.
private struct PageRow: View {
    let title: String
    let selected: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// The faintest fill all but disappears on the dark panel.
    private var pill: AnyShapeStyle { scheme == .dark ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.quaternary) }

    var body: some View {
        Button(action: choose) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .tracking(-0.08)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(selected ? pill : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: Corner.row, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Disce › Settings… (⌘,), which opens the window or brings it forward.
struct SettingsCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings\u{2026}") { openWindow(id: SettingsWindow.id) }
            .keyboardShortcut(",")
    }
}

/// A button that opens Settings, where SettingsLink would open SwiftUI's own Settings window.
struct SettingsButton<Label: View>: View {
    @Environment(\.openWindow) private var openWindow
    @ViewBuilder var label: Label

    var body: some View {
        Button { openWindow(id: SettingsWindow.id) } label: { label }
    }
}

/// Practice: questions written ahead, as he reads.
private struct PracticeSettings: View {
    @AppStorage(ConceptWriter.key) private var concepts = false

    var body: some View {
        Form {
            // One switch, so the page's title is its only heading.
            Section {
                Toggle(isOn: $concepts) {
                    Text("Write practice questions as I read")
                    Text("One request for each section, sent while you read.")
                }
                // Open books start writing from where they are.
                .onChange(of: concepts) { NotificationCenter.default.post(name: .disceConcepts, object: nil) }
            }
        }
        .formStyle(.grouped)
    }
}

/// Show Me: figures written ahead, and where each book's stand.
private struct ShowMeSettings: View {
    @AppStorage(FigureWriter.key) private var showMe = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $showMe) {
                    Text("Write Show Me figures as I read")
                    Text("One long request for each figure, so it costs more than Ask.")
                }
                // Open books start writing from where they are, or stop.
                .onChange(of: showMe) { NotificationCenter.default.post(name: .disceFigures, object: nil) }
            } header: {
                Text("Figures")
            } footer: {
                if showMe, let stop = ShowMeStatus.shared.stop {
                    HStack(alignment: .firstTextBaseline) {
                        Label("Stopped at \(stop.at.formatted(date: .omitted, time: .shortened)): \(stop.why)",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                        // Open books go on from where they are; it says so again if it still can't.
                        Button("Try Again") {
                            ShowMeStatus.shared.stop = nil
                            NotificationCenter.default.post(name: .disceFigures, object: nil)
                        }
                        .buttonStyle(.coralLink)
                    }
                    .font(.callout)
                }
            }
            if showMe {
                Section("In Your Books") { ShowMeQueue().padding(.vertical, 4) }
            }
        }
        .formStyle(.grouped)
    }
}

/// Privacy: whether problem reports and flags go out.
private struct PrivacySettings: View {
    @AppStorage(Reports.consentKey) private var reports: Reports.Consent?
    @AppStorage(Reports.flagsKey) private var flags: Reports.Consent?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { reports == .send }, set: {
                    reports = $0 ? .send : .dont
                    if $0 { Reports.shared.flush() }
                })) {
                    Text("Send problem reports")
                    Text("When something goes wrong, even something you didn\u{2019}t notice.")
                }
            } footer: {
                Label("Never includes your books, highlights, notes or answers.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: Binding(get: { flags == .send }, set: {
                    flags = $0 ? .send : .dont
                    if $0 { Reports.shared.flush() }
                })) {
                    Text("Send what I flag in practice")
                    Text("The words you flagged, which can quote the book or your answer, and your reason.")
                }
            }
        }
        .formStyle(.grouped)
    }
}
