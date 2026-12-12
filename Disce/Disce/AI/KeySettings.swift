import Security
import SwiftUI

/// The Anthropic key saved in Settings. It lives in this Mac's Keychain, never in the app or a file beside the books.
nonisolated enum Keychain {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.neilohene.disce.anthropic"]
    }

    static var key: String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    /// Saves `key`, or removes the saved one when it is empty. Says whether the Keychain took it.
    @discardableResult
    static func set(_ key: String) -> Bool {
        SecItemDelete(item as CFDictionary)
        guard !key.isEmpty else { return true }
        var add = item
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Disce: Anthropic API key"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// Disce › Settings (⌘,): where a reader gives Ask, the tutor and the grader their Anthropic key.
struct KeySettings: View {
    @State private var key = Keychain.key ?? ""
    @State private var saved = Keychain.key ?? ""
    @State private var failed = false
    @AppStorage(FigureWriter.key) private var showMe = false

    var body: some View {
        Form {
            Section {
                SecureField("Anthropic API key", text: $key, prompt: Text("sk-ant-\u{2026}"))
                    .onSubmit(save)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ask, the tutor and the grader use it. It stays in this Mac\u{2019}s Keychain and goes only to Anthropic, with a section of the book at a time, never the whole book. Without a key, practice falls back to rating yourself.")
                        .foregroundStyle(.secondary)
                    Link("Create a key at console.anthropic.com", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                    if failed {
                        Text("The Keychain didn\u{2019}t take the key. Try again.").foregroundStyle(.red)
                    }
                }
                .font(.callout)
            }
            Section {
                Toggle("Write Show Me figures as I read", isOn: $showMe)
                    // Open books start writing from where they are, or stop.
                    .onChange(of: showMe) { NotificationCenter.default.post(name: .disceFigures, object: nil) }
            } footer: {
                Text("For the mechanism a section is about, Disce writes a figure you can work, a section ahead of your reading and pitched at your level. A coral mark beside the passage opens it. Each figure is one long request to the careful model, so it uses more of the key\u{2019}s credit than Ask.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed == saved)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        let k = trimmed
        failed = !Keychain.set(k)
        guard !failed else { return }
        saved = k
        key = k
        Task { await Gateway.shared.use(key: k.isEmpty ? ModelConfig.builtInKey : k) }
    }
}
