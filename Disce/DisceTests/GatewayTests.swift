import Foundation
import Testing
@testable import BookKit
@testable import Disce

/// Stands in for the network: answers the account check with `org`, and a message with `reply` as what the model
/// filled in, in Anthropic's shape or OpenRouter's. With `error`, it refuses every request with that message.
private actor Fake: Transport {
    let org: String?
    let reply: [String: Any]
    let error: String?
    let usage: [String: Any]
    private(set) var sent: [URLRequest] = []

    init(org: String?, reply: [String: Any] = [:], error: String? = nil, usage: [String: Any] = [:]) {
        self.org = org
        self.reply = reply
        self.error = error
        self.usage = usage
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sent.append(request)
        let headers = org.map { ["anthropic-organization-id": $0] } ?? [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: error == nil ? 200 : 404, httpVersion: nil, headerFields: headers)!
        let text = String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
        let body: Any = if let error { ["error": ["message": error, "code": 404]] } else {
            switch request.url!.path {
            case "/v1/models": ["data": []]
            case "/api/v1/chat/completions": ["choices": [["message": ["role": "assistant", "content": text]]], "usage": usage] as [String: Any]
            default: ["content": [["type": "text", "text": text]], "usage": usage] as [String: Any]
            }
        }
        return (try JSONSerialization.data(withJSONObject: body), response)
    }

    var lastBody: Data? { sent.last?.httpBody }
}

/// A model that takes two seconds over each message, as the careful one writing a section does.
private actor Slow: Transport {
    let then: Fake
    init(_ then: Fake) { self.then = then }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if request.url?.path != "/v1/models" { try await Task.sleep(for: .seconds(2)) }
        return try await then.send(request)
    }
}

private func json(_ d: Data) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: d) as? [String: Any]) }

/// A connection that fails with these errors, in turn, before it reaches `then`.
private actor Flaky: Transport {
    private var failing: [URLError.Code]
    let then: Fake
    private(set) var tries = 0

    init(_ failing: [URLError.Code], then: Fake) {
        self.failing = failing
        self.then = then
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // The account check isn't what's being tried.
        guard request.url?.path != "/v1/models" else { return try await then.send(request) }
        tries += 1
        if !failing.isEmpty { throw URLError(failing.removeFirst()) }
        return try await then.send(request)
    }
}

private let passage = """
    TCP\u{2019}s congestion window limits how much unacknowledged data a sender may have in the network. \
    When a loss is detected, the sender halves its congestion window.
    """
private let answer = "It sends less after something gets lost, like halving how much it has out."
private let confirmed = ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr")

private actor Tally {
    private(set) var all: [(spend: Spend, form: String, model: String)] = []
    func add(_ s: Spend, _ form: String, _ model: String) { all.append((s, form, model)) }
}

struct GatewayTests {
    /// Anthropic counts tokens and Disce prices them; OpenRouter says what it charged. A reply Disce can't use was
    /// paid for, so it counts; a request the provider refused wasn't.
    @Test func `each answered request is counted with its job, tokens and cost`() async throws {
        let tally = Tally()
        let record: @Sendable (Spend, String, String) async -> Void = { await tally.add($0, $1, $2) }
        func send(_ config: ModelConfig, _ f: Fake, _ tier: Gateway.Tier) async {
            _ = try? await Gateway(config: config, transport: f, record: record).fill(Gateway.checkForm, tier: tier, system: "", text: "x")
        }
        let tokens = ["input_tokens": 3_000, "output_tokens": 500]
        await send(confirmed, Fake(org: "org-zdr", usage: tokens), .live)
        await send(confirmed, Fake(org: "org-zdr", usage: tokens), .ahead)
        await send(confirmed, Fake(org: "org-zdr", error: "overloaded", usage: tokens), .live)
        let router = ModelConfig(key: "sk-or", zeroRetentionOrg: nil, provider: .openRouter, quick: "maker/model")
        await send(router, Fake(org: nil, usage: ["prompt_tokens": 70, "completion_tokens": 9, "cost": 0.25]), .live)
        await send(router, Fake(org: nil, usage: ["prompt_tokens": 70, "completion_tokens": 9]), .live)
        let all = await tally.all
        #expect(all.map(\.model) == ["claude-sonnet-5-5", "claude-opus-5-5", "maker/model", "maker/model"])
        #expect(all.allSatisfy { $0.form == "check" && $0.spend.requests == 1 })
        #expect(all.map(\.spend.sent) == [3_000, 3_000, 70, 70] && all.map(\.spend.received) == [500, 500, 9, 9])
        // $2 and $10 a million for the quick model, $4 and $20 for the careful one.
        #expect(zip(all.map(\.spend.cost), [0.011, 0.022, 0.25, 0]).allSatisfy { abs($0 - $1) < 1e-9 })
        #expect(all.map(\.spend.priced) == [1, 1, 1, 0])
    }

