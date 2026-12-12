import Foundation

/// The OpenRouter models Settings offers: those with an endpoint that keeps nothing and can fill in a set form, which
/// are the only ones the gateway's requests can reach. Both lists are OpenRouter's public ones, read with no key and
/// none of the book, so they don't go through the gateway. Read once a launch, when Settings first needs them.
@Observable
final class ModelCatalog {
    nonisolated struct Model: Identifiable, Hashable, Sendable {
        /// OpenRouter's ID, such as "anthropic/claude-opus-5.5".
        let id: String
        /// "Claude Opus 5.5", without the maker OpenRouter puts in front.
        let name: String
        let maker: String
        /// Dollars per million tokens sent and received, at the cheapest endpoint a request can go to.
        let input: Double
        let output: Double
        let added: Date
        /// Whether its quick replies ask it to think briefly: it thinks at length unless told otherwise, and an endpoint
        /// Disce can reach takes the request. Gemini 4 Neon thought through 912 of a grade's 1,024 tokens, and the grade
        /// was cut off. Claude decides for itself how long to think, and Sonnet thought for none of a grade, so it keeps
        /// the setting the tutor was measured at.
        let thinkBriefly: Bool
    }

    enum State { case idle, loading, loaded([Model]), failed }

    static let shared = ModelCatalog()

    private(set) var state = State.idle

    func load() {
        switch state {
        case .loading, .loaded: return
        case .idle, .failed: break
        }
        state = .loading
        Task {
            do {
                let transport = Network()
                async let models = transport.send(URLRequest(url: URL(string: "https://openrouter.ai/api/v1/models")!, timeoutInterval: 30))
                async let endpoints = transport.send(URLRequest(url: URL(string: "https://openrouter.ai/api/v1/endpoints/zdr")!, timeoutInterval: 30))
                let ((m, mr), (e, er)) = try await (models, endpoints)
                let list = mr.statusCode == 200 && er.statusCode == 200 ? Self.parse(models: m, zeroRetention: e) : []
                state = list.isEmpty ? .failed : .loaded(list)
            } catch {
                state = .failed
            }
        }
    }

    func model(_ id: String) -> Model? {
        guard case .loaded(let list) = state else { return nil }
        return list.first { $0.id == id }
    }

    /// The models in `models` that some endpoint in `zeroRetention` serves with everything a request of the gateway's
    /// asks for, by maker and then newest first. A model whose only endpoints keep prompts, or can't hold a reply to a
    /// form, would refuse every request, as Qwen3.8 Max did.
    nonisolated static func parse(models: Data, zeroRetention: Data) -> [Model] {
        func rows(_ data: Data) -> [[String: Any]] {
            (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] ?? []
        }
        func price(_ pricing: Any?, _ key: String) -> Double? {
            ((pricing as? [String: Any])?[key] as? String).flatMap(Double.init).flatMap { $0 >= 0 ? $0 * 1_000_000 : nil }
        }
        let needs: Set = ["max_tokens", "response_format", "structured_outputs"]
        var cheapest: [String: (input: Double, output: Double)] = [:]
        // Models with an endpoint that also takes a setting for how long to think. Sent to any other, the setting gets
        // the request refused, since Disce asks only for endpoints that honour everything it sends.
        var tellable: Set<String> = []
        for endpoint in rows(zeroRetention) {
            let takes = Set(endpoint["supported_parameters"] as? [String] ?? [])
            guard let id = endpoint["model_id"] as? String, needs.isSubset(of: takes),
                  let input = price(endpoint["pricing"], "prompt"), let output = price(endpoint["pricing"], "completion") else { continue }
            if takes.contains("reasoning") { tellable.insert(id) }
            if let best = cheapest[id], best.input + best.output <= input + output { continue }
            cheapest[id] = (input, output)
        }
        func thinksAtLength(_ row: [String: Any]) -> Bool {
            guard let r = row["reasoning"] as? [String: Any],
                  r["mandatory"] as? Bool == true || r["default_enabled"] as? Bool == true,
                  (r["supported_efforts"] as? [String] ?? []).contains("low") else { return false }
            return !["none", "minimal", "low"].contains(r["default_effort"] as? String ?? "")
        }
        // OpenRouter names most models "Maker: Model"; one without a maker takes the one its ID's maker goes by elsewhere.
        let named = rows(models).compactMap { row -> (id: String, name: [String], created: TimeInterval, brief: Bool)? in
            guard let id = row["id"] as? String, cheapest[id] != nil else { return nil }
            let name = (row["name"] as? String ?? id).split(separator: ": ", maxSplits: 1).map(String.init)
            let brief = tellable.contains(id) && !id.hasPrefix("anthropic/") && thinksAtLength(row)
            return (id, name, row["created"] as? TimeInterval ?? 0, brief)
        }
        func prefix(_ id: String) -> String { String(id.prefix { $0 != "/" }) }
        let makers = Dictionary(named.filter { $0.name.count == 2 }.map { (prefix($0.id), $0.name[0]) }) { first, _ in first }
        return named.map { m in
            let cost = cheapest[m.id]!
            return Model(id: m.id, name: m.name.last!, maker: m.name.count == 2 ? m.name[0] : makers[prefix(m.id)] ?? prefix(m.id).capitalized,
                         input: cost.input, output: cost.output, added: Date(timeIntervalSince1970: m.created), thinkBriefly: m.brief)
        }
        .sorted { $0.maker != $1.maker ? $0.maker.localizedStandardCompare($1.maker) == .orderedAscending : $0.added > $1.added }
    }
}
