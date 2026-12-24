import Foundation
import Testing
@testable import Disce

private let passage = """
    A balancing feedback loop opposes whatever direction of change is imposed on the system. If you push a stock too \
    far up, a balancing loop will try to pull it back down. If you shove it too far down, it will try to bring it back up.
    """
private let quote = "A balancing feedback loop opposes whatever direction of change is imposed on the system"

private let card = Card(id: "concept:3:120", book: "b", source: .concept, context: "Balancing loops \u{00B7} page 12",
                        cue: "What does a balancing feedback loop do to a stock pushed away from where it was?", prompt: "",
                        answer: passage, lead: nil, note: nil, spine: 3, offset: 120, concept: "Balancing feedback loop")

/// Stands in for the model by what each request asks: the grader's readings in order, the tutor's replies for each
/// move in order (the last repeats), and a new case. Keeps what was asked, and with `hold` keeps the grader's reply
/// back until it's released, so a test can rate the card while a request is out.
private actor Model: Transport {
    private var labels: [String]
    private var moves: [Move: [String]]
    private let newCase: String?
    private let hold: Bool
    private(set) var asked: [String] = []
    private(set) var texts: [String] = []
    private(set) var systems: [String] = []
    private var held: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?

    init(labels: [String] = [], moves: [Move: [String]] = [:], newCase: String? = nil, hold: Bool = false) {
        self.labels = labels
        self.moves = moves
        self.newCase = newCase
        self.hold = hold
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["anthropic-organization-id": "org-zdr"])!
        guard request.url!.path != "/v1/models" else { return (try JSONSerialization.data(withJSONObject: ["data": []]), response) }
        guard let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        let system = body["system"] as? String ?? ""
        let text = ((body["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? ""
        texts.append(text)
        systems.append(system)
        let reply: String
        if system == Gateway.labelRules {
            asked.append("label")
            if hold {
                waiting?.resume()
                waiting = nil
                await withCheckedContinuation { held = $0 }
            }
            reply = labels.isEmpty ? "{}" : labels.removeFirst()
        } else if system == Gateway.tutorRules, let move = Move(rawValue: String(text.prefix { $0 != "\n" }.dropFirst(6))) {
            asked.append(move.rawValue)
            let queue = moves[move] ?? []
            if queue.count > 1 { moves[move] = Array(queue.dropFirst()) }
            reply = queue.first ?? "{}"
        } else if system.hasPrefix(Gateway.openingRules) {
            asked.append("opening")
            reply = newCase ?? "{}"
        } else if system.hasPrefix(Gateway.caseRules) {
            asked.append("case")
            reply = newCase ?? "{}"
        } else {
            asked.append("other")
            reply = "{}"
        }
        return (try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": reply]]]), response)
    }

    func graderAsked() async {
        guard !asked.contains("label") else { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func release() {
        held?.resume()
        held = nil
    }
}

private func filled(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) }

private func label(_ showed: Showed, wrong: String = "", closer: Bool = false) -> String {
    filled(["why": "w", "showed": showed.rawValue, "quote": quote, "missing": showed == .missing ? "pulls it back" : "",
            "wrong": wrong, "closer": closer])
}

private func move(_ say: String, quote: String = "") -> String { filled(["say": say, "quote": quote]) }

private let narrower = move("What happens to the stock once something has pushed it upward?")
private let narrower2 = move("Now suppose somebody drains it instead: where does the level head next?")
private let simpler = move("When your group chat suddenly gets very busy, what do people in it tend to do?")
private let explanation = move("The loop pushes back against any change: push the stock up and it pulls it down again.",
                               quote: "If you push a stock too far up, a balancing loop will try to pull it back down")
private let pushback = move("Some stocks keep drifting further from their starting value even with a loop like that in place.")

@MainActor private func session(_ model: Model, rightCold: Int = 1, newCase: TutorSession.NewCase? = nil,
                                skip: Bool = false) -> TutorSession {
    TutorSession(card: card, gateway: Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: model),
                 setup: .init(rightCold: rightCold, newCase: newCase, skip: skip))
}

/// The tutor session through its own actions, against a scripted model: what he sees, and what leaves the Mac.
@MainActor struct TutorSessionTests {
    @Test func `an offer taken while his answer is being read waits, so the tutor makes one move, not two`() async {
        let model = Model(labels: [label(.missing), label(.missing, closer: true)], moves: [.narrower: [narrower, narrower2], .explain: [explanation]],
                          hold: true)
        let s = session(model)
        func answer(_ words: String, meanwhile: () async -> Void = {}) async {
            let done = Task { await s.answer(words) }
            while !s.reading { await Task.yield() }
            await meanwhile()
            while s.reading { await model.release(); await Task.yield() }
            await done.value
        }
        await answer("it stays where it is")
        #expect(s.offers.contains(.explain))
        await answer("it goes back a bit") {
            #expect(s.offers.isEmpty)
            await s.take(.explain)
        }
        #expect(await model.asked == ["label", "narrower", "label", "narrower"])
        #expect(s.turns.map(\.move) == [.narrower, .narrower])
        #expect(s.offers.contains(.explain))
    }

    @Test func `lost partway, the tutor steps back without reading his reply, and "I don't know" cold sends nothing`() async {
        let model = Model(labels: [label(.missing)], moves: [.narrower: [narrower], .simpler: [simpler]])
        let s = session(model)
        await s.answer("it stays where it is")
        await s.answer("not sure, what do you mean")
        #expect(await model.asked == ["label", "narrower", "simpler"])
        #expect(s.turns.map(\.move) == [.narrower, .simpler])
        #expect(s.turns[0].reply == "not sure, what do you mean")
        #expect(s.turns[1].world == Worlds.start[0])
        #expect(!s.shown)

        let cold = session(model)
        await cold.answer("I don't know")
        #expect(cold.shown)
        #expect(await model.asked.count == 3)
    }

    @Test func `a counter that fails the checks falls back to a narrower question, then to the explanation`() async {
        let model = Model(labels: [label(.missing, wrong: "it snaps straight back")],
                          moves: [.counter: [move("You said it snaps straight back.")], .narrower: [move("Why?")],
                                  .explain: [explanation]])
        let s = session(model)
        await s.answer("it snaps straight back to where it was")
        // Each move gets a second try before the next is asked, and so does the explanation's re-test case; with none
        // that passes the checks, he says the idea back instead.
        #expect(await model.asked == ["label", "counter", "counter", "narrower", "narrower", "explain", "case", "case"])
        #expect(s.turns.map(\.move) == [.explain])
        #expect(!s.shown)
    }

    @Test func `with no move that passes the checks, his question stays, but before the first the book's words come up`() async {
        let before = session(Model(labels: [label(.missing)]))
        await before.answer("it stays where it is")
        #expect(before.shown)
        #expect(before.turns.isEmpty)

        let model = Model(labels: [label(.missing), label(.missing, closer: true)], moves: [.narrower: [narrower, move("Why?")]])
        let s = session(model)
        await s.answer("it stays where it is")
        await s.answer("it moves back a little")
        #expect(await model.asked == ["label", "narrower", "label", "narrower", "narrower", "explain", "explain"])
        #expect(!s.shown)
        #expect(s.turns.map(\.move) == [.narrower])
        #expect(s.turns[0].reply == "it moves back a little")
    }

    @Test func `a reading that arrives after he rated the card is dropped, and nothing more is asked`() async {
        let model = Model(labels: [label(.missing)], moves: [.narrower: [narrower]], hold: true)
        let s = session(model)
        let answering = Task { await s.answer("it stays where it is") }
        await model.graderAsked()
        s.end()
        await model.release()
        await answering.value
        #expect(s.graded == nil)
        #expect(s.turns.isEmpty)
        #expect(!s.shown)
        #expect(await model.asked == ["label"])
    }

    @Test func `every third right cold answer is pushed back on, and one that gives way is suggested as partly`() async {
        let model = Model(labels: [label(.terms), label(.idea), label(.terms)], moves: [.pushback: [pushback]])
        let first = session(model, rightCold: 0)
        await first.answer("It opposes whatever change is imposed on the stock.")
        #expect(first.turns.map(\.move) == [.pushback])
        #expect(first.turns[0].say.hasPrefix("Are you sure? "))
        await first.answer("hmm, maybe it only slows the change down")
        #expect(first.shown)
        #expect(first.suggested == .partly)

        let second = session(model, rightCold: 1)
        await second.answer("It opposes whatever change is imposed on the stock.")
        #expect(second.shown)
        #expect(second.suggested == .gotIt)
        #expect(await model.asked == ["label", "pushback", "label", "label"])
    }

    @Test func `at rung 2 the card asks through a new case, and the grader reads his answer against it`() async {
        let situation = "Your team chat gets flooded during a launch, then people mute it, and an hour later it is quiet; what keeps pulling activity toward its usual level?"
        let model = Model(labels: [label(.terms)], newCase: move(situation))
        let s = session(model, newCase: .init(before: [], among: []))
        await s.start()
        #expect(s.question == situation)
        await s.answer("People react to the flood by muting, which pulls the activity back down.")
        #expect(await model.asked == ["case", "label"])
        #expect(await model.texts.last?.contains("NEW CASE he was asked: \(situation)") == true)
        #expect(s.shown)

        // Without a case that passes the checks, the card asks its own question.
        let plain = session(Model(), newCase: .init(before: [], among: []))
        await plain.start()
        #expect(plain.question == card.cue)
        #expect(!plain.finding)
    }

    @Test func `a highlight opens on the tutor's question, aimed at his doubt, and his answer is read against it`() async {
        var mark = Card(id: "h", book: "b", source: .highlight(.question), context: "", cue: "\u{201C}\(passage)\u{201D}", prompt: "",
                        answer: passage, lead: nil, note: nil, spine: 0, offset: 0)
        mark.his = "Asked: does the loop ever push it further away?"
        func open(_ m: Model, _ setup: TutorSession.Setup = .init()) -> TutorSession {
            TutorSession(card: mark, gateway: Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: m), setup: setup)
        }
        let good = "A tank sits above its usual level after a storm; which way does a loop like this move it, up or down?"
        let model = Model(labels: [label(.terms)], newCase: filled(["point": "p", "question": good]))
        let s = open(model, .init(rightCold: 1))
        await s.start()
        #expect(s.question == good && !s.finds)
        #expect(await model.texts.last?.contains("does the loop ever push it further away?") == true)
        await s.answer("Down, back to where it was.")
        #expect(await model.texts.last?.contains("QUESTION he was asked: \(good)") == true)

        // The same question next time, without asking the model for it.
        #expect(open(Model(), .init(opening: good)).question == good)
        // One that leans on what he can't see, or hands over the passage, doesn't pass: the card shows the highlight.
        for bad in ["What does the passage say happens to a stock that is pushed away from its level?",
                    "Why is it that the loop will try to pull it back down when the stock climbs?"] {
            let t = open(Model(newCase: filled(["point": "p", "question": bad])))
            await t.start()
            #expect(t.question == mark.cue && !t.finding)
        }
    }

    @Test func `a question written ahead is asked without another request, until he answers it`() async {
        let mark = Card(id: "h", book: "b", source: .highlight(.key), context: "", cue: "\u{201C}\(passage)\u{201D}", prompt: "",
                        answer: passage, lead: nil, note: nil, spine: 0, offset: 0)
        let good = "A tank sits above its usual level after a storm; which way does a loop like this move it, up or down?"
        let model = Model(labels: [label(.terms)], newCase: filled(["point": "p", "question": good]))
        let s = TutorSession(card: mark, gateway: Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: model))
        #expect(!s.take(up: mark, .init()), "nothing is written yet")
        // Two asks at once, as when he reaches the card with its question still on the way, are one request.
        async let ahead: Void = s.start()
        async let reached: Void = s.start()
        _ = await (ahead, reached)
        #expect(await model.asked == ["opening"])
        #expect(s.take(up: mark, .init(rightCold: 1)) && s.question == good && !s.waits)
        // He has since asked about it, or answered it elsewhere: it wants another question.
        var asked = mark
        asked.his = "Asked: does the loop ever push it further away?"
        #expect(!s.take(up: asked, .init()) && !s.take(up: mark, .init(openings: ["Another?"])))
        await s.answer("Down, back to where it was.")
        #expect(!s.take(up: mark, .init()))
    }

    @Test func `at rung 3 the card asks a what-if, and a case that asks no what-if doesn't take its place`() async {
        let whatIf = "Your phone sat near five unread messages until a busy morning left forty, and by evening you had read it back near five. Would it have come back near five if the messages had kept arriving all afternoon?"
        let s = session(Model(newCase: move(whatIf)), newCase: .init(before: [], among: [], whatIf: true))
        await s.start()
        #expect(s.question == whatIf)
        #expect(s.whatIf)
        // They take turns: the first changes what the idea depends on, the next what it doesn't.
        let next = Model(newCase: move(whatIf))
        await session(next, newCase: .init(before: ["an earlier case"], among: [], whatIf: true)).start()
        #expect(await next.systems.last?.contains("would still have happened") == true)
        #expect(await next.systems.last?.contains("would not have happened") == false)

        let plain = "When your group chat suddenly gets very busy, what do people in it tend to do?"
        let asked = session(Model(newCase: move(plain)), newCase: .init(before: [], among: [], whatIf: true))
        await asked.start()
        #expect(asked.question == card.cue)
        #expect(!asked.whatIf)
    }

    /// The skill's \u{201C}just tell me\u{201D} and its re-test: he can have the explanation at the tutor's first question,
    /// and one case follows it, read against that case. What he writes there was just told him, so it doesn't count as
    /// having reached the idea.
    @Test func `the explanation is his at any question, and a case re-tests it without counting`() async {
        let retest = "Your phone sits near five unread messages, then a busy morning leaves forty waiting. What happens to that number over the afternoon?"
        let model = Model(labels: [label(.missing), label(.idea)], moves: [.narrower: [narrower], .explain: [explanation]],
                          newCase: move(retest))
        let s = session(model)
        await s.answer("it stays where it is")
        #expect(s.offers.contains(.explain))
        await s.take(.explain)
        #expect(s.turns.map(\.move) == [.narrower, .explain, .retest])
        #expect(s.turns.last?.say == retest)
        #expect(!s.shown)
        await s.answer("I'd read them until it's back near five")
        #expect(await model.asked == ["label", "narrower", "explain", "case", "label"])
        #expect(await model.texts.last?.contains("NEW CASE he was asked: \(retest)") == true)
        #expect(s.turns.last?.showed == .idea)
        #expect(s.reached == .missing)
        #expect(s.shown)
    }

    /// One cold miss in five goes straight to the book's words, so tutored ideas can be compared with ideas only read.
    /// Only a miss: an idea in his own words still gets the book's word for it.
    @Test func `a card drawn to skip the tutor shows the book's words on a miss, and only on a miss`() async {
        let named = move("Pushing back the other way is what the book calls a balancing feedback loop.", quote: quote)
        let model = Model(labels: [label(.missing), label(.idea)], moves: [.narrower: [narrower], .name: [named]])
        let missed = session(model, skip: true)
        await missed.answer("it stays where it is")
        #expect(missed.skipped)
        #expect(missed.shown)
        #expect(missed.turns.isEmpty)
        #expect(await model.asked == ["label"])

        let idea = session(model, skip: true)
        await idea.answer("it pushes back the other way")
        #expect(!idea.skipped)
        #expect(await model.asked == ["label", "label", "name"])
    }
}