    /// Claude keeps the figure skill between figures only when it's marked, and only Disce's own words are: the book's
    /// go unmarked. A model from another maker gets the plain request it always had.
    @Test func `long instructions sent again are marked for Claude to keep, and the book's words never are`() async throws {
        func sent(_ config: ModelConfig, reused: Bool, _ tier: Gateway.Tier = .live) async throws -> [String: Any] {
            let f = Fake(org: "org-zdr")
            _ = try? await Gateway(config: config, transport: f).fill(Gateway.figureForm, tier: tier, system: "Rules.", text: passage, reused: reused)
            return try json(#require(await f.lastBody))
        }
        func router(_ model: String) -> ModelConfig { ModelConfig(key: "sk-or", zeroRetentionOrg: nil, provider: .openRouter, quick: model) }
        func isKept(_ rules: Any?, _ how: [String: String] = ["type": "ephemeral"]) -> Bool {
            let block = (rules as? [[String: Any]])?.first
            return block?["text"] as? String == "Rules." && (block?["cache_control"] as? [String: String]) == how
        }
        let direct = try await sent(confirmed, reused: true)
        #expect(isKept(direct["system"]))
        #expect((direct["messages"] as? [[String: Any]])?.first?["content"] as? String == passage)
        // Drawn ahead, figures come further apart than five minutes.
        #expect(isKept(try await sent(confirmed, reused: true, .ahead)["system"], ["type": "ephemeral", "ttl": "1h"]))
        #expect(try await sent(confirmed, reused: false)["system"] as? String == "Rules.")

        let claude = try await sent(router("anthropic/claude-sonnet-5.5"), reused: true)
        let messages = try #require(claude["messages"] as? [[String: Any]])
        #expect(isKept(messages[0]["content"]) && messages[1]["content"] as? String == passage)
        #expect(claude["session_id"] != nil)
        let other = try await sent(router("maker/model"), reused: true)
        #expect((other["messages"] as? [[String: Any]])?.first?["content"] as? String == "Rules." && other["session_id"] == nil)
    }

    /// Anthropic counts kept instructions apart from the rest, each at its own price.
    @Test func `instructions kept between requests are counted, at what storing and using them costs`() {
        let first = Spend.anthropic(["input_tokens": 1_000, "cache_creation_input_tokens": 10_000, "output_tokens": 100], model: "claude-opus-5-5")
        let next = Spend.anthropic(["input_tokens": 1_000, "cache_read_input_tokens": 10_000, "output_tokens": 100], model: "claude-opus-5-5")
        let hour = Spend.anthropic(["input_tokens": 1_000, "cache_creation_input_tokens": 10_000, "output_tokens": 100,
                                    "cache_creation": ["ephemeral_5m_input_tokens": 0, "ephemeral_1h_input_tokens": 10_000]], model: "claude-opus-5-5")
        // Stored for an hour, $8 a million.
        #expect(hour.sent == 11_000 && abs(hour.cost - 0.086) < 1e-9)
        #expect(first.sent == 11_000 && next.sent == 11_000)
        // At $4 a million sent, $5 stored, $0.20 used again and $20 received.
        #expect(abs(first.cost - 0.056) < 1e-9 && abs(next.cost - 0.008) < 1e-9)
    }

    @MainActor @Test func `usage is kept by day, and a span counts today and the days before it`() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let now = Date(), log = UsageLog(at: file)
        func ago(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: -days, to: now)! }
        for (days, form, cost) in [(0, "ask_answer", 1.0), (0, "ask_answer", 1.0), (6, "tutor_move", 3.0), (7, "bridge", 5.0)] {
            log.add(Spend(requests: 1, sent: 10, received: 1, cost: cost, priced: 1), form: form, model: "m", at: ago(days))
        }
        let kept = UsageLog(at: file)
        func jobs(_ days: Int?) -> [String] {
            kept.totals(days: days, now: now) { UsageLog.job($0.form) }.map { "\($0.name) \($0.spend.requests) \($0.spend.cost)" }
        }
        #expect(jobs(1) == ["Ask 2 2.0"])
        #expect(jobs(7) == ["Tutor 1 3.0", "Ask 2 2.0"])
        #expect(jobs(nil) == ["Tutor 2 8.0", "Ask 2 2.0"])
    }

    /// Ask that fails on the key says why and sends him to Settings; one that may work next time says nothing more.
    @Test func `Ask says why when the key is the trouble, and only then`() async throws {
        let here = Passage(spine: 7, start: 0, text: passage, chapter: "Congestion", chapterKey: 7, page: "263")
        func ask(_ f: Fake) async -> AskTurn? {
            await Gateway(config: confirmed, transport: f).ask(.question, question: "Why halve it?",
                                                               selected: "halves its congestion window", around: [here], before: [])
        }
        let other = try #require(await ask(Fake(org: "org-someone-else")))
        #expect(other.failed && other.why?.contains("another Anthropic account") == true)
        #expect(await ask(Fake(org: "org-zdr", error: "overloaded")) == nil)
    }

    /// Settings says what's wrong with a key in plain words, not in the provider's; a model the provider names stays
    /// in its words, and a busy hour is no empty account.
    @Test func `a refused or spent key is said plainly, and other refusals in the provider's words`() {
        let said = { (code: Int, message: String) in Gateway.reason(Gateway.Refusal.http(code, message)) }
        #expect(said(401, "invalid x-api-key") == "This key wasn\u{2019}t accepted. Check it was pasted whole, or make a new one.")
        #expect(said(400, "Your credit balance is too low to access the Anthropic API.").hasPrefix("This key is out of credit."))
        #expect(said(402, "Insufficient credits").hasPrefix("This key is out of credit."))
        #expect(said(429, "Number of requests has exceeded your rate limit") == "Number of requests has exceeded your rate limit")
        #expect(said(404, "model: claude-x not found") == "model: claude-x not found")
    }

    /// A plain question thinks at medium effort, twice as fast and as good; going deeper keeps the model's default.
    @Test func `Ask thinks less for a plain question than for going deeper`() async throws {
        let here = Passage(spine: 7, start: 0, text: passage, chapter: "Congestion", chapterKey: 7, page: "263")
        func effort(_ depth: Depth) async throws -> String? {
            let f = Fake(org: "org-zdr", reply: ["check": false, "answer": "It cuts the window in half.",
                                                 "quotes": ["the sender halves its congestion window"], "beyond": "", "show": ""])
            _ = await Gateway(config: confirmed, transport: f).ask(depth, question: "Why halve it?", selected: "halves its congestion window",
                                                                   around: [here], before: [])
            let sent = try #require(await f.lastBody)
            let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
            return (body["output_config"] as? [String: Any])?["effort"] as? String
        }
        #expect(try await effort(.question) == "medium")
        #expect(try await effort(.deeper) == nil)
    }

    /// A connection that drops is tried once more; one that won't come back is named as the network, not the book.
    @Test func `Ask tries a dropped connection again, and says so when it stays down`() async throws {
        let here = Passage(spine: 7, start: 0, text: passage, chapter: "Congestion", chapterKey: 7, page: "263")
        func ask(failing: [URLError.Code]) async -> (AskTurn?, Int) {
            let f = Flaky(failing, then: Fake(org: "org-zdr", reply: ["check": false, "answer": "It cuts the window in half.",
                                                                      "quotes": ["the sender halves its congestion window"], "beyond": "", "show": ""]))
            let t = await Gateway(config: confirmed, transport: f).ask(.question, question: "Why halve it?",
                                                                       selected: "halves its congestion window", around: [here], before: [])
            return (t, await f.tries)
        }
        let (dropped, n) = await ask(failing: [.networkConnectionLost])
        #expect(dropped?.answer == "It cuts the window in half." && n == 2)
        // Waiting a whole timeout a second time is worse than saying so.
        let (slow, once) = await ask(failing: [.timedOut])
        #expect(slow?.failed == true && slow?.trouble == "The model took too long to answer." && once == 1)
        let (down, twice) = await ask(failing: [.cannotFindHost, .cannotFindHost])
        #expect(down?.failed == true && down?.why == nil && down?.trouble?.contains("couldn\u{2019}t reach") == true && twice == 2)
    }

    /// What he saved is offered when a section is done: not on the way into its own parts, nor going back.
    @Test(arguments: [(0, 1, nil), (1, 2, 1), (2, 3, nil), (3, 5, 2), (3, 6, 0), (1, 6, 0), (6, 1, nil), (2, 2, nil)] as [(Int, Int, Int?)])
    func `a section ends when he reads past it, not into its parts`(from: Int, to: Int, finished: Int?) {
        // 2 / 2.1 / 2.2 / 2.2.1 / 2.2.2 / 2.3 / 3
        #expect(RabbitHole.finished(from, to, depths: [0, 1, 1, 2, 2, 1, 0]) == finished)
    }

    /// A page can open past the next chapter's heading, in one of its parts: Introduction, then a spread holding 2,
    /// 2.1 and 2.2 lands on 2.2. The Introduction is still done.
    @Test func `landing in the next chapter's parts still ends the last one`() {
        // 1 / 2 / 2.1 / 2.2
        #expect(RabbitHole.finished(0, 3, depths: [0, 0, 1, 1]) == 0)
    }

    @Test func `looking into saved words takes his first reply as a guess and the next as a question`() async throws {
        let words = "halves its congestion window"
        var hole = RabbitHole(at: Highlight(spine: 7, start: 0, end: 28, text: words, meaning: .key))
        let here = Passage(spine: 7, start: 0, text: passage, chapter: "Congestion", chapterKey: 7, page: "263")
        func dig(_ said: String, _ f: Fake) async throws -> (AskTurn, String) {
            let t = await Gateway(config: confirmed, transport: f).dig(hole, said, around: [here])
            let sent = try json(#require(await f.lastBody))
            return (t, (sent["messages"] as? [[String: Any]])?.first?["content"] as? String ?? "")
        }
        // A guess that got no answer is still a guess the next time.
        let lost = await Gateway(config: confirmed, transport: Fake(org: "org-zdr", error: "overloaded")).dig(hole, "To be polite", around: [here])
        #expect(lost.failed)
        hole.turns = [lost]
        let (guess, first) = try await dig("To be polite", Fake(org: "org-zdr", reply: ["say": "Partly: it clears the queue fast."]))
        #expect(guess.answer == "Partly: it clears the queue fast." && !guess.failed)
        #expect(first.contains("HIS GUESS: To be polite") && first.contains(words) && !first.contains("SO FAR"))
        hole.turns = [guess]
        let (_, next) = try await dig("Who chose half?", Fake(org: "org-zdr", reply: ["say": "Van Jacobson, in 1988."]))
        #expect(next.contains("HE ASKS: Who chose half?") && next.contains("You said: Partly: it clears the queue fast."))
    }

    @Test func `a job told how hard to think sends that beside its form`() async throws {
        let f = Fake(org: "org-zdr", reply: ["say": "x"])
        _ = try await Gateway(config: confirmed, transport: f).fill(Gateway.holeForm, tier: .live, system: "", text: "x", effort: "medium")
        let sent = try json(#require(await f.lastBody))
        let output = try #require(sent["output_config"] as? [String: Any])
        #expect(output["effort"] as? String == "medium" && output["format"] != nil)
    }

    @Test func `Ask can answer from a chapter he read earlier, and its link says which chapter`() async throws {
        let read = "A cache keeps recent data close to the processor, so most reads never reach main memory."
        let earlier = Passage(spine: 2, start: 40, text: read, chapter: "Caches", chapterKey: 2, page: "40")
        let here = Passage(spine: 7, start: 0, text: passage, chapter: "Congestion", chapterKey: 7, page: "263")
        let f = Fake(org: "org-zdr", reply: [
            "answer": "Not quite: as the chapter on caches put it, \u{201C}most reads never reach main memory\u{201D}, while the window \u{201C}limits how much unacknowledged data\u{201D} is out.",
            "quotes": ["most reads never reach main memory", "limits how much unacknowledged data"], "beyond": "",
        ])
        let t = try #require(await Gateway(config: confirmed, transport: f).ask(
            .question, question: "Is the window like a cache?", selected: "halves its congestion window", around: [here],
            earlier: [earlier], outline: "  1. Caches\n> 2. Congestion", before: []))
        // The earlier quote goes back to its own page and names its chapter; the nearby one needs no name.
        #expect(t.cites == [
            Cite(quote: "most reads never reach main memory", spine: 2, offset: 40 + (read as NSString).range(of: "most reads").location,
                 page: "40", chapter: "Caches"),
            Cite(quote: "limits how much unacknowledged data", spine: 7, offset: (passage as NSString).range(of: "limits how").location,
                 page: "263", chapter: nil),
        ])
        let sent = try json(#require(await f.lastBody))
        let text = (sent["messages"] as? [[String: Any]])?.first?["content"] as? String ?? ""
        #expect(text.contains("EARLIER IN THE BOOK (he has read these):\n[Caches \u{00B7} page 40]\n" + read))
        #expect(text.contains("> 2. Congestion"))
    }

    @Test func `a short answer gets one narrower question, never the book's words or two questions`() async throws {
        let ok = Fake(org: "org-zdr", reply: ["say": "When something gets lost, what does the sender change about how much it has out?", "quote": ""])
        let t = try #require(await Gateway(config: confirmed, transport: ok).tutor(.narrower, concept: "Congestion window",
            question: "What limits a TCP sender?", passage: passage, said: [answer], missing: "the window", world: nil))
        #expect(t.move == .narrower)
        #expect(try json(#require(await ok.lastBody))["model"] as? String == "claude-sonnet-5-5")

        // Four words running from the passage hand over the answer; two questions ask two things; a statement asks nothing.
        for say in ["When a loss is detected, what happens?", "What is lost? And what does the sender do then?",
                    "What passes between them, and what does the receiver do with it?",
                    "Think about what happens to the window."] {
            let bad = Fake(org: "org-zdr", reply: ["say": say, "quote": ""])
            #expect(await Gateway(config: confirmed, transport: bad).tutor(.narrower, concept: "c", question: "q",
                passage: passage, said: [answer], missing: "", world: nil) == nil)
        }
    }

    @Test func `a simpler case names its world, and an explanation must rest on the book's own words`() async throws {
        let world = Fake(org: "org-zdr", reply: ["say": "You text a friend and the ticks stop turning blue. What do you do with your next messages?", "quote": ""])
        let t = try #require(await Gateway(config: confirmed, transport: world).tutor(.simpler, concept: "c", question: "q",
            passage: passage, said: [answer], missing: "", world: "messaging apps"))
        #expect(t.world == "messaging apps")
        let sent = try json(#require(await world.lastBody))
        #expect(((sent["messages"] as? [[String: Any]])?.first?["content"] as? String ?? "").contains("World: messaging apps"))

        let made = Fake(org: "org-zdr", reply: ["say": "On a loss the sender cuts what it has in flight by half.", "quote": "the sender doubles its window"])
        #expect(await Gateway(config: confirmed, transport: made).tutor(.explain, concept: "c", question: "q",
            passage: passage, said: [answer], missing: "", world: nil) == nil)
        let real = Fake(org: "org-zdr", reply: ["say": "On a loss the sender cuts what it has in flight by half.", "quote": "the sender halves its congestion window"])
        #expect(await Gateway(config: confirmed, transport: real).tutor(.explain, concept: "c", question: "q",
            passage: passage, said: [answer], missing: "", world: nil)?.quote == "the sender halves its congestion window")
    }

    @Test func `the bridge keeps only his own phrases, the book's own terms, and questions that don't say them`() throws {
        let reply = "If it sits on one tick for ages I stop sending more and guess they're busy."
        let filled: [String: Any] = ["glosses": [
            // Kept: his phrase, the book's term; \u{201C}cwnd\u{201D} isn't in this passage, so it isn't accepted.
            ["phrase": "stop sending more", "ask": "When the sender stops sending more, what is it shrinking?",
             "term": "congestion window", "accept": ["cwnd"], "hint": "Which window does the sender keep for the network?"],
            // Words he never wrote, a term the book doesn't use, and a question that says the term: all dropped.
            ["phrase": "wait for the ACK", "ask": "What comes back?", "term": "loss", "accept": [], "hint": "What returns?"],
            ["phrase": "guess they're busy", "ask": "What does the book call it?", "term": "ACK", "accept": [], "hint": "What returns?"],
            ["phrase": "one tick for ages", "ask": "What does the book call this loss?", "term": "loss", "accept": [], "hint": "What went missing?"],
        ], "breaks": "Your friend is one person. Who else shares the line with a sender?"]
        let b = try #require(Grounding.bridge(JSONSerialization.data(withJSONObject: filled), reply: reply, passage: passage))
        #expect(b.glosses.map(\.phrase) == ["stop sending more"])
        #expect(b.glosses[0].accept.isEmpty)
        #expect(b.breaks == "Your friend is one person. Who else shares the line with a sender?")
    }

    @Test func `pushback is code's "Are you sure?" and one point to weigh, never a verdict or the book's words`() async throws {
        let ok = Fake(org: "org-zdr", reply: ["say": "A loss can also come from a noisy wireless link, not a crowded one.", "quote": ""])
        let t = try #require(await Gateway(config: confirmed, transport: ok).tutor(.pushback, concept: "c", question: "q",
            passage: passage, said: [answer], missing: "", world: nil))
        #expect(t.say == "Are you sure? A loss can also come from a noisy wireless link, not a crowded one.")
        // One that quotes him back before its point runs past 28 words, and still passes.
        let long = "You say a loss means the link is crowded, but losses can also come from a noisy wireless link, so what would you expect the sender to do on that kind of link?"
        let quoting = Fake(org: "org-zdr", reply: ["say": long, "quote": ""])
        #expect(await Gateway(config: confirmed, transport: quoting).tutor(.pushback, concept: "c", question: "q",
            passage: passage, said: [answer], missing: "", world: nil)?.say == "Are you sure? " + long)

        // A verdict, two asks, and the book's own words all give the game away.
        for say in ["That is right, but why would the window shrink?", "What is lost, and why does it matter?",
                    "So the sender halves its congestion window on a loss?"] {
            let bad = Fake(org: "org-zdr", reply: ["say": say, "quote": ""])
            #expect(await Gateway(config: confirmed, transport: bad).tutor(.pushback, concept: "c", question: "q",
                passage: passage, said: [answer], missing: "", world: nil) == nil)
        }
    }

    @Test func `a new case is one question that neither names the idea nor borrows the book's words`() async {
        let good = "Your deploy pipeline retries failed uploads at full speed while the shared CDN is overloaded. What should each retrying client do?"
        let ok = Fake(org: "org-zdr", reply: ["say": good, "quote": ""])
        #expect(await Gateway(config: confirmed, transport: ok).newCase(concept: "congestion window", passage: passage,
                                                                        world: "building software", before: []) == good)
        for say in ["Your CDN is overloaded. How should a client size its congestion windows?",
                    "Uploads keep failing on a shared link, so when a loss is detected, the sender halves what exactly?",
                    "Clients retry uploads into an overloaded CDN. What should they do, and why does it help?", good] {
            let bad = Fake(org: "org-zdr", reply: ["say": say, "quote": ""])
            #expect(await Gateway(config: confirmed, transport: bad).newCase(concept: "congestion window", passage: passage,
                                                                             world: "building software", before: [good]) == nil)
        }
    }

    @Test func `a what-if tells what happened and asks whether it would still happen with one thing changed`() async throws {
        // 50 words: over a plain case's limit, inside a what-if's, since it tells what happened as well.
        let whatIf = "Your team's deploy script retried every failed upload at full speed while the shared CDN was overloaded, and after a while each client started sending half as much after every failure, so uploads went through again. Would they have gone through if only one client had slowed down after failures?"
        let ok = Fake(org: "org-zdr", reply: ["say": whatIf, "quote": ""])
        #expect(await Gateway(config: confirmed, transport: ok).newCase(concept: "congestion window", passage: passage,
                                                                        world: "building software", before: [], whatIf: .undoes) == whatIf)
        let sent = String(decoding: try #require(await ok.lastBody), as: UTF8.self)
        #expect(sent.contains("make it a WHAT-IF") && sent.contains("would not have happened"))
        let keeps = Fake(org: "org-zdr", reply: ["say": whatIf, "quote": ""])
        _ = await Gateway(config: confirmed, transport: keeps).newCase(concept: "congestion window", passage: passage,
                                                                       world: "building software", before: [], whatIf: .keeps)
        let kept = String(decoding: try #require(await keeps.lastBody), as: UTF8.self)
        #expect(kept.contains("would still have happened") && !kept.contains("would not have happened"))
        // A plain case asked for a what-if is no what-if; the same what-if asked as a plain case runs too long.
        let plain = "Your deploy pipeline retries failed uploads at full speed while the shared CDN is overloaded. What should each retrying client do?"
        #expect(await Gateway(config: confirmed, transport: Fake(org: "org-zdr", reply: ["say": plain, "quote": ""]))
            .newCase(concept: "congestion window", passage: passage, world: "building software", before: [], whatIf: .keeps) == nil)
        #expect(await Gateway(config: confirmed, transport: Fake(org: "org-zdr", reply: ["say": whatIf, "quote": ""]))
            .newCase(concept: "congestion window", passage: passage, world: "building software", before: []) == nil)
    }

    @Test func `a mixed case is set among the other ideas and names none of them`() async throws {
        let among = ["flow control", "slow start"]
        let good = "Your deploy pipeline retries failed uploads at full speed while the shared CDN is overloaded. What should each retrying client do?"
        let ok = Fake(org: "org-zdr", reply: ["say": good, "quote": ""])
        #expect(await Gateway(config: confirmed, transport: ok).newCase(concept: "congestion window", passage: passage,
                                                                        world: "building software", before: [], among: among) == good)
        let sent = String(decoding: try #require(await ok.lastBody), as: UTF8.self)
        #expect(sent.contains("OTHER IDEAS he has learned") && sent.contains("slow start") && sent.contains("Set the situation among them"))
        // Naming one of the ideas it is set among gives the choice away.
        let named = "Uploads to an overloaded CDN keep failing. Would slow start or something else explain what each retrying client should do?"
        let bad = Fake(org: "org-zdr", reply: ["say": named, "quote": ""])
        #expect(await Gateway(config: confirmed, transport: bad).newCase(concept: "congestion window", passage: passage,
                                                                         world: "building software", before: [], among: among) == nil)
        // Alone, the same case only has to keep clear of its own idea.
        let alone = Fake(org: "org-zdr", reply: ["say": named, "quote": ""])
        #expect(await Gateway(config: confirmed, transport: alone).newCase(concept: "congestion window", passage: passage,
                                                                           world: "building software", before: []) == named)
    }

    /// The final check ends on one problem that takes several ideas at once: at a chapter's end,
    /// a case where two of the ideas he read are at work, picked by their numbers, naming and copying neither.
    @Test func `a chapter's connecting case takes two of its ideas by number, and his answer is read for both`() async throws {
        func idea(_ n: Int, _ name: String?, _ words: String, _ section: String) -> Card {
            Card(id: "concept:4:\(n)", book: "kurose", source: name == nil ? .box : .concept, context: "\(section) \u{00B7} page 26\(n)",
                 cue: "q", prompt: "", answer: words, lead: nil, note: nil, spine: 4, offset: n, concept: name)
        }
        let ideas = [
            idea(0, "Congestion window", "The congestion window limits how much unacknowledged data a sender may have in the network.",
                 "3.7 TCP Congestion Control"),
            idea(1, "Round-trip time", "The time for a segment to reach the receiver and its acknowledgment to come back is the round-trip time.",
                 "3.5 Connection-Oriented Transport"),
            idea(2, nil, "A sender can send no faster than one window per round trip.", "3.7 TCP Congestion Control"),
        ]
        let good = "A video call from a ship goes over a satellite link with a long delay. Why does the picture stay poor even though the link is fast?"
        let ok = Fake(org: "org-zdr", reply: ["first": 1, "second": 2, "say": good])
        let c = try #require(await Gateway(config: confirmed, transport: ok).connect(ideas, chapter: "3 Transport Layer"))
        // Numbered from one, as the list sent shows them; an idea without a name goes by its words.
        #expect(c.ideas == [ideas[0], ideas[1]] && c.question == good)
        let sent = String(decoding: try #require(await ok.lastBody), as: UTF8.self)
        #expect(sent.contains("1. Congestion window: The congestion window limits") && sent.contains("3. A sender can send no faster"))
        // The same idea twice, a number off the list, either idea's name, or the second idea's words: none passes.
        for reply: [String: Any] in [
            ["first": 2, "second": 2, "say": good], ["first": 3, "second": 4, "say": good], ["first": 0, "second": 1, "say": good],
            ["first": 1, "second": 2, "say": "A ship's video call goes over a slow satellite link. How does a long round-trip time change the picture?"],
            ["first": 1, "second": 2, "say": "A ship's video call is poor over a satellite link. Why, given its acknowledgment to come back so slowly?"],
        ] {
            #expect(Grounding.connect(try JSONSerialization.data(withJSONObject: reply), ideas: ideas) == nil)
        }
        // His answer is read for the two together; any other answer is read as before.
        func grader() -> Fake {
            Fake(org: "org-zdr", reply: ["why": "Both.", "showed": "idea", "quote": "limits how much unacknowledged data",
                                         "missing": "", "wrong": "", "closer": false])
        }
        let pair = grader(), single = grader()
        _ = await Gateway(config: confirmed, transport: pair).label("The window waits on each round trip.", concept: "a and b",
                                                                    passage: ideas[0].answer + "\n\n" + ideas[1].answer, asked: good, pair: true)
        _ = await Gateway(config: confirmed, transport: single).label("The window waits.", concept: "a", passage: ideas[0].answer, asked: good)
        #expect(String(decoding: try #require(await pair.lastBody), as: UTF8.self).contains("The NEW CASE takes TWO ideas"))
        #expect(!String(decoding: try #require(await single.lastBody), as: UTF8.self).contains("The NEW CASE takes TWO ideas"))
    }

    @Test func `Ask keeps only the book's words it can find, with their page, and refuses an answer resting on none`() async throws {
        let around = [Passage(spine: 4, start: 100, text: "Some earlier paragraph about sockets.", chapter: "3", chapterKey: 3, page: "248"),
                      Passage(spine: 4, start: 140, text: passage, chapter: "3", chapterKey: 3, page: "249")]
        let ok = Fake(org: "org-zdr", reply: ["answer": "After a loss \u{201C}the sender halves its congestion window\u{201D}, so it backs off.",
                                              "quotes": ["the sender halves its congestion window", "a line the book never wrote"],
                                              "beyond": ""])
        let t = try #require(await Gateway(config: confirmed, transport: ok).ask(.question, question: "Why back off?",
            selected: "When a loss is detected", around: around, before: []))
        #expect(t.cites.map(\.quote) == ["the sender halves its congestion window"])
        #expect(t.cites[0].page == "249")
        #expect(t.cites[0].offset > 140)

        // A PDF's text can run words together on a tight line. The model writes them apart, or copies the run as it
        // stands, and either way it's the book.
        let merged = [Passage(spine: 0, start: 0, text: "Then we choose theright rewardscoreis for each answer.", chapter: "2", chapterKey: 2, page: "32")]
        let apart = Fake(org: "org-zdr", reply: ["answer": "It picks the reward score that fits each answer.",
                                                 "quotes": ["choose the right reward score is for each answer", "theright rewardscoreis"], "beyond": ""])
        let m = try #require(await Gateway(config: confirmed, transport: apart).ask(.question, question: "How?",
            selected: "x", around: merged, before: []))
        #expect(m.cites.map(\.page) == ["32", "32"])

        let invented = Fake(org: "org-zdr", reply: ["answer": "It backs off because the network said so.",
                                                    "quotes": ["the network tells the sender to slow down"], "beyond": ""])
        #expect(await Gateway(config: confirmed, transport: invented).ask(.question, question: "Why?",
            selected: "x", around: around, before: []) == nil)
    }

    @Test func `Ask takes what he understood as words to check, but only when he typed them`() async throws {
        let here = Passage(spine: 4, start: 0, text: passage, chapter: "3", chapterKey: 3, page: "249")
        func ask(_ depth: Depth, check: Bool) async -> AskTurn? {
            let f = Fake(org: "org-zdr", reply: ["check": check, "answer": "You have the cut right, but not by how much.",
                                                 "quotes": ["the sender halves its congestion window"], "beyond": ""])
            return await Gateway(config: confirmed, transport: f).ask(depth, question: "So it stops sending after a loss",
                                                                      selected: "When a loss is detected", around: [here], before: [])
        }
        #expect(try #require(await ask(.question, check: true)).depth == .check)
        #expect(try #require(await ask(.question, check: false)).depth == .question)
        #expect(try #require(await ask(.explain, check: true)).depth == .explain)
    }

    /// The offer is one line under the answer, made once: not with a hint, and not again later in the conversation.
    @Test func `Ask offers to show an idea once, and never with a hint`() async throws {
        let here = Passage(spine: 4, start: 0, text: passage, chapter: "3", chapterKey: 3, page: "249")
        func ask(_ depth: Depth, show: String, before: [AskTurn] = []) async throws -> (String?, String) {
            let f = Fake(org: "org-zdr", reply: ["check": false, "answer": "It cuts the window in half.",
                                                 "quotes": ["the sender halves its congestion window"], "beyond": "", "show": show])
            let t = try #require(await Gateway(config: confirmed, transport: f).ask(depth, question: "What happens?", selected: "a loss",
                                                                                    around: [here], before: before))
            return (t.show, String(decoding: try #require(await f.lastBody), as: UTF8.self))
        }
        let idea = "how the window halves after a loss"
        #expect(try await ask(.question, show: "Show me \(idea).").0 == idea)
        #expect(try await ask(.question, show: "").0 == nil)
        #expect(try await ask(.question, show: "How the queue grows").0 == "how the queue grows")
        #expect(try await ask(.question, show: "TCP's window halving after a loss").0 == "TCP's window halving after a loss")
        #expect(try await ask(.hint, show: idea).0 == nil)
        #expect(try await ask(.question, show: Array(repeating: "long", count: 13).joined(separator: " ")).0 == nil)
        var offered = AskTurn(depth: .question, question: "Why?", answer: "It backs off.")
        offered.show = idea
        let (again, sent) = try await ask(.explain, show: idea, before: [offered])
        #expect(again == nil && sent.contains("You offered to show him \(idea)"))
    }

    /// Conversations are kept with the book: one saved before Ask made offers still opens.
    @Test func `a conversation saved before Ask made offers still opens`() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","depth":"explain","question":"Explain it","answer":"a","cites":[],"beyond":"","failed":false}]"#
        let turns = try JSONDecoder().decode([AskTurn].self, from: Data(old.utf8))
        #expect(turns.first?.answer == "a" && turns.first?.show == nil)
    }

    @Test func `a conversation about a passage never gets too long for one more question`() async throws {
        let here = Passage(spine: 4, start: 0, text: passage, chapter: "3", chapterKey: 3, page: "249")
        let f = Fake(org: "org-zdr", reply: ["check": false, "answer": "It backs off by half.",
                                             "quotes": ["the sender halves its congestion window"], "beyond": ""])
        let before = (1...40).map { AskTurn(depth: .question, question: "Question \($0)?", answer: String(repeating: "It waits its turn. ", count: 30)) }
        let t = await Gateway(config: confirmed, transport: f).ask(.question, question: "And now?", selected: "a loss", around: [here], before: before)
        #expect(t?.answer == "It backs off by half.")
        // The latest turns are the ones that stay.
        let sent = String(decoding: try #require(await f.lastBody), as: UTF8.self)
        #expect(sent.contains("Question 40?") && !sent.contains("Question 1?"))
    }

    @Test func `a term is earned only by the book's words, give or take a plural`() {
        let g = Gloss(phrase: "stop sending more", ask: "q?", term: "congestion window", accept: ["cwnd"], hint: "h?")
        #expect(g.earns("Congestion Windows"))
        #expect(g.earns(" cwnd "))
        #expect(!g.earns("window"))
        #expect(!g.earns("receive window"))
    }

    @Test func `worlds keep their written order until one has led him to the terms`() {
        #expect(Worlds.ranked([:]) == Worlds.start)
        #expect(Worlds.ranked(["football": 2, "building software": 1]) == ["football", "building software", "messaging apps"])
    }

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
        // The form arrives as written, since the model fills it in that order: the grader's reason first, "closer" last.
        #expect(try #require(await fake.lastBody).range(of: Gateway.labelForm.schema) != nil)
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

        // A figure's script sent back to be fixed is the model's own work, not more of the book: with a long section
        // it goes through, after the section.
        let section = String(repeating: "a", count: 11_000), script = String(repeating: "b", count: 7_000)
        _ = try await gateway.fill(Gateway.labelForm, tier: .ahead, system: "", text: section, own: script)
        let sent = try json(#require(await fake.lastBody))
        #expect((sent["messages"] as? [[String: Any]])?.first?["content"] as? String == section + "\n\n" + script)
    }

    @Test func `through OpenRouter, every request asks for zero retention, carries the form, and goes to the tier's model`() async throws {
        let f = Fake(org: nil, reply: ["showed": "idea", "missing": "", "quote": "x"])
        // A zero-retention Anthropic account set beside it must not send the OpenRouter key to Anthropic to be checked.
        let config = ModelConfig(key: "sk-or-test", zeroRetentionOrg: "org-zdr", provider: .openRouter, quick: "moonshotai/kimi-k3", careful: "")
        let gateway = Gateway(config: config, transport: f)
        _ = try await gateway.fill(Gateway.labelForm, tier: .live, system: "Rules.", text: passage)
        _ = try await gateway.fill(Gateway.labelForm, tier: .ahead, system: "Rules.", text: passage)
        let sent = await f.sent
        #expect(sent.map(\.url!.absoluteString) == Array(repeating: "https://openrouter.ai/api/v1/chat/completions", count: 2))
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-test" && $0.value(forHTTPHeaderField: "x-api-key") == nil })
        let bodies = try sent.map { try json(#require($0.httpBody)) }
        // An empty careful model falls back to Opus, by OpenRouter's name for it.
        #expect(bodies.map { $0["model"] as? String } == ["moonshotai/kimi-k3", "anthropic/claude-opus-5.5"])
        for b in bodies {
            #expect(b["provider"] as? [String: Bool] == ["zdr": true, "require_parameters": true])
            let format = try #require((b["response_format"] as? [String: Any])?["json_schema"] as? [String: Any])
            #expect(format["strict"] as? Bool == true)
            #expect(NSDictionary(dictionary: try #require(format["schema"] as? [String: Any])).isEqual(to: try json(Gateway.labelForm.schema)))
            let messages = try #require(b["messages"] as? [[String: Any]])
            #expect(messages.map { $0["role"] as? String } == ["system", "user"])
            #expect(messages.map { $0["content"] as? String } == ["Rules.", passage])
            // A setting for how long to think gets the request refused by a model that can't take one.
            #expect(b["reasoning"] == nil)
        }

        // A quick model that thinks at length is asked to think briefly on live replies, where its thinking would use
        // up the reply's room; jobs run ahead keep their full judgement.
        let thinker = Fake(org: nil, reply: ["showed": "idea", "missing": "", "quote": "x"])
        let brief = Gateway(config: ModelConfig(key: "sk-or-test", zeroRetentionOrg: nil, provider: .openRouter,
                                                quick: "google/gemini-4-neon", careful: "", thinkBriefly: true), transport: thinker)
        _ = try await brief.fill(Gateway.labelForm, tier: .live, system: "Rules.", text: passage)
        _ = try await brief.fill(Gateway.labelForm, tier: .ahead, system: "Rules.", text: passage)
        let asked = await thinker.sent
        let thought = try asked.map { try json(#require($0.httpBody)) }
        #expect(thought.map { $0["reasoning"] as? [String: String] } == [["effort": "low"], nil])
        // The setting is OpenRouter's; Anthropic's requests never carry it.
        #expect(!ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr", thinkBriefly: true).thinkBriefly)

        // A provider that takes the form only as a hint may fence the object; what's inside still counts.
        #expect(Gateway.object("```json\n{\"a\": 1}\n```") == Data(#"{"a": 1}"#.utf8))
        #expect(Gateway.object("Sorry, I can't fill that in.") == nil)

        // Settings' check says why a model can't answer, in OpenRouter's words.
        let why = "No endpoints found matching your data policy (Zero data retention)."
        #expect(await Gateway(config: config, transport: Fake(org: nil, error: why)).check(.ahead) == why)
    }

    // A section as the reader script counts it: the second paragraph starts at 120, and its quote sits after a
    // curly apostrophe and a double space, so an offset counted in the normalised text would land in the wrong place.
    private nonisolated static let section = [
        Passage(spine: 4, start: 0, text: String(repeating: "Opening words of the section, before the idea. ", count: 2) + "Then more.",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "263"),
        Passage(spine: 4, start: 120, text: "TCP\u{2019}s sender  watches for loss. When a loss is detected, the sender halves its congestion window. "
                + "It then grows the window again, one segment per round trip. Nothing else changes here.",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "264"),
        Passage(spine: 4, start: 400, text: "24 K Congestion window 16 K 8 K Time Figure 3.53 \u{2666} Additive-increase, multiplicative-decrease",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "265"),
    ]

    @Test func `Settings offers only models a zero-retention endpoint serves with forms, at that endpoint's price`() throws {
        let all = ["max_tokens", "response_format", "structured_outputs", "temperature"], thinks = all + ["reasoning"]
        // How long each model thinks unless told, as OpenRouter's list says.
        func thinking(_ mandatory: Bool, on: Bool? = nil, _ effort: String) -> [String: Any] {
            ["mandatory": mandatory, "default_enabled": on.map { $0 as Any } ?? NSNull(), "supported_efforts": ["high", "medium", "low"],
             "default_effort": effort]
        }
        let models = try JSONSerialization.data(withJSONObject: ["data": [
            ["id": "acme/sage-2", "name": "Acme: Sage 2", "created": 200, "pricing": ["prompt": "0.000001", "completion": "0.000005"],
             "reasoning": thinking(true, "medium")],
            ["id": "acme/sage-1", "name": "Acme: Sage 1", "created": 100, "pricing": ["prompt": "0.0000002", "completion": "0.000001"],
             "reasoning": thinking(false, on: true, "low")],
            ["id": "acme/keeper", "name": "Acme: Keeper", "created": 300, "pricing": ["prompt": "0.000001", "completion": "0.000002"]],
            ["id": "acme/loose", "name": "Acme: Loose", "created": 400, "pricing": ["prompt": "0.000001", "completion": "0.000002"]],
            ["id": "acme/bare", "name": "Bare", "created": 60, "pricing": ["prompt": "0.000001", "completion": "0.000002"],
             "reasoning": thinking(true, "high")],
            ["id": "anthropic/claude-x", "name": "Anthropic: Claude X", "created": 70, "pricing": ["prompt": "0.000003", "completion": "0.000015"],
             "reasoning": thinking(true, "high")],
            ["id": "bolt/one", "name": "Bolt One", "created": 50, "pricing": ["prompt": "0", "completion": "0"],
             "reasoning": thinking(false, on: false, "medium")],
        ]])
        let zdr = try JSONSerialization.data(withJSONObject: ["data": [
            // Sage 2's zero-retention endpoints cost more than its headline price, and the cheaper of them is what shows.
            ["model_id": "acme/sage-2", "supported_parameters": thinks, "pricing": ["prompt": "0.000003", "completion": "0.000015"]],
            ["model_id": "acme/sage-2", "supported_parameters": thinks, "pricing": ["prompt": "0.000002", "completion": "0.00001"]],
            ["model_id": "acme/sage-1", "supported_parameters": thinks, "pricing": ["prompt": "0.0000002", "completion": "0.000001"]],
            // Its only zero-retention endpoint can't hold a reply to a form, so a request would be refused.
            ["model_id": "acme/loose", "supported_parameters": ["max_tokens", "response_format"], "pricing": ["prompt": "0.000001", "completion": "0.000002"]],
            ["model_id": "acme/bare", "supported_parameters": all, "pricing": ["prompt": "0.000001", "completion": "0.000002"]],
            ["model_id": "anthropic/claude-x", "supported_parameters": thinks, "pricing": ["prompt": "0.000003", "completion": "0.000015"]],
            ["model_id": "bolt/one", "supported_parameters": thinks, "pricing": ["prompt": "0", "completion": "0"]],
        ]])
        let list = ModelCatalog.parse(models: models, zeroRetention: zdr)
        // Keeper has no zero-retention endpoint at all.
        #expect(list.map(\.id) == ["acme/sage-2", "acme/sage-1", "acme/bare", "anthropic/claude-x", "bolt/one"])
        #expect(list.map(\.name) == ["Sage 2", "Sage 1", "Bare", "Claude X", "Bolt One"])
        // A model OpenRouter names without its maker goes under the maker its ID shares with the others.
        #expect(list.map(\.maker) == ["Acme", "Acme", "Acme", "Anthropic", "Bolt"])
        #expect(abs(list[0].input - 2) < 1e-9 && abs(list[0].output - 10) < 1e-9)
        // Only Sage 2 thinks at length and can be told not to. Sage 1 already thinks briefly, Bare's endpoint would
        // refuse the setting, Claude decides for itself, and Bolt One doesn't think unless asked.
        #expect(list.map(\.thinkBriefly) == [true, false, false, false, false])
    }

    @Test func `concepts are written by Opus and kept only when code can place their quote in the book`() async throws {
        let quote = "When a loss is detected, the sender halves its congestion window."
        let fake = Fake(org: "org-zdr", reply: ["concepts": [
            ["name": "Multiplicative decrease", "quote": "when a loss is detected, the sender halves\nits congestion window.",
             "question": "If a sender sees that something it sent went missing, what should it do with how much it sends next, and why?"],
            // Words the book doesn't have.
            ["name": "Slow start", "quote": "the sender doubles its window every round trip",
             "question": "How fast should a new sender speed up?"],
            // A figure's labels, though they are in the book's text.
            ["name": "AIMD", "quote": "Congestion window 16 K 8 K Time Figure 3.53",
             "question": "What shape does a sending rate trace when it grows slowly but halves on loss?"],
            // A question that hands over the answer.
            ["name": "Halving", "quote": quote, "question": "Why does it say the sender halves its congestion window?"],
        ]])
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = ConceptWriter(gateway: Gateway(config: confirmed, transport: fake), folder: folder)
        await writer.prepare(book: "kurose") { Chunk.cut(Self.section) }

        let message = try json(#require(await fake.lastBody))
        #expect(message["model"] as? String == "claude-opus-5-5")
        let concepts = ConceptWriter.concepts(folder, book: "kurose")
        #expect(concepts.map(\.name) == ["Multiplicative decrease"])
        let c = try #require(concepts.first)
        // At the quote's own first letter in the reader's text, not the paragraph's start.
        let paragraph = Self.section[1].text as NSString
        #expect(c.spine == 4 && c.offset == 120 + paragraph.range(of: "When a loss").location)
        #expect(c.quote == "When a loss is detected, the sender halves its congestion window")
        // Only the one sentence that states it: the next sentence, however close, is left to the book.
        #expect(c.passage == quote)
        #expect(c.card(book: "kurose").context == "3.7 TCP Congestion Control \u{00B7} page 264")
        // His answer is read against the whole paragraph, which can give the reason the sentence only names; the card
        // still shows the one sentence.
        let paragraphText = "TCP\u{2019}s sender watches for loss. When a loss is detected, the sender halves its congestion window. "
            + "It then grows the window again, one segment per round trip. Nothing else changes here."
        #expect(c.card(book: "kurose").passage == paragraphText)
        #expect(c.card(book: "kurose").answer == quote)

        // An idea saved before it kept its paragraph gets it the next time its section comes round, without a request.
        let file = ConceptWriter.file(folder, book: "kurose")
        let old = ConceptWriter.load(folder, book: "kurose").mapValues { s in
            ConceptWriter.Saved(concepts: s.concepts.map { var c = $0; c.around = nil; return c }, model: s.model, retention: s.retention)
        }
        try JSONEncoder().encode(old).write(to: file)
        #expect(ConceptWriter.concepts(folder, book: "kurose").first?.card(book: "kurose").passage == quote)
        let asked = await fake.sent.count
        await writer.prepare(book: "kurose") { Chunk.cut(Self.section) }
        #expect(await fake.sent.count == asked)
        #expect(ConceptWriter.concepts(folder, book: "kurose").first?.card(book: "kurose").passage == paragraphText)
    }

    /// The ladder of causation: a mechanism is first asked what happens when something changes (doing); why it happened
    /// (imagining) waits for the what-ifs. Ideas that aren't cause and effect have no what-ifs to climb to.
    @Test func `a mechanism is asked what happens when something changes, and only a mechanism climbs to what-ifs`() async throws {
        let fake = Fake(org: "org-zdr", reply: ["concepts": [
            ["name": "Multiplicative decrease", "quote": "When a loss is detected, the sender halves its congestion window.",
             "mechanism": true, "question": "Why does a sender cut back after a loss?"],
            ["name": "Multiplicative decrease", "quote": "When a loss is detected, the sender halves its congestion window.",
             "mechanism": true, "question": "When does a sender cut back on what it sends?"],
            ["name": "Multiplicative decrease", "quote": "When a loss is detected, the sender halves its congestion window.",
             "mechanism": true, "question": "If a sender's packets start going missing, what happens to how much it sends next?"],
            ["name": "Additive increase", "quote": "It then grows the window again, one segment per round trip.",
             "mechanism": false, "question": "How quickly does a sender's window grow back?"],
        ]])
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        await ConceptWriter(gateway: Gateway(config: confirmed, transport: fake), folder: folder)
            .prepare(book: "kurose") { Chunk.cut(Self.section) }
        let concepts = ConceptWriter.concepts(folder, book: "kurose")
        #expect(concepts.map(\.question) == ["If a sender's packets start going missing, what happens to how much it sends next?",
                                             "How quickly does a sender's window grow back?"])
        #expect(concepts.map { $0.card(book: "kurose").mechanism } == [true, false])
        // Ideas written before the flag keep their what-ifs.
        var saved = try json(JSONEncoder().encode(#require(concepts.last)))
        saved["mechanism"] = nil
        let old = try JSONDecoder().decode(Concept.self, from: JSONSerialization.data(withJSONObject: saved))
        #expect(old.mechanism == nil && old.card(book: "kurose").mechanism)
    }

    @Test func `a card shows one whole sentence, never the neighbours' brackets or half a sentence`() {
        let text = "You drink coffee (or enjoy it.) It is the gap that drives you. Next one."
        let r = (text as NSString).range(of: "the gap that drives")
        #expect(Grounding.sentence(around: r, in: text) == "It is the gap that drives you.")
        // Longer than a card holds: the quote alone, not a sentence cut off mid-word.
        let long = "Short start. " + String(repeating: "word ", count: 90) + "the quoted part here " + String(repeating: "more ", count: 10) + "end."
        let q = (long as NSString).range(of: "the quoted part here")
        #expect(Grounding.sentence(around: q, in: long) == "the quoted part here")
    }

    @Test func `a line-end hyphen joins a broken word and stays in a hyphenated one, by the book's own words`() {
        let book = """
            TCP limits the traf-
            fic it sends. Most traffic is bursty. The increase is additive and the decrease is multiplicative, \
            so TCP is called additive-increase, multiplicative-
            decrease. A con-
            nection starts slowly.
            """
        let words = Grounding.vocabulary(book)
        #expect(!words.contains("fic") && !words.contains("traf"))
        #expect(Grounding.mend(book, words: words) == "TCP limits the traffic it sends. Most traffic is bursty. "
            + "The increase is additive and the decrease is multiplicative, so TCP is called additive-increase, "
            + "multiplicative-decrease. A connection starts slowly.")
    }

    @Test func `a section is written once, and a refused gateway saves nothing`() async {
        let fake = Fake(org: "org-zdr", reply: ["concepts": []])
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = ConceptWriter(gateway: Gateway(config: confirmed, transport: fake), folder: folder)
        await writer.prepare(book: "b") { Chunk.cut(Self.section) }
        let sent = await fake.sent.count
        await writer.prepare(book: "b") { Chunk.cut(Self.section) }
        #expect(await fake.sent.count == sent)
        #expect(ConceptWriter.load(folder, book: "b").count == 1)

        let none = Fake(org: "org-zdr")
        let refused = ConceptWriter(gateway: Gateway(config: ModelConfig(key: nil, zeroRetentionOrg: "org-zdr"), transport: none), folder: folder)
        await refused.prepare(book: "c") { Chunk.cut(Self.section) }
        #expect(ConceptWriter.load(folder, book: "c").isEmpty)
        #expect(await none.sent.isEmpty)
    }

    /// A chapter he asks to go over whose questions are all written opens at once, while the next chapters are still
    /// being written ahead of his reading: it waited for that run to finish.
    @Test func `a written chapter doesn't wait for the run writing ahead`() async {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = ConceptWriter(gateway: Gateway(config: confirmed, transport: Slow(Fake(org: "org-zdr", reply: ["concepts": []]))),
                                   folder: folder)
        let written = Chunk.cut(Self.section)
        let ahead = Chunk.cut(Self.section.map { Passage(spine: 7, start: $0.start, text: $0.text, chapter: "4.1 Ahead", chapterKey: 12, page: nil) })
        await writer.prepare(book: "b") { written }
        let run = Task { await writer.prepare(book: "b") { ahead } }
        try? await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        await writer.prepare(book: "b", waiting: true) { written }
        #expect(ContinuousClock.now - start < .seconds(1))
        await run.value
    }
}
