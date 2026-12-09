import Foundation
import Testing
@testable import Disce

/// Stands in for the network: answers the account check with `org`, and a message with `reply` as the tool's input.
private actor Fake: Transport {
    let org: String?
    let reply: [String: Any]
    private(set) var sent: [URLRequest] = []

    init(org: String?, reply: [String: Any] = [:]) {
        self.org = org
        self.reply = reply
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sent.append(request)
        let headers = org.map { ["anthropic-organization-id": $0] } ?? [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
        let body: Any = request.url!.path == "/v1/models" ? ["data": []]
            : ["content": [["type": "text", "text": String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)]]]
        return (try JSONSerialization.data(withJSONObject: body), response)
    }

    var lastBody: Data? { sent.last?.httpBody }
}

private func json(_ d: Data) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: d) as? [String: Any]) }

private let passage = """
    TCP\u{2019}s congestion window limits how much unacknowledged data a sender may have in the network. \
    When a loss is detected, the sender halves its congestion window.
    """
private let answer = "It sends less after something gets lost, like halving how much it has out."
private let confirmed = ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr")

struct GatewayTests {
    @Test func `nothing about the book is sent until the key's account is the zero-retention one`() async {
        // No confirmed account: nothing at all goes out.
        let none = Fake(org: "org-zdr")
        let unconfirmed = await Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: ""), transport: none)
            .label(answer, concept: "Congestion window", passage: passage)
        #expect(unconfirmed == .selfRate("\(Gateway.Refusal.notConfirmed)"))
        #expect(await none.sent.isEmpty)

        // A key from another account: only the account check goes out, and it carries no book text.
        let other = Fake(org: "org-ordinary")
        let wrong = await Gateway(config: confirmed, transport: other).label(answer, concept: "Congestion window", passage: passage)
        #expect(wrong == .selfRate("\(Gateway.Refusal.wrongAccount("org-ordinary"))"))
        let sent = await other.sent
        #expect(sent.map(\.url!.path) == ["/v1/models"])
        #expect(sent[0].httpBody == nil)
    }

    @Test func `a confirmed account sends one passage to Sonnet and keeps a label whose quote is in the book`() async throws {
        // The model's quote uses straight quotes and a line break where the book has a curly apostrophe: same words.
        let fake = Fake(org: "org-zdr", reply: ["showed": "idea", "missing": "the term congestion window",
                                                "quote": "the sender halves\nits congestion window"])
        let graded = await Gateway(config: confirmed, transport: fake).label(answer, concept: "Congestion window", passage: passage)
        #expect(graded == .model(Verdict(showed: .idea, quote: "the sender halves\nits congestion window",
                                       missing: "the term congestion window"), model: "claude-sonnet-5-5", retention: "zero"))

        let message = try json(#require(await fake.lastBody))
        #expect(message["model"] as? String == "claude-sonnet-5-5")
        let sentText = (message["messages"] as? [[String: Any]])?.first?["content"] as? String ?? ""
        #expect(sentText.contains(passage))
        // Stateless: one message and a fixed reply schema, nothing that asks the provider to keep anything.
        #expect(Set(message.keys) == ["model", "max_tokens", "system", "messages", "output_config"])
        #expect(await fake.sent.allSatisfy { $0.url!.host == "api.anthropic.com" })
    }

    @Test func `a reply that quotes words the book doesn't have, or breaks the form, falls back to self-rating`() async {
        let invented = Fake(org: "org-zdr", reply: ["showed": "terms", "missing": "", "quote": "the sender doubles its window"])
        #expect(await Gateway(config: confirmed, transport: invented).label(answer, concept: "c", passage: passage)
                == .selfRate("reply failed the checks"))

        let offForm = Fake(org: "org-zdr", reply: ["showed": "mastered", "missing": "", "quote": "the sender halves its congestion window"])
        #expect(await Gateway(config: confirmed, transport: offForm).label(answer, concept: "c", passage: passage)
                == .selfRate("reply failed the checks"))

        // Too short to count as evidence, though it is in the passage.
        #expect(!Grounding.quoted("the sender", in: passage))
    }

    @Test func `30-day retention sends only when chosen, says so on each grade, and gives way to a zero-retention account`() async {
        let chosen = Fake(org: "org-ordinary", reply: ["showed": "terms", "missing": "", "quote": "the sender halves its congestion window"])
        let graded = await Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: nil, allowThirtyDays: true), transport: chosen)
            .label(answer, concept: "c", passage: passage)
        #expect(graded == .model(Verdict(showed: .terms, quote: "the sender halves its congestion window", missing: ""),
                                 model: "claude-sonnet-5-5", retention: "30 days"))

        // With a zero-retention account set, the account check rules even if 30 days was also allowed.
        let strict = Fake(org: "org-ordinary", reply: ["showed": "terms", "missing": "", "quote": "the sender halves its congestion window"])
        let refused = await Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr", allowThirtyDays: true), transport: strict)
            .label(answer, concept: "c", passage: passage)
        #expect(refused == .selfRate("\(Gateway.Refusal.wrongAccount("org-ordinary"))"))
        #expect(await strict.sent.map(\.url!.path) == ["/v1/models"])
    }

    @Test func `jobs run ahead of reading go to Opus, and a caller can't send a whole book`() async throws {
        let fake = Fake(org: "org-zdr", reply: ["showed": "idea", "missing": "", "quote": "x"])
        let gateway = Gateway(config: confirmed, transport: fake)
        _ = try await gateway.fill(Gateway.labelForm, tier: .ahead, system: "", text: passage)
        #expect(try json(#require(await fake.lastBody))["model"] as? String == "claude-opus-5-5")

        let before = await fake.sent.count
        await #expect(throws: Gateway.Refusal.tooLong(Gateway.mostText + 1)) {
            try await gateway.fill(Gateway.labelForm, tier: .live, system: "", text: String(repeating: "a", count: Gateway.mostText + 1))
        }
        #expect(await fake.sent.count == before)
    }
}
