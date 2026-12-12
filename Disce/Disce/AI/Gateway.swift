import Foundation

/// The one door between Disce and a language model. Nothing else in the app talks to a model, so these rules hold
/// everywhere:
/// - **Zero retention, checked before anything is sent.** The key's account must be the one Neil had zero data
///   retention approved for. The gateway asks the API which account the key belongs to with a call that carries no
///   book text, and sends nothing else until the answer matches. Without a key or a confirmed account it refuses,
///   and the caller falls back to self-rating.
/// - **30-day retention only by Neil's explicit choice,** while zero retention is being approved. Every grade made
///   under it says so. Once a zero-retention account is configured, that check applies and the choice is ignored.
/// - **Only stateless calls, to two allowed endpoints.** Listing models (the account check) and sending one message.
///   No uploaded files, saved conversations, stored responses or batch jobs, and no cookies or cache on this Mac.
/// - **The least text.** One section or passage per request, never the whole book.
/// - **Fixed forms.** Every job gives the API a JSON schema its reply must follow (structured output; these models
///   don't allow forcing a tool call), and the caller checks what comes back.
actor Gateway {
    /// Live jobs (reading his answers, the tutor's next move, Ask) want speed; jobs run ahead of his reading (concepts
    /// and cold questions) want the best judgement and can take their time.
    nonisolated enum Tier: String, Sendable {
        case live, ahead
        var model: String {
            switch self {
            case .live: "claude-sonnet-5-5"
            case .ahead: "claude-opus-5-5"
            }
        }
    }

    nonisolated enum Refusal: Error, Equatable {
        case noKey
        /// No zero-retention account is configured, so nothing may leave the Mac.
        case notConfirmed
        /// The key belongs to an account other than the confirmed one (or the API didn't say which).
        case wrongAccount(String?)
        case notAllowed(String)
        case tooLong(Int)
        case http(Int)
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

    nonisolated static let allowed: Set<Endpoint> = [
        Endpoint(method: "GET", host: "api.anthropic.com", path: "/v1/models"),
        Endpoint(method: "POST", host: "api.anthropic.com", path: "/v1/messages"),
    ]

    /// One section is a few thousand words; more than this means a caller is sending too much of the book.
    nonisolated static let mostText = 16_000

    static let shared = Gateway(config: .bundle, transport: Network())

    private(set) var config: ModelConfig
    private let transport: any Transport
    private var confirmed = false

    init(config: ModelConfig, transport: any Transport) {
        self.config = config
        self.transport = transport
    }

    /// A key saved or cleared in Settings takes effect at once; its account is checked again before the next request.
    func use(key: String?) {
        config.key = key.flatMap { $0.isEmpty ? nil : $0 }
        confirmed = false
    }

    /// Asks the model to fill in `form`, and returns what it filled in as JSON for the caller to decode and check.
    /// `own` follows `text` and holds Disce's own words and the model's earlier work, such as a figure's script sent
    /// back to be fixed. `tokens` raises the reply's length for a form that holds a lot, such as a figure's script.
    /// `images`, PNGs, go before the text: pictures of a figure, for the look-back and the figure eval's judge.
    func fill(_ form: Form, tier: Tier, system: String, text: String, own: String = "", tokens: Int? = nil, images: [Data] = []) async throws -> Data {
        // The limit is on the book's text. The system is Disce's own fixed instructions, which for a figure carry the
        // whole figure skill, and `own` isn't the book's: a figure's script sent back with its section (6,000 characters
        // or so on a section of up to 11,000) went over the limit, so the rewrite of a long section's figure was refused.
        guard text.count <= Self.mostText else { throw Refusal.tooLong(text.count) }
        try await confirm()
        let pictures: [[String: Any]] = images.map {
            ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": $0.base64EncodedString()]]
        }
        let words = own.isEmpty ? text : "\(text)\n\n\(own)"
        let head: [String: Any] = [
            "model": tier.model,
            "max_tokens": tokens ?? (tier == .ahead ? 4096 : 1024),
            "system": system,
            "messages": [["role": "user", "content": images.isEmpty ? words as Any : (pictures + [["type": "text", "text": words]]) as Any]],
        ]
        // The form goes in byte for byte, because the model fills its fields in the order the schema gives them.
        // Parsed into a dictionary they come out in hash order: the label form went out as closer, showed, wrong, quote,
        // missing, so the grader decided whether he got closer before it had labelled what he showed.
        let body = try JSONSerialization.data(withJSONObject: head).dropLast()
            + Data(#","output_config":{"format":{"type":"json_schema","schema":"#.utf8) + form.schema + Data("}}}".utf8)
        // A job run ahead reads a whole section with the careful model; it may take minutes, and nobody is waiting. A
        // long reply, such as a figure's script after the thinking that works it out, takes longer still.
        let (data, _) = try await send("POST", "/v1/messages", body: body, timeout: tokens != nil ? 600 : tier == .ahead ? 300 : 60)
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = reply["content"] as? [[String: Any]],
              let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let filled = text.data(using: .utf8), (try? JSONSerialization.jsonObject(with: filled)) is [String: Any]
        else { throw Refusal.badReply }
        return filled
    }

    /// The account check: once per launch, before any book text is sent.
    private func confirm() async throws {
        guard !confirmed else { return }
        guard config.key != nil else { throw Refusal.noKey }
        guard let org = config.zeroRetentionOrg else {
            guard config.allowThirtyDays else { throw Refusal.notConfirmed }
            confirmed = true
            return
        }
        let (_, response) = try await send("GET", "/v1/models", body: nil)
        let account = response.value(forHTTPHeaderField: "anthropic-organization-id")
        guard account == org else { throw Refusal.wrongAccount(account) }
        confirmed = true
    }

    private func send(_ method: String, _ path: String, body: Data?, timeout: TimeInterval = 60) async throws -> (Data, HTTPURLResponse) {
        let endpoint = Endpoint(method: method, host: "api.anthropic.com", path: path)
        guard Self.allowed.contains(endpoint), let key = config.key,
              let url = URL(string: "https://\(endpoint.host)\(endpoint.path)") else { throw Refusal.notAllowed(path) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else { throw Refusal.http(response.statusCode) }
        return (data, response)
    }
}

/// The key and the confirmed account. The key is the one saved in Settings (kept in the Keychain), or else one built
/// into a developer's own build from `Secrets.xcconfig`, which is never committed. Release builds carry no key.
nonisolated struct ModelConfig: Sendable {
    var key: String?
    /// The Anthropic organisation ID that zero data retention was approved for.
    var zeroRetentionOrg: String?
    /// Neil accepted the standard 30-day retention until zero retention is approved.
    var allowThirtyDays: Bool

    init(key: String?, zeroRetentionOrg: String?, allowThirtyDays: Bool = false) {
        self.key = key.flatMap { $0.isEmpty ? nil : $0 }
        self.zeroRetentionOrg = zeroRetentionOrg.flatMap { $0.isEmpty ? nil : $0 }
        self.allowThirtyDays = allowThirtyDays
    }

    /// What the provider keeps of a request sent under this config, recorded on every grade.
    var retention: String { zeroRetentionOrg != nil ? "zero" : "30 days" }

    static let builtInKey = (Bundle.main.object(forInfoDictionaryKey: "DisceAnthropicKey") as? String).flatMap { $0.isEmpty ? nil : $0 }

    static var hasKey: Bool { Keychain.key != nil || builtInKey != nil }

    static let bundle = ModelConfig(key: Keychain.key ?? builtInKey,
                                    zeroRetentionOrg: Bundle.main.object(forInfoDictionaryKey: "DisceZeroRetentionOrg") as? String,
                                    allowThirtyDays: (Bundle.main.object(forInfoDictionaryKey: "DisceAllowThirtyDayRetention") as? String) == "YES")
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
