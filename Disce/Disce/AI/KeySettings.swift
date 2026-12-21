import Security
import SwiftUI

/// The keys saved in Settings, one for each provider. They live in this Mac's Keychain, never in the app or a file
/// beside the books.
nonisolated enum Keychain {
    private static func item(_ provider: ModelConfig.Provider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: provider == .anthropic ? "com.neilohene.disce.anthropic" : "com.neilohene.disce.openrouter"]
    }

    static func key(_ provider: ModelConfig.Provider) -> String? {
        var query = item(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    /// Saves `key`, or removes the saved one when it is empty. Says whether the Keychain took it.
    @discardableResult
    static func set(_ key: String, for provider: ModelConfig.Provider) -> Bool {
        SecItemDelete(item(provider) as CFDictionary)
        guard !key.isEmpty else { return true }
        var add = item(provider)
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Disce: \(provider.name) API key"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// Disce › Settings (⌘,): who answers for Ask, the tutor and the grader, Anthropic or models of his choosing through
/// OpenRouter, with each provider's key. Like the Mac's own settings, a change takes effect as he makes it: a key once
/// he leaves its field, a model as he picks it. Each is checked at once, and its trouble shows on its own row.
struct KeySettings: View {
    private enum Row { case key, quick, careful }
    private enum Check: Equatable { case checking, works, failed(String) }

    @AppStorage(ModelConfig.providerKey) private var provider = ModelConfig.Provider.anthropic
    @AppStorage(ModelConfig.quickKey) private var quick = ""
    @AppStorage(ModelConfig.carefulKey) private var careful = ""
    @AppStorage(ModelConfig.thinkBrieflyKey) private var thinkBriefly = false
    @AppStorage(FigureWriter.key) private var showMe = false
    @AppStorage(ConceptWriter.key) private var concepts = false
    @AppStorage(Reports.consentKey) private var reports: String?
    @State private var key = Keychain.key(ModelConfig.bundle.provider) ?? ""
    @State private var checks: [Row: Check] = [:]
    /// How many checks each row has started, so a result that arrives after he changed the row again is dropped.
    @State private var runs: [Row: Int] = [:]
    @State private var picking: Row?
    /// The form's own height, once it is laid out.
    @State private var height: CGFloat?
    @FocusState private var typing: Bool
    @Environment(\.openURL) private var openURL
    private let catalog = ModelCatalog.shared

    private var openRouter: Bool { provider == .openRouter }

    var body: some View {
        Form {
            Section {
                Picker("Models from", selection: $provider) {
                    ForEach(ModelConfig.Provider.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("API key") {
                    HStack(spacing: 8) {
                        status(.key)
                        SecureField("API key", text: $key, prompt: Text(openRouter ? "sk-or-\u{2026}" : "sk-ant-\u{2026}"))
                            .labelsHidden()
                            .focused($typing)
                            .onSubmit(saveKey)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if case .failed(let why) = checks[.key] {
                        Text(why).foregroundStyle(.red)
                    }
                    Text(openRouter
                         ? "The key stays in this Mac\u{2019}s Keychain. Every request asks OpenRouter for an endpoint that keeps nothing you send. Without a key, practice falls back to rating yourself."
                         : "The key stays in this Mac\u{2019}s Keychain and goes only to Anthropic, with one section of the book at a time. Without a key, practice falls back to rating yourself.")
                        .foregroundStyle(.secondary)
                    Button(openRouter ? "Get a key at openrouter.ai" : "Get a key at console.anthropic.com") {
                        openURL(URL(string: openRouter ? "https://openrouter.ai/settings/keys" : "https://console.anthropic.com/settings/keys")!)
                    }
                    .buttonStyle(.coralLink)
                }
                .font(.callout)
            }
            Section {
                model(.quick)
                model(.careful)
            } footer: {
                if openRouter {
                    Text("Only models with an endpoint that keeps nothing and can fill in Disce\u{2019}s forms are listed.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Write practice questions as I read", isOn: $concepts)
                    // Open books start writing from where they are.
                    .onChange(of: concepts) { NotificationCenter.default.post(name: .disceConcepts, object: nil) }
            } footer: {
                Text("Disce finds the ideas in each section of the chapter you\u{2019}re in and the next, and writes practice questions on them. Each section is one request to the careful model, sent while you read. Off, practice keeps the questions already written and your highlights.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Write Show Me figures as I read", isOn: $showMe)
                    // Open books start writing from where they are, or stop.
                    .onChange(of: showMe) { NotificationCenter.default.post(name: .disceFigures, object: nil) }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if showMe, let stop = ShowMeStatus.shared.stop {
                        Text("Stopped at \(stop.at.formatted(date: .omitted, time: .shortened)): \(stop.why)").foregroundStyle(.red)
                    }
                    Text("For the idea a section is about, Disce writes a figure you can work, about a quarter of an hour of reading ahead of you and pitched at your level. A coral mark beside the passage opens it. Each figure is one long request to the careful model, so it costs more than Ask.")
                        .foregroundStyle(.secondary)
                    if showMe { ShowMeQueue().padding(.top, 12) }
                }
                .font(.callout)
            }
            Section {
                Toggle("Send problem reports", isOn: Binding(get: { reports == "send" }, set: {
                    reports = $0 ? "send" : "dont"
                    if $0 { Reports.shared.flush() }
                }))
            } footer: {
                Text("When something goes wrong, Disce sends what went wrong, the page, the version of Disce and macOS, and the last few things you did. Never your books, highlights, notes or answers.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // As tall as its settings, up to the screen's height; past that the form scrolls.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom } action: { height = $1 }
        .frame(width: 480, height: height.map { min($0, (NSScreen.main?.visibleFrame.height ?? 800) - 40) })
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: typing) { if !typing { saveKey() } }
        // A check said how the saved key went; once he edits it, it no longer says anything.
        .onChange(of: key) { if typing { checks[.key] = nil } }
        .onChange(of: provider) { old, _ in
            store(key, for: old)
            key = Keychain.key(provider) ?? ""
            checks = [:]
            verify(.key)
        }
        .onChange(of: quick) { verify(.quick) }
        .onChange(of: careful) { verify(.careful) }
        // The saved think-briefly setting follows OpenRouter's list once it loads, in case the model has changed.
        .onChange(of: catalog.model(chosen(.quick))?.thinkBriefly) { _, now in
            guard let now, now != thinkBriefly else { return }
            thinkBriefly = now
            verify(.quick)
        }
        .onDisappear(perform: saveKey)
        .task(id: provider) { if openRouter { catalog.load() } }
    }

    /// A model's row: what it's for and which model answers, which through OpenRouter opens the list to pick from.
    private func model(_ row: Row) -> some View {
        let id = chosen(row)
        return LabeledContent {
            HStack(spacing: 8) {
                status(row)
                if openRouter {
                    Button { picking = row } label: {
                        HStack(spacing: 5) {
                            Text(name(id)).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(.secondary)
                        }
                    }
                    .popover(isPresented: Binding(get: { picking == row }, set: { if !$0 { picking = nil } }), arrowEdge: .bottom) {
                        ModelPicker(chosen: id, catalog: catalog) { picked in
                            if row == .quick {
                                thinkBriefly = catalog.model(picked)?.thinkBriefly ?? false
                                quick = picked
                            } else {
                                careful = picked
                            }
                            picking = nil
                        }
                    }
                } else {
                    Text(name(id)).foregroundStyle(.secondary)
                }
            }
        } label: {
            Text(row == .quick ? "Quick model" : "Careful model")
            Text(row == .quick ? "Ask, the tutor and grading" : "Show Me and questions written ahead")
            if case .failed(let why) = checks[row] {
                Text(why).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private func status(_ row: Row) -> some View {
        switch checks[row] {
        case nil: EmptyView()
        case .checking: ProgressView().controlSize(.small)
        case .works: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private func chosen(_ row: Row) -> String {
        let saved = row == .quick ? quick : careful, defaults = provider.models
        return openRouter && !saved.isEmpty ? saved : row == .quick ? defaults.quick : defaults.careful
    }

    private func name(_ id: String) -> String {
        let defaults = provider.models, names = ModelConfig.Provider.names
        return catalog.model(id)?.name ?? (id == defaults.quick ? names.quick : id == defaults.careful ? names.careful : id)
    }

    private func saveKey() { store(key, for: provider) }

    /// Saves `text` as `p`'s key when it changed, and checks it when `p` is the provider in use.
    private func store(_ text: String, for p: ModelConfig.Provider) {
        let k = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard k != (Keychain.key(p) ?? "") else { return }
        guard Keychain.set(k, for: p) else {
            checks = [.key: .failed("The Keychain didn\u{2019}t take the key. Try again.")]
            return
        }
        if p == provider { verify(.key) }
    }

    /// A careful model that answers again picks Show Me up where it stopped, in the books open now, without waiting
    /// for him to turn to another section.
    private func resumeShowMe() {
        guard showMe, ShowMeStatus.shared.stop != nil else { return }
        NotificationCenter.default.post(name: .disceFigures, object: nil)
    }

    /// Hands the gateway what's saved now, then checks it: a key with both models, so a spent or mistyped key shows
    /// here and not as a question the book couldn't answer; a model on its own, once he picks it.
    private func verify(_ row: Row) {
        let config = ModelConfig.bundle
        let gateway = Gateway.shared
        guard config.key != nil else {
            checks = [:]
            Task { await gateway.use(config) }
            return
        }
        let n = runs[row, default: 0] + 1
        runs[row] = n
        let since = (quick: runs[.quick, default: 0], careful: runs[.careful, default: 0])
        if row == .key { checks = [.key: .checking] } else { checks[row] = .checking }
        Task {
            await gateway.use(config)
            switch row {
            case .key:
                async let quickCheck = gateway.check(.live)
                async let carefulCheck = gateway.check(.ahead)
                let (q, c) = await (quickCheck, carefulCheck)
                guard runs[.key] == n else { return }
                // Both failing the same way is the key or its account; otherwise the key works and a model doesn't.
                if let q, q == c, config.quick != config.careful {
                    checks[.key] = .failed(q)
                    return
                }
                checks[.key] = q == nil || c == nil ? .works : nil
                if runs[.quick, default: 0] == since.quick { checks[.quick] = q.map(Check.failed) }
                if runs[.careful, default: 0] == since.careful { checks[.careful] = c.map(Check.failed) }
                if c == nil { resumeShowMe() }
            case .quick, .careful:
                let why = await gateway.check(row == .quick ? .live : .ahead)
                guard runs[row] == n else { return }
                checks[row] = why.map(Check.failed) ?? .works
                if row == .careful, why == nil { resumeShowMe() }
            }
        }
    }
}

/// The list a model row opens, like a pop-up menu that can be searched: OpenRouter's models Disce can use, by maker,
/// each with its price, and a checkmark on the one in use. Return picks the first match.
private struct ModelPicker: View {
    let chosen: String
    let catalog: ModelCatalog
    let pick: (String) -> Void

    @State private var search = ""
    @State private var hovered: String?
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search models", text: $search)
                    .textFieldStyle(.plain)
                    // Inside a grouped form a field's text sits on the trailing edge; a search field's starts where you read.
                    .multilineTextAlignment(.leading)
                    .focused($searching)
                    .onSubmit { if let first = found.first { pick(first.id) } }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(.quaternary, in: .rect(cornerRadius: 7))
            .padding([.horizontal, .top], 10)
            .padding(.bottom, 6)
            HStack {
                Text("Model")
                Spacer()
                Text("Per million tokens, sent \u{00B7} received")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
            Divider()
            list
        }
        .frame(width: 360, height: 440)
        .onAppear {
            searching = true
            catalog.load()
        }
    }

    private var found: [ModelCatalog.Model] {
        guard case .loaded(let models) = catalog.state else { return [] }
        let words = search.lowercased().split(separator: " ")
        return models.filter { m in words.allSatisfy { "\(m.name) \(m.maker) \(m.id)".lowercased().contains($0) } }
    }

    @ViewBuilder private var list: some View {
        switch catalog.state {
        case .idle, .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label("Can\u{2019}t Reach OpenRouter", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Its list of models didn\u{2019}t load.")
            } actions: {
                Button("Try Again") { catalog.load() }
            }
        case .loaded:
            let models = found
            if models.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                // A stack rather than a List: a List's rows don't hear the pointer inside a popover.
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 0).id(Self.top)
                            ForEach(makers(models), id: \.self) { maker in
                                Text(maker)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)
                                ForEach(models.filter { $0.maker == maker }, content: row)
                            }
                        }
                        .padding(.bottom, 6)
                    }
                    .onAppear { proxy.scrollTo(chosen, anchor: .center) }
                    // A search starts at its first match, not wherever the whole list was scrolled to.
                    .onChange(of: search) { proxy.scrollTo(Self.top, anchor: .top) }
                }
            }
        }
    }

    private static let top = "top"

    private func makers(_ models: [ModelCatalog.Model]) -> [String] {
        models.reduce(into: []) { if $0.last != $1.maker { $0.append($1.maker) } }
    }

    private func row(_ m: ModelCatalog.Model) -> some View {
        Button { pick(m.id) } label: {
            HStack(spacing: 8) {
                Text(m.name).lineLimit(1).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(Self.price(m)).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.coral)
                    .opacity(m.id == chosen ? 1 : 0)
            }
            // The row under the pointer lights up, as in a menu, so it's plain which one a click picks.
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(hovered == m.id ? 1 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .id(m.id)
        .onHover { inside in
            if inside { hovered = m.id } else if hovered == m.id { hovered = nil }
        }
    }

    private static func price(_ m: ModelCatalog.Model) -> String {
        m.input == 0 && m.output == 0 ? "Free" : "\(dollars(m.input)) \u{00B7} \(dollars(m.output))"
    }

    /// Whole dollars without cents, the rest to the cent: "$2", "$0.10", "$1.40".
    private static func dollars(_ d: Double) -> String {
        if d > 0 && d < 0.01 { return "<$0.01" }
        return d.formatted(.currency(code: "USD").precision(.fractionLength(d == d.rounded() ? 0 : 2)))
    }
}
