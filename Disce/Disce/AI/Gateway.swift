import Foundation

/// The one door between Disce and a language model, straight to Anthropic or through OpenRouter to the model he
/// picked. Nothing else in the app talks to a model (Settings only reads OpenRouter's public list of models, with no
/// key and none of the book), so these rules hold everywhere:
/// - **Zero retention, checked before anything is sent.** With Anthropic, the key's account must be the one Neil had
///   zero data retention approved for. The gateway asks the API which account the key belongs to with a call that
///   carries no book text, and sends nothing else until the answer matches. Through OpenRouter, every request
///   requires zero data retention, so OpenRouter routes it only to endpoints that keep nothing, or, where his
///   OpenRouter account allows it, keep prompts only to check for abuse; none trains on them. Without a key or a
///   confirmed account it refuses, and the caller falls back to self-rating.
/// - **30-day retention only by Neil's explicit choice,** while Anthropic approves zero retention. Every grade made
///   under it says so. Once a zero-retention account is configured, that check applies and the choice is ignored.
/// - **Only stateless calls, to three allowed endpoints.** Listing Anthropic's models (the account check), and
///   sending one message to Anthropic or OpenRouter. No uploaded files, saved conversations, stored responses or
///   batch jobs, and no cookies or cache on this Mac. The provider may hold Disce's own instructions in memory for up
///   to about an hour between figures (`reused`), which zero retention allows; never the book's words.
/// - **The least text.** One section or passage per request, never the whole book.
/// - **Fixed forms.** Every job gives the API a JSON schema its reply must follow (structured output; these models
///   don't allow forcing a tool call), and the caller checks what comes back.
actor Gateway {
    /// Live jobs (reading his answers, the tutor's next move, Ask) want speed; jobs run ahead of his reading (concepts
    /// and cold questions) want the best judgement and can take their time.
    nonisolated enum Tier: String, Sendable {
        case live, ahead
    }

    nonisolated enum Refusal: Error, Equatable {
        case noKey
        /// No zero-retention account is configured, so nothing may leave the Mac.
        case notConfirmed
        /// The key belongs to an account other than the confirmed one (or the API didn't say which).
        case wrongAccount(String?)
        case notAllowed(String)
        case tooLong(Int)
        /// The API's status, and what it said was wrong, such as a spent usage limit or a model with no
        /// zero-retention provider.
        case http(Int, String)
        case badReply
    }

    /// A fixed form for the model to fill in: the JSON schema its reply must follow.
    nonisolated struct Form: Sendable {
        let name: String
        let description: String
        let schema: Data
    }

    nonisolated struct Endpoint: Hashable, Sendable {
        let method: String
        let host: String
        let path: String
    }

    nonisolated static let anthropicModels = Endpoint(method: "GET", host: "api.anthropic.com", path: "/v1/models")
    nonisolated static let anthropicMessages = Endpoint(method: "POST", host: "api.anthropic.com", path: "/v1/messages")
    nonisolated static let openRouterChat = Endpoint(method: "POST", host: "openrouter.ai", path: "/api/v1/chat/completions")
    nonisolated static let allowed: Set<Endpoint> = [anthropicModels, anthropicMessages, openRouterChat]

    /// One section is a few thousand words; more than this means a caller is sending too much of the book.
    nonisolated static let mostText = 16_000

    static let shared = Gateway(config: .bundle, transport: Network(),
                                record: { await UsageLog.shared.add($0, form: $1, model: $2) })

    private(set) var config: ModelConfig
    private let transport: any Transport
    /// Told what each answered request took, with its form's name and its model.
    private let record: @Sendable (Spend, String, String) async -> Void
    private var confirmed = false

    init(config: ModelConfig, transport: any Transport, record: @escaping @Sendable (Spend, String, String) async -> Void = { _, _, _ in }) {
        self.config = config
        self.transport = transport
        self.record = record
    }

    /// What's saved in Settings takes effect at once; the account is checked again before the next request.
    func use(_ config: ModelConfig) {
        self.config = config
        confirmed = false
    }

    /// Asks the model to fill in `form`, and returns what it filled in as JSON for the caller to decode and check.
    /// `own` follows `text` and holds Disce's own words and the model's earlier work, such as a figure's script sent
    /// back to be fixed. `tokens` raises the reply's length for a form that holds a lot, such as a figure's script.
    /// `effort` is how hard the provider's own model thinks, when its default takes longer than the job is worth; one he
    /// chose himself may not take the setting, and OpenRouter would refuse the request.
    /// `reused` says the same long `system` is likely to be sent again, such as the figure skill: Claude then keeps it,
    /// and using it again costs a twentieth or a tenth of its price. It matches the text exactly, so a changed `system`
    /// is never answered from an old copy.
    /// `images`, PNGs, go before the text: pictures of a figure, for the look-back and the figure eval's judge.
    /// `cancelled` is asked just before the book's text goes out: work for a window that has closed by then sends nothing.
    func fill(_ form: Form, tier: Tier, system: String, text: String, own: String = "", tokens: Int? = nil, effort: String? = nil, reused: Bool = false,
              images: [Data] = [], cancelled: @escaping @Sendable () -> Bool = { false }) async throws -> Data {
        // The limit is on the book's text. The system is Disce's own fixed instructions, which for a figure carry the
        // whole figure skill, and `own` isn't the book's: a figure's script sent back with a long section would
        // otherwise go over it.
        guard text.count <= Self.mostText else { throw Refusal.tooLong(text.count) }
        try await confirm()
        // The account check can take a while; the window may have closed meanwhile.
        guard !cancelled() else { throw CancellationError() }
        let words = own.isEmpty ? text : "\(text)\n\n\(own)"
        // Thinking counts too: at 1,024, Go Deeper's replies were cut off mid-sentence. Only what's used is paid for.
        let model = config.model(tier), most = tokens ?? 4096
        // A job run ahead reads a whole section with the careful model; it may take minutes, and nobody is waiting. A
        // long reply, such as a figure's script after the thinking that works it out, takes longer still.
        let timeout: TimeInterval = tokens != nil ? 600 : tier == .ahead ? 300 : 60
        // The form goes in byte for byte, because the model fills its fields in the order the schema gives them.
        // Parsed into a dictionary they'd come out in hash order, and the grader could decide whether he got closer
        // before labelling what he showed.
        let reply: String?
        let used: Spend
        // Only Claude is asked to keep them: the other makers' models mostly do so unasked, on terms of their own.
        let keep = reused && (config.provider == .anthropic || model.hasPrefix("anthropic/"))
        // Work run ahead comes as he reads, often more than five minutes apart, so it's kept an hour from each use: twice
        // the price to store, paid back by the third request. What he asks for comes singly or close together, and is
        // kept five minutes, for a quarter more.
        let kept = tier == .ahead ? ["type": "ephemeral", "ttl": "1h"] : ["type": "ephemeral"]
        let rules: Any = keep ? [["type": "text", "text": system, "cache_control": kept] as [String: Any]] : system
        switch config.provider {
        case .anthropic:
            let pictures: [[String: Any]] = images.map {
                ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": $0.base64EncodedString()]]
            }
            let head: [String: Any] = [
                "model": model, "max_tokens": most, "system": rules,
                "messages": [["role": "user", "content": images.isEmpty ? words as Any : (pictures + [["type": "text", "text": words]]) as Any]],
            ]
            let body = try JSONSerialization.data(withJSONObject: head).dropLast()
                + Data(#","output_config":{\#(effort.map { #""effort":"\#($0)","# } ?? "")"format":{"type":"json_schema","schema":"#.utf8) + form.schema + Data("}}}".utf8)
            let (data, _) = try await send(Self.anthropicMessages, body: body, timeout: timeout)
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            used = .anthropic(json?["usage"] as? [String: Any], model: model)
            let content = json?["content"] as? [[String: Any]]
            reply = content?.first { $0["type"] as? String == "text" }?["text"] as? String
        case .openRouter:
            let pictures: [[String: Any]] = images.map {
                ["type": "image_url", "image_url": ["url": "data:image/png;base64,\($0.base64EncodedString())"]]
            }
            var head: [String: Any] = [
                "model": model, "max_tokens": most,
                "messages": [["role": "system", "content": rules],
                             ["role": "user", "content": images.isEmpty ? words as Any : (pictures + [["type": "text", "text": words]]) as Any]],
                // Only endpoints that keep nothing, and only ones that hold the reply to the form.
                "provider": ["zdr": true, "require_parameters": true],
                // The reply says what the request cost, which Settings adds up.
                "usage": ["include": true],
            ]
            // Claude has several hosts there, each with its own memory. One name for these requests keeps them on one host.
            if keep { head["session_id"] = "disce-\(form.name)" }
            // Its thinking counts against the reply's tokens: a model left to think at length, such as Gemini 4 Neon,
            // cuts its grades off before the tutor speaks.
            if tier == .live && config.thinkBriefly { head["reasoning"] = ["effort": "low"] }
            else if let effort, model == config.provider.models.quick || model == config.provider.models.careful { head["reasoning"] = ["effort": effort] }
            let body = try JSONSerialization.data(withJSONObject: head).dropLast()
                + Data(#","response_format":{"type":"json_schema","json_schema":{"name":"\#(form.name)","strict":true,"schema":"#.utf8)
                + form.schema + Data("}}}".utf8)
            let (data, _) = try await send(Self.openRouterChat, body: body, timeout: timeout)
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            used = .openRouter(json?["usage"] as? [String: Any])
            let choices = json?["choices"] as? [[String: Any]]
            reply = (choices?.first?["message"] as? [String: Any])?["content"] as? String
        }
        // Counted before the reply is read: one that can't be used was paid for too.
        await record(used, form.name, model)
        if let book = ShowMeBook.id {
            await MainActor.run { ShowMeStatus.shared.add(book: book, tokens: used.sent + used.received, cost: used.priced > 0 ? used.cost : nil) }
        }
        guard let filled = reply.flatMap(Self.object) else { throw Refusal.badReply }
        return filled
    }

    /// Whether a tier's model answers under these rules, with one tiny form and no book text: nil when it does, or
    /// what went wrong, such as a model ID OpenRouter doesn't know or one with no zero-retention provider.
    func check(_ tier: Tier) async -> String? {
        do {
            _ = try await fill(Self.checkForm, tier: tier, system: "Fill in the form.", text: "Is this working?")
            return nil
        } catch {
            return Self.reason(error)
        }
    }

    /// Why a request failed, in a sentence: the provider's own words when it gave some.
    nonisolated static func reason(_ error: any Error) -> String {
        guard let refusal = error as? Refusal else {
            switch (error as? URLError)?.code {
            case nil: return "\(error)"
            case .notConnectedToInternet: return "This Mac is offline."
            case .networkConnectionLost: return "The connection dropped before the model answered."
            case .timedOut: return "The model took too long to answer."
            default: return "Disce couldn\u{2019}t reach the model\u{2019}s provider."
            }
        }
        switch refusal {
        case .http(let code, let message): return message.isEmpty ? "The provider answered with error \(code)." : message
        case .noKey: return "There\u{2019}s no key to send with."
        case .notConfirmed: return "No zero-retention account is set up for this key, so Disce sends nothing."
        case .wrongAccount: return "This key belongs to another Anthropic account than the zero-retention one."
        case .badReply: return "Its reply didn\u{2019}t follow Disce\u{2019}s form."
        case .notAllowed, .tooLong: return "\(refusal)"
        }
    }

    /// Why a request failed, when it's the key or the account and Settings is where to put it right: nil when it may
    /// work next time, such as no connection.
    nonisolated static func inSettings(_ error: any Error) -> String? {
        switch error as? Refusal {
        case .noKey?, .notConfirmed?, .wrongAccount?: return reason(error)
        case .http(let code, _)? where [401, 402, 403].contains(code) || brief(error) == "the key is out of credit":
            let b = brief(error)
            return b.prefix(1).uppercased() + b.dropFirst() + "."
        default: return nil
        }
    }

    /// The same in a few words, to follow \u{201C}Show Me stopped:\u{201D} at the reader's foot.
    nonisolated static func brief(_ error: any Error) -> String {
        guard let refusal = error as? Refusal else { return error is URLError ? "no connection" : "a request failed" }
        switch refusal {
        case .noKey: return "no API key"
        case .http(let code, let message):
            let m = message.lowercased()
            if code == 402 || m.contains("credit") || m.contains("limit") || m.contains("balance") { return "the key is out of credit" }
            return code == 401 || code == 403 ? "the key wasn\u{2019}t accepted" : "the provider refused a request"
        case .badReply: return "the model\u{2019}s reply was unreadable"
        default: return "a request was refused"
        }
    }

    nonisolated static let checkForm = Form(name: "check", description: "Whether this works.", schema: Data("""
        {"type": "object", "required": ["working"], "additionalProperties": false, "properties": {"working": {"type": "boolean"}}}
        """.utf8))

    /// The JSON object a reply holds. Some of OpenRouter's providers take the form as a strong hint rather than
    /// enforcing it, and wrap the object in a code fence.
    nonisolated static func object(_ reply: String) -> Data? {
        guard let a = reply.firstIndex(of: "{"), let b = reply.lastIndex(of: "}"), a < b,
              let data = String(reply[a...b]).data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
        else { return nil }
        return data
    }

    /// The account check: once per launch, before any book text is sent.
    private func confirm() async throws {
        guard !confirmed else { return }
        guard config.key != nil else { throw Refusal.noKey }
        // OpenRouter has no account to check: each request carries its own zero-retention requirement.
        if config.provider == .openRouter {
            confirmed = true
            return
        }
        guard let org = config.zeroRetentionOrg else {
            guard config.allowThirtyDays else { throw Refusal.notConfirmed }
            confirmed = true
            return
        }
        let (_, response) = try await send(Self.anthropicModels, body: nil)
        let account = response.value(forHTTPHeaderField: "anthropic-organization-id")
        guard account == org else { throw Refusal.wrongAccount(account) }
        confirmed = true
    }

    private func send(_ endpoint: Endpoint, body: Data?, timeout: TimeInterval = 60) async throws -> (Data, HTTPURLResponse) {
        guard Self.allowed.contains(endpoint), let key = config.key,
              let url = URL(string: "https://\(endpoint.host)\(endpoint.path)") else { throw Refusal.notAllowed(endpoint.path) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = endpoint.method
        request.httpBody = body
        if endpoint == Self.openRouterChat {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let (data, response): (Data, HTTPURLResponse)
        do { (data, response) = try await transport.send(request) } catch let error as URLError {
            // An offline Mac isn't a fault; a request cut off on the way is worth knowing about.
            if ![.notConnectedToInternet, .cancelled].contains(error.code) {
                let host = endpoint.host
                await MainActor.run { Reports.shared.note("model request cut off", "\(host) \(error.code.rawValue)") }
            }
            throw error
        }
        guard (200..<300).contains(response.statusCode) else {
            let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            let status = response.statusCode, host = endpoint.host
            await MainActor.run { Reports.shared.note("model request failed", "\(host) \(status)") }
            throw Refusal.http(response.statusCode, error?["message"] as? String ?? "")
        }
        return (data, response)
    }
}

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

nonisolated protocol Transport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// An ephemeral session: no cookies, no cache, nothing written to disk on this Mac.
nonisolated struct Network: Transport {
    private let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Gateway.Refusal.badReply }
        return (data, http)
    }
}
