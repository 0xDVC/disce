import SwiftUI

/// Disce › Settings (⌘,), laid out as the Mac's own System Settings: a sidebar of pages
/// that a search narrows, and the chosen page as a grouped form beside it. It is a window of its own rather than
/// SwiftUI's Settings scene, whose older window keeps the sidebar flat; in this one it floats as a book's does.
struct SettingsWindow: View {
    static let id = "settings"

    enum Page: String, CaseIterable, Identifiable {
        case models, practice, showMe, privacy
        var id: Self { self }

        var title: String {
            switch self {
            case .models: "Models"
            case .practice: "Practice"
            case .showMe: "Show Me"
            case .privacy: "Privacy"
            }
        }

        /// What a search finds the page by, besides its name.
        var words: String {
            switch self {
            case .models: "api key anthropic openrouter quick careful provider ask tutor grading keychain"
            case .practice: "questions recall concepts cards written ahead"
            case .showMe: "figures diagrams visuals cost"
            case .privacy: "problem reports crashes hangs send"
            }
        }
    }

    @State private var page: Page? = .models
    @State private var search = ""

    private var shown: [Page] {
        let words = search.lowercased().split(separator: " ")
        return Page.allCases.filter { p in words.allSatisfy { "\(p.title) \(p.words)".lowercased().contains($0) } }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                // Set as a book's Contents sets its chapters.
                ForEach(shown) { p in
                    Text(p.title)
                        .font(.system(size: 13, weight: .medium))
                        .tracking(-0.08)
                        .padding(.vertical, 4)
                        .tag(p)
                }
            }
            .listStyle(.sidebar)
            // A book's sidebar's search field. Esc clears it.
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarField(text: $search) {
                    TextField("Search", text: $search)
                        .onKeyPress(.escape) { search = ""; return .handled }
                }
            }
            // The first page a search finds is the one it shows.
            .onChange(of: search) { if let first = shown.first, !shown.contains(where: { $0 == page }) { page = first } }
            // A window that can't be resized sets its sidebar to 144pt whatever the column asks for, which cuts off
            // the search; a fixed frame is the one width it keeps.
            .frame(width: 215)
            .navigationSplitViewColumnWidth(215)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page ?? .models {
                case .models: KeySettings()
                case .practice: PracticeSettings()
                case .showMe: ShowMeSettings()
                case .privacy: PrivacySettings()
                }
            }
            .navigationTitle((page ?? .models).title)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 760, height: 520)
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
                    Label("Stopped at \(stop.at.formatted(date: .omitted, time: .shortened)): \(stop.why)",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red)
                }
            }
            if showMe {
                Section("In Your Books") { ShowMeQueue().padding(.vertical, 4) }
            }
        }
        .formStyle(.grouped)
    }
}

/// Privacy: whether problem reports go out.
private struct PrivacySettings: View {
    @AppStorage(Reports.consentKey) private var reports: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { reports == "send" }, set: {
                    reports = $0 ? "send" : "dont"
                    if $0 { Reports.shared.flush() }
                })) {
                    Text("Send problem reports")
                    Text("When something goes wrong, even something you didn\u{2019}t notice.")
                }
            } footer: {
                Label("Never includes your books, highlights, notes or answers.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
