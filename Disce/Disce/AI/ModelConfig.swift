import Foundation

/// Where requests go and with which key, the confirmed account, and the model for each tier. The key is the one saved
/// in Settings (kept in the Keychain), or else one built into a developer's own build from `Secrets.xcconfig`, which is
/// never committed. Release builds carry no key.
nonisolated struct ModelConfig: Sendable {
    /// Straight to Anthropic, or through OpenRouter to whichever model he picks.
    nonisolated enum Provider: String, Sendable, CaseIterable {
        case anthropic, openRouter

        var name: String { self == .anthropic ? "Anthropic" : "OpenRouter" }
        /// What Settings calls the default models, which are the same two whichever way they're reached.
        static let names = (quick: "Claude Sonnet 5.5", careful: "Claude Opus 5.5")
        /// The quick model and the careful one, by the provider's own names for them.
        var models: (quick: String, careful: String) {
            self == .anthropic ? ("claude-sonnet-5-5", "claude-opus-5-5") : ("anthropic/claude-sonnet-5.5", "anthropic/claude-opus-5.5")
        }
        var builtInKey: String? {
            (Bundle.main.object(forInfoDictionaryKey: self == .anthropic ? "DisceAnthropicKey" : "DisceOpenRouterKey") as? String)
                .flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    var provider: Provider
    var key: String?
    /// The Anthropic organisation ID that zero data retention was approved for.
    var zeroRetentionOrg: String?
    /// Neil accepted Anthropic's standard 30-day retention until zero retention is approved.
    var allowThirtyDays: Bool
    /// Live jobs' model, and the one for jobs run ahead of his reading.
    var quick: String
    var careful: String
    /// Ask the quick model, through OpenRouter, to think briefly, because it thinks at length unless told and a live
    /// reply has room for 1,024 tokens. Settings decides it from OpenRouter's list when he picks the model.
    var thinkBriefly: Bool

    init(key: String?, zeroRetentionOrg: String?, allowThirtyDays: Bool = false, provider: Provider = .anthropic,
         quick: String? = nil, careful: String? = nil, thinkBriefly: Bool = false) {
        self.provider = provider
        self.key = key.flatMap { $0.isEmpty ? nil : $0 }
        self.zeroRetentionOrg = zeroRetentionOrg.flatMap { $0.isEmpty ? nil : $0 }
        self.allowThirtyDays = allowThirtyDays
        self.quick = quick.flatMap { $0.isEmpty ? nil : $0 } ?? provider.models.quick
        self.careful = careful.flatMap { $0.isEmpty ? nil : $0 } ?? provider.models.careful
        self.thinkBriefly = provider == .openRouter && thinkBriefly
    }

    func model(_ tier: Gateway.Tier) -> String { tier == .live ? quick : careful }

    /// What the provider keeps of a request sent under this config, recorded on every grade.
    var retention: String { provider == .openRouter ? "OpenRouter ZDR" : zeroRetentionOrg != nil ? "zero" : "30 days" }

    /// Where Settings keeps the provider, OpenRouter's two models, and whether the quick one is asked to think briefly.
    static let providerKey = "modelProvider", quickKey = "openRouterQuickModel", carefulKey = "openRouterCarefulModel"
    static let thinkBrieflyKey = "openRouterQuickThinkBriefly"

    static var hasKey: Bool { bundle.key != nil }

    /// What Settings and the build hold now.
    static var bundle: ModelConfig {
        let saved = UserDefaults.standard
        let provider = Provider(rawValue: saved.string(forKey: providerKey) ?? "") ?? .anthropic
        return ModelConfig(key: Keychain.key(provider) ?? provider.builtInKey,
                           zeroRetentionOrg: Bundle.main.object(forInfoDictionaryKey: "DisceZeroRetentionOrg") as? String,
                           allowThirtyDays: (Bundle.main.object(forInfoDictionaryKey: "DisceAllowThirtyDayRetention") as? String) == "YES",
                           provider: provider,
                           quick: provider == .openRouter ? saved.string(forKey: quickKey) : nil,
                           careful: provider == .openRouter ? saved.string(forKey: carefulKey) : nil,
                           thinkBriefly: saved.bool(forKey: thinkBrieflyKey))
    }
}
