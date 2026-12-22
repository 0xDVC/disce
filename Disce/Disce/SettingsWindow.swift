import SwiftUI

/// Disce › Settings (⌘,), laid out as the Mac's own System Settings: a sidebar of pages, each with its coloured tile,
/// that a search narrows, and the chosen page as a grouped form beside it.
struct SettingsWindow: View {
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

        var symbol: String {
            switch self {
            case .models: "sparkles"
            case .practice: "brain.head.profile"
            case .showMe: "chart.xyaxis.line"
            case .privacy: "hand.raised.fill"
            }
        }

        var tint: Color {
            switch self {
            case .models: .purple
            case .practice: .orange
            case .showMe: .teal
            case .privacy: .blue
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
                Section {
                    ForEach(shown) { p in
                        Label { Text(p.title) } icon: { Tile(symbol: p.symbol, tint: p.tint) }
                            .tag(p)
                    }
                }
            }
            .listStyle(.sidebar)
            // The book's sidebar's search field: a quiet filled capsule, no border. Esc clears it.
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    TextField("Search", text: $search)
                        .textFieldStyle(.plain).font(.system(size: 13))
                        .onKeyPress(.escape) { search = ""; return .handled }
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain).help("Clear")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.fill.tertiary, in: Capsule())
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 6)
            }
            // The first page a search finds is the one it shows.
            .onChange(of: search) { if let first = shown.first, !shown.contains(where: { $0 == page }) { page = first } }
            // A Settings window sets its sidebar to 144pt whatever the column asks for, which cuts off the search and
            // the build; a fixed frame is the one width it keeps.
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

/// A page's icon, as System Settings draws one: a white glyph on a small tile of its colour, lit from above.
private struct Tile: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: Corner.icon, style: .continuous))
    }
}

/// Practice: questions written ahead, as he reads.
private struct PracticeSettings: View {
    @AppStorage(ConceptWriter.key) private var concepts = false

    var body: some View {
        Form {
            Section("Questions") {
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
            } header: {
                Text("Problem Reports")
            } footer: {
                Label("Never includes your books, highlights, notes or answers.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
