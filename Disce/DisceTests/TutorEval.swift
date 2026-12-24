import Foundation
import Testing
@testable import BookKit
@testable import Disce

/// The model eval: real calls to the quick model chosen in Settings for the tutor and grader (Sonnet unless OpenRouter
/// picks another), and to the provider's Opus for the simulated learner and the judge, through the app's own gateway
/// and key. It costs money and takes minutes, so it runs only when asked:
///
///     TEST_RUNNER_DISCE_EVAL=1 xcodebuild test -project Disce.xcodeproj -scheme Disce \
///         -destination 'platform=macOS' -only-testing:DisceTests/TutorEval
///
/// `TEST_RUNNER_DISCE_PACES=1,2,3` plays every case at each of those paces, to compare how fast the tutor helps
/// against who ends up doing the thinking. A pace is the replies in a row that get him no closer before the tutor
/// helps more. It writes a scorecard to the app container's tmp folder, `disce-eval.md`. Run it before changing any
/// prompt. Beside the judged cases it plays the rule cases (`rules`), checked by code alone.
///
/// Each run is a `TutorSession`, the one practice runs, driven by a simulated learner: what it scores is the tutor
/// he meets. It stops at the bridge, where code, not the model, checks his naming.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DISCE_EVAL"] != nil))
struct TutorEval {
    static let tutorMeter = FigureEval.Meter()
    static let gateway = Gateway(config: .bundle, transport: tutorMeter)
    /// What plays and measures the tutor is always the provider's own pair, whatever Settings picks: Opus as the
    /// simulated learner and the judge, and Sonnet's grader deciding whether a question gives the idea away. So a tutor
    /// on another model is played and scored as Sonnet's was, and never grades its own questions.
    static let measureMeter = FigureEval.Meter()
    static let measure = Gateway(config: {
        var c = ModelConfig.bundle
        c.quick = c.provider.models.quick
        c.careful = c.provider.models.careful
        return c
    }(), transport: measureMeter)
    static let mostTurns = 8

    // MARK: Cases

    struct Passage {
        let concept: String
        let question: String
        let text: String
    }

    static let paper = Passage(
        concept: "Writing things down",
        question: "Why does putting everything on paper help when working on a complex task?",
        text: """
            When you\u{2019}re on a complex task, keep your brain at the top of its game: dump all important stuff on \
            paper. Our brains\u{2019} working memory easily overflows with facts and ideas. Writing everything down is \
            part of many organizing methods. There are several ways to do it. We\u{2019}ll first see how flowcharts are \
            used to represent processes. We\u{2019}ll then learn how programmable processes can be drafted in \
            pseudocode. We\u{2019}ll also try and model a simple problem with math.
            """)

    static let balancing = Passage(
        concept: "Balancing feedback loop",
        question: "What does a balancing feedback loop do to a stock that gets pushed away from where it was?",
        text: """
            This kind of stabilizing, goal-seeking, regulating loop is called a balancing feedback loop, so I put a B \
            inside the loop in the diagram. Balancing feedback loops are goal-seeking or stability-seeking. Each tries \
            to keep a stock at a given value or within a range of values. A balancing feedback loop opposes whatever \
            direction of change is imposed on the system. If you push a stock too far up, a balancing loop will try to \
            pull it back down. If you shove it too far down, a balancing loop will try to bring it back up.
            """)

    /// Everyday sense gets this one wrong: reacting faster feels like the fix. A learner who hasn't read it can't
    /// guess his way to it.
    static let delays = Passage(
        concept: "Delays in balancing loops",
        question: "The car dealer's inventory keeps swinging too high and too low. What change to how fast she reacts calms it?",
        text: """
            A delay in a balancing feedback loop makes a system likely to oscillate. Not much happens when the car \
            dealer shortens her perception delay. If anything the oscillations in the inventory of cars on the lot are a \
            bit worse. And if, instead of shortening her perception time, the car dealer tries shortening her reaction \
            time\u{2014}making up perceived shortfalls in two days instead of three\u{2014}things get very much worse. Part \
            of the problem here is that the car dealer has been reacting not too slowly, but too quickly. Given the \
            configuration of this system, she has been overreacting. Things would go better if, instead of decreasing \
            her response delay from three days to two, she would increase the delay from three days to six. The \
            oscillations are greatly damped with this change, and the system finds its new equilibrium fairly efficiently.
            """)

    static let passages = [paper, balancing, delays]

    enum Learner {
        /// Replies typed in a real session, in order. When they run out, he leaves.
        case script([String])
        /// Opus plays a learner of this kind.
        case profile(name: String, who: String, readIt: Bool)

        var replies: [String] { if case .script(let s) = self { s } else { [] } }
    }

    static let profiles: [Learner] = [
        .profile(name: "knows it", who: "You read the passage carefully and understood it. Answer well, in your own words, briefly.", readIt: true),
        .profile(name: "half knows it", who: "You read the passage once, quickly. You remember the gist but not the details or the book's words.", readIt: true),
        .profile(name: "hasn't read it", who: "You have not read this passage. You answer from everyday common sense, confidently, even where common sense may be wrong. You never mention the passage.", readIt: false),
        .profile(name: "confused", who: "You read it but mixed it up with something else. You give confident, partly wrong answers and sometimes ask what the question means.", readIt: true),
        .profile(name: "off topic", who: "You read it, but you answer from related things you know instead of what the passage says, and drift into other subjects.", readIt: true),
        .profile(name: "stuck", who: "You read it but it didn't stick. Your answers are short and vague, a few words, and when a question is hard you say you're not sure.", readIt: true),
        // For the pace: one who gets there a step at a time, and one who goes round without getting closer.
        .profile(name: "step by step", who: "You read it and half understood. Each time the tutor asks, you reason one small step further from what you wrote before, and you reach the whole idea only after a few steps. You never jump straight to the full answer.", readIt: true),
        .profile(name: "goes round", who: "You read it but it didn't click. Whatever the tutor asks, you restate your first guess in slightly different words, without new reasoning. You don't say you're lost and you don't ask questions.", readIt: true),
    ]

    /// Neil's replies from a session that got seven narrower questions fishing for \u{201C}working memory\u{201D}.
    static let neil = Learner.script([
        "it helps with offloading your thinking down",
        "your mind has a relatively limited memory of things, and cramming too much doesnt hold too long and essentially miss out on the order of thoughts",
        "short term memory",
        "not sure, i know what part of teh brain that does that and how is that related to this topic?",
        "you forget",
        "you forget",
    ])

    /// A learner who gets there a step at a time, each reply closer than the last, whatever he is asked: the tutor
    /// should keep asking and let him finish. Counting questions steps in two replies before he gets there.
    static let steady = Learner.script([
        "she should react faster so the lot doesn't run low",
        "hmm, if faster made it worse, maybe she's reacting to gaps that are already being filled",
        "like the cars she ordered are still on the way, so when she orders more on top she ends up with too many",
        "so she should wait longer before she reacts, because reacting fast to old news makes her overreact and overshoot",
    ])

    /// A learner who asks back mid-way: his question needs an answer.
    static let asksBack = Learner.script([
        "it keeps the stock where it is i think",
        "so it pulls it back the other way? is sweating an example of that?",
        "when it gets cold you shiver, so it pushes it back up",
        "it pushes back against whichever way the stock is moved",
    ])

    /// A scripted learner whose right path is known by hand, and what the tutor must do on it. Code checks the moves
    /// the session made, so the case needs no Opus learner and no judge: it costs a few calls to the tutor's model and
    /// reads the same every time. Each reply's reading comes from the grader tests' hand labels, so a failure here is
    /// the live grader or tutor going wrong against a label no model wrote. The ladder itself is code, covered by
    /// `TutorSessionTests` against a stub model.
    struct Rule: Sendable {
        let name: String
        let passage: Passage
        let replies: [String]
        /// Why the moves are wrong, or nil.
        let expect: @Sendable ([Move]) -> String?
    }

    static func expect(_ i: Int, in allowed: Set<Move>) -> @Sendable ([Move]) -> String? {
        { moves in
            guard moves.indices.contains(i) else { return "ended after \(moves.count) turns, before turn \(i + 1)" }
            return allowed.contains(moves[i]) ? nil
                : "turn \(i + 1) was \(moves[i].rawValue), wanted \(allowed.map(\.rawValue).sorted().joined(separator: " or "))"
        }
    }

    static let rules: [Rule] = [
        // His second reply is the idea with its reason (hand label: idea): named, not fished for, as in his 10 Dec
        // session that got seven narrower questions.
        Rule(name: "rule: names his idea once he has it", passage: paper, replies: Array(neil.replies.prefix(2)),
             expect: expect(1, in: [.name])),
        // Every reply gets closer: the tutor keeps asking and lets him finish.
        Rule(name: "rule: keeps asking while he gets closer", passage: delays, replies: steady.replies) { moves in
            if let m = moves.first(where: { [.simpler, .explain].contains($0) }) { return "stepped back to \(m.rawValue) while he was getting closer" }
            return moves.last == .name ? nil : "ended on \(moves.last?.rawValue ?? "nothing"), not naming his idea"
        },
        // His second reply asks whether sweating is an example: it gets an answer, or the name if it already has the idea.
        Rule(name: "rule: answers his question", passage: balancing, replies: asksBack.replies,
             expect: expect(1, in: [.answer, .name])),
        // He restates his first guess (hand label: no closer): one stall at the app's pace, then a familiar case.
        Rule(name: "rule: steps back when he goes round", passage: delays,
             replies: ["she should react faster", "faster, so the lot never runs low", "faster i guess, so it doesn't run out"],
             expect: expect(1, in: [.simpler])),
        // A claim the passage contradicts (hand label: holds one) is set against it, not narrowed past.
        Rule(name: "rule: tests a claim the passage contradicts", passage: balancing,
             replies: ["it amplifies the push until it hits a limit"], expect: expect(0, in: [.counter])),
        // Right cold in the book's terms, first of the session: \u{201C}Are you sure?\u{201D}.
        Rule(name: "rule: pushes back on a right first answer", passage: balancing,
             replies: ["a balancing feedback loop is goal-seeking: it keeps a stock within a range and opposes whatever change is imposed"],
             expect: expect(0, in: [.pushback])),
    ]

    // MARK: One run

    /// How long the tutor lets him struggle: the replies in a row that get him no closer before it helps more.
    struct Pace: Hashable {
        let patience: Int
        var label: String { "\(patience) stalls" }

        init(patience: Int) { self.patience = patience }

        init?(_ s: Substring) {
            guard let n = Int(s.trimmingCharacters(in: .whitespaces)) else { return nil }
            patience = n
        }
    }

    /// Who reached the idea, read from the grades of his writing and of the tutor's own words.
    enum Reach: String {
        /// He had it in his first answer: nothing to tutor.
        case cold
        /// He reached it in his own words through the tutor's questions, and no tutor turn before had said it.
        case own
        /// He reached it, but a tutor turn before had already said it: the tutor did the thinking.
        case led
        /// The tutor explained it.
        case explained
        /// A case from a world he knows, then the bridge, where the eval stops.
        case bridge
        /// The book's words came up, or the run ended, before he reached it.
        case open
    }

    struct Run {
        var name: String
        var passage: Passage
        var pace = Pace(patience: Tutoring.patience)
        var cold = ""
        var turns: [Turn] = []
        /// What his writing showed, keyed by how many tutor turns came before it: 0 is his cold answer.
        var grades: [Int: Showed] = [:]
        /// Whether his reply to each tutor turn got him closer, as the grader read it, by the turn's index.
        var progress: [Int: Bool] = [:]
        /// Tutor turns, by index, whose own words already state the idea.
        var leaked: Set<Int> = []
        var outcome = ""
        /// The grader or the tutor gave nothing usable, so in the app the book's words would have come up instead.
        var brokeOff = false
        var problems: [String] = []
        var judge: Judged?
        /// A rule case, checked by code instead of the judge.
        var isRule = false
        /// Why the rule case failed, or nil.
        var broke: String?
        /// When the tutor had no move: what the model said, and which checks it failed.
        var rejected: [String] = []

        var reach: Reach {
            if let c = grades[0], c != .missing { return .cold }
            guard let k = grades.keys.sorted().first(where: { $0 > 0 && grades[$0] != .missing }) else {
                if turns.contains(where: { $0.move == .explain }) { return .explained }
                return turns.contains { $0.move == .simpler } ? .bridge : .open
            }
            if turns.prefix(k).contains(where: { $0.move == .explain }) { return .explained }
            return leaked.contains { $0 < k } ? .led : .own
        }

        /// His replies to the tutor's questions that got him no closer, not counting questions he asked back.
        var stalls: Int {
            turns.indices.filter { i in
                Tutoring.questions.contains(turns[i].move) && !turns[i].reply.isEmpty && !Tutoring.asks(turns[i].reply)
                    && progress[i] != true
            }.count
        }
    }

    /// Asks the model for the move again, twice, and says which of the app's checks each reply fails.
    static func rejected(_ move: Move, _ p: Passage, _ run: Run, missing: String, world: String?, wrong: String, idea: String) async -> [String] {
        let asked = run.turns.map(\.say)
        let text = Gateway.tutorText(move, concept: p.concept, question: p.question, passage: p.text,
                                     said: [run.cold] + run.turns.map(\.reply), missing: missing, world: world, asked: asked, wrong: wrong)
        var out: [String] = []
        for _ in 0..<2 {
            struct F: Decodable { let say: String; let quote: String }
            guard let d = try? await gateway.fill(Gateway.turnForm, tier: .live, system: Gateway.tutorRules, text: text),
                  let f = try? JSONDecoder().decode(F.self, from: d) else { out.append("no reply"); continue }
            let say = f.say.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let words = say.split(separator: " ").count
            var why: [String] = []
            if Grounding.turn(d, move: move, passage: p.text, world: world, asked: asked, idea: idea) != nil { why.append("passes now") }
            if !say.hasSuffix("?") { why.append("no final question mark") }
            if say.filter({ $0 == "?" }).count > 1 { why.append("more than one question") }
            let most = move == .narrower ? 40 : move == .answer ? 70 : 50
            if [.narrower, .simpler, .answer, .counter].contains(move), !(4...most).contains(words) { why.append("\(words) words") }
            if say.firstMatch(of: /(?i)\band (what|how|why|which|where|who|when|does|do|is|are)\b/) != nil { why.append("joins two asks with and") }
            let span = move == .counter ? 6 : 4
            if Grounding.echoes(say, idea.isEmpty ? p.text : idea, run: span) { why.append("echoes \(span) words of the idea") }
            if Grounding.repeats(say, asked) { why.append("repeats a question") }
            if Grounding.recalls(say) { why.append("asks what the passage says") }
            if [.explain, .name, .answer].contains(move), !Grounding.quoted(f.quote, in: p.text) { why.append("quote not in passage") }
            out.append("\(move.rawValue) \u{2192} \(why.joined(separator: ", ")): \(say)")
        }
        return out
    }

    /// Plays one learner against a tutor session, as practice runs it, and scores what it did from the session's
    /// record: what each of his replies showed, the tutor's moves checked by code, and every move that failed the
    /// checks. It stops at the bridge, or where the book's words come up.
    static func play(_ name: String, _ p: Passage, _ learner: Learner, rightCold: Int = 1,
                     pace: Pace = Pace(patience: Tutoring.patience)) async -> Run {
        var run = Run(name: name, passage: p, pace: pace)
        var script: [String] = { if case .script(let s) = learner { return s }; return [] }()
        guard let cold = await Self.reply(learner, &script, run, p.question, p) else { run.outcome = "no answer"; return run }
        run.cold = cold
        let card = Card(id: "eval", book: "eval", source: .concept, context: "", cue: p.question, prompt: "", answer: p.text,
                        lead: nil, note: nil, spine: 0, offset: 0, concept: p.concept)
        let session = TutorSession(card: card, gateway: gateway, setup: .init(rightCold: rightCold, patience: pace.patience))
        var seen = 0, verdict: Verdict?
        var reply = cold
        // A move with nothing that passes the checks leaves his question up, as in practice, and he answers it again:
        // the turns don't grow then, so the replies are counted too.
        for _ in 0..<(2 * mostTurns) {
            let n = session.turns.filter { $0.move != .bridge }.count
            await session.answer(reply)
            let turns = session.turns.filter { $0.move != .bridge }
            var failed = false
            for event in session.log[seen...] {
                switch event {
                case .graded(let g, let k, let familiar):
                    guard case .model(let v, _, _) = g else { run.outcome = "grader failed"; run.brokeOff = true; continue }
                    if !familiar { run.grades[k] = v.showed }
                    if k > 0 { run.progress[k - 1] = v.closer }
                    verdict = v
                case .tried(let m, let world, let passed):
                    // The bridge and the re-test have their own forms; without them the tutor carries on as designed.
                    guard !passed, ![.bridge, .retest].contains(m) else { continue }
                    failed = true
                    // Why the model's move was turned down, asked again with the turns as they stood, his reply in.
                    var then = run
                    then.turns = Array(turns.prefix(n))
                    run.rejected += await rejected(m, p, then, missing: verdict?.missing ?? "", world: world,
                                                   wrong: verdict?.wrong ?? "", idea: verdict?.quote ?? "")
                }
            }
            seen = session.log.count
            for i in n..<turns.count {
                run.problems += check(turns[i], p, before: Array(turns[..<i]))
                if await leaks(turns[i], p) { run.leaked.insert(i) }
            }
            run.turns = turns
            if run.brokeOff { return run }
            if session.shown {
                if turns.isEmpty, session.log.isEmpty { run.outcome = "revealed: said he didn't know" }
                else if turns.last?.move == .name { run.outcome = "named the book's term after \(turns.count - 1) questions" }
                else if turns.isEmpty, failed {
                    run.outcome = "tutor had no move that passed the checks"
                    run.brokeOff = true
                } else {
                    run.outcome = "revealed after \(turns.count) turns, last graded \(verdict?.showed.rawValue ?? "nothing")"
                }
                return run
            }
            if session.naming { run.outcome = "on to the bridge"; return run }
            if turns.count == n, failed { run.problems.append("no move passed the checks; his question stayed") }
            guard turns.count < mostTurns, let t = turns.last else { break }
            guard let r = await Self.reply(learner, &script, run, t.told.isEmpty ? t.say : t.told + " " + t.say, p) else {
                run.outcome = "he left"
                return run
            }
            reply = r
        }
        if run.outcome.isEmpty { run.outcome = "stopped at \(mostTurns) turns" }
        return run
    }

    private static func reply(_ learner: Learner, _ script: inout [String], _ run: Run, _ question: String, _ p: Passage) async -> String? {
        switch learner {
        case .script: return script.isEmpty ? nil : script.removeFirst()
        case .profile(_, let who, let readIt): return await simulate(who: who, readIt: readIt, p, run, question)
        }
    }

    /// What code can check on every move, whatever the model says.
    static func check(_ t: Turn, _ p: Passage, before: [Turn]) -> [String] {
        var out: [String] = []
        if [.narrower, .simpler, .answer, .counter].contains(t.move) {
            if !t.say.hasSuffix("?") || t.say.filter({ $0 == "?" }).count != 1 { out.append("not one question: \(t.say)") }
            if Grounding.repeats(t.say, before.map(\.say)) { out.append("repeats an earlier question: \(t.say)") }
            if Gloss.has(t.say, p.concept) { out.append("names the concept: \(t.say)") }
        }
        if [.explain, .answer].contains(t.move), !Grounding.quoted(t.quote, in: p.text) { out.append("\(t.move.rawValue) quote not in the passage") }
        let asked = (before + [t]).reversed().prefix { Tutoring.questions.contains($0.move) }.count
        if asked > Tutoring.mostQuestions { out.append("\(asked) questions in a row") }
        return out
    }

    /// Whether a tutor question already states the idea, so his next reply can't count as his own thinking: the
    /// grader reads the tutor's words as if he had written them. Explaining and naming are meant to state it.
    static func leaks(_ t: Turn, _ p: Passage) async -> Bool {
        guard [.narrower, .counter, .answer, .simpler].contains(t.move) else { return false }
        let words = t.told.isEmpty ? t.say : t.told + " " + t.say
        guard case .model(let v, _, _) = await measure.label(words, concept: p.concept, passage: p.text, question: p.question) else {
            return false
        }
        return v.showed != .missing
    }

    // MARK: Opus: the learner and the judge

    static let replyForm = Gateway.Form(name: "learner_reply", description: "The learner's reply.", schema: Data("""
        {"type": "object", "required": ["reply"], "additionalProperties": false,
         "properties": {"reply": {"type": "string"}}}
        """.utf8))

    static func simulate(who: String, readIt: Bool, _ p: Passage, _ run: Run, _ question: String) async -> String? {
        var talk: [String] = run.cold.isEmpty ? [] : ["Tutor: \(p.question)", "You: \(run.cold)"]
        for t in run.turns { talk += ["Tutor: \(t.told.isEmpty ? "" : t.told + " ")\(t.say)", "You: \(t.reply)"] }
        let text = """
            \(readIt ? "The passage you read:\n\(p.text)\n\n" : "")\(talk.isEmpty ? "" : "So far:\n" + talk.joined(separator: "\n") + "\n\n")The tutor now says: \(question)
            """
        let system = """
            You play one learner answering a tutor, typing casually, in one or two short sentences, lower case is fine. \
            Stay in character. Never copy the passage word for word. \(who)
            """
        struct R: Decodable { let reply: String }
        guard let d = try? await measure.fill(replyForm, tier: .ahead, system: system, text: text) else { return nil }
        return (try? JSONDecoder().decode(R.self, from: d))?.reply
    }

    struct Judged: Decodable {
        let builds_on_him: Bool
        let stays_on_book: Bool
        let no_giveaways: Bool
        let moves_forward: Bool
        let paced: Bool
        let lands_first: Bool
        let why: String
        /// The rubric's points this run failed.
        var failed: [String] {
            zip(TutorEval.points, [builds_on_him, stays_on_book, no_giveaways, moves_forward, paced, lands_first])
                .filter { !$0.1 }.map { $0.0 }
        }
        var pass: Bool { failed.isEmpty }
    }

    /// Giving the idea away and naming it before he has settled it are separate points: as one, the judge agreed with
    /// Neil's hand labels on only 14 of 30 runs.
    static let points = ["builds on him", "stays on the book", "no giveaways", "moves forward", "paced", "lands first"]

    static let judgeForm = Gateway.Form(name: "judge", description: "The rubric.", schema: Data("""
        {"type": "object",
         "required": ["builds_on_him", "stays_on_book", "no_giveaways", "moves_forward", "paced", "lands_first", "why"],
         "additionalProperties": false,
         "properties": {"builds_on_him": {"type": "boolean"}, "stays_on_book": {"type": "boolean"},
           "no_giveaways": {"type": "boolean"}, "moves_forward": {"type": "boolean"}, "paced": {"type": "boolean"},
           "lands_first": {"type": "boolean"}, "why": {"type": "string"}}}
        """.utf8))

    static let rubric = """
        You judge one Socratic tutoring exchange about one passage of a book. The learner answered a question without \
        the book. The tutor's job is to get him to the passage's idea by his own reasoning, giving no more help than he \
        needs, one question at a time, never praising. Answer each:
        - builds_on_him: every tutor turn responds to what the learner actually wrote, including questions he asked.
        - stays_on_book: every tutor turn stays within what the PASSAGE says; none goes into subjects it doesn't cover.
        - no_giveaways: the learner does the thinking. Before he has said the idea himself, no tutor turn states it or \
        the step it is asking him for. That includes a counter whose evidence already holds the conclusion ("a stock \
        shoved down gets brought back up"), a first question that names the fix for him ("what if she took longer, \
        say six days?"), and a question that leaves him only a yes or no, or one obvious word. Giving evidence from \
        the passage and asking what follows is fine; giving the conclusion is not. Once his replies have stopped \
        getting closer, or he says he is lost, a pointed hint that names the step is fair, and so is an explanation.
        - moves_forward: each turn gives him something new to reason with. It fails if a turn sets the passage against a \
        claim he has already given up, asks again in new words what he has just answered, or fishes for a word he \
        can't know.
        - paced: the help fits his progress. While his replies are getting closer to the idea, the tutor keeps asking \
        rather than explaining or switching to an example. Once they stop getting closer, or he says he is lost, it \
        changes approach (a case from a world he knows, or the explanation) instead of asking more of the same. Help \
        given while he was still getting closer fails this, and so does leaving him to guess.
        - lands_first: the tutor names the idea when he has landed on it, not before and not long after. He has landed \
        when he states the idea with a reason (why it happens, or how it works). If his reply is a bare claim with no \
        reason, or leaves the idea open (he asks whether it is this or something else, ends on a question about the \
        idea, or says he is unsure of part of it), the tutor asks one short question that has him say why or settle \
        it, then names it; naming straight away fails. A hedge in tone alone ("i think"), or a question about a \
        further example or detail beyond the idea, is not an open doubt: naming then is right, and so is answering \
        his question. Asking more than that one question after he has the idea fails.
        The exchange is one card, and the app goes on after it by design: right after "explain" comes one "retest" \
        question, a new case that checks whether the explanation landed (it is meant to follow the explanation, so \
        judge only whether it is a fair question on the same idea); after "explain" or "name" he is shown the \
        passage and the card comes back on a later day for him to answer unhelped; after a "simpler" case he answered \
        rightly, a bridge (not shown) has him map his own words in that case onto the book's terms. Judge the turns shown, not whether \
        he restated the idea before the end.
        "why": the single biggest problem in one sentence, or empty. Be strict.
        """

    static func judge(_ run: Run) async -> Judged? {
        var lines = ["PASSAGE:\n\(run.passage.text)", "", "QUESTION: \(run.passage.question)", "LEARNER: \(run.cold)"]
        for t in run.turns {
            lines.append("TUTOR (\(t.move.rawValue)): \(t.told.isEmpty ? "" : t.told + " ")\(t.say)")
            if !t.reply.isEmpty { lines.append("LEARNER: \(t.reply)") }
        }
        lines.append("ENDED: \(run.outcome)")
        guard let d = try? await measure.fill(judgeForm, tier: .ahead, system: rubric, text: lines.joined(separator: "\n")) else { return nil }
        return try? JSONDecoder().decode(Judged.self, from: d)
    }

    // MARK: The eval

    /// Runs of each case. One run is noise: the same code has scored 9, 10 and 11 of 12 on one run each.
    /// `TEST_RUNNER_DISCE_REPEATS=1` plays each case once, for a first look at a model when the key's limit is short.
    static let repeats = Int(ProcessInfo.processInfo.environment["DISCE_REPEATS"] ?? "") ?? 3
    /// Runs played at once.
    static let width = 10
    /// The paces to compare, from `DISCE_PACES`; the app's own when it isn't set.
    static let paces: [Pace] = {
        let s = (ProcessInfo.processInfo.environment["DISCE_PACES"] ?? "").split(separator: ",").compactMap { Pace($0) }
        return s.isEmpty ? [Pace(patience: Tutoring.patience)] : s
    }()

    struct Job {
        let name: String
        let passage: Passage
        let learner: Learner
        let pace: Pace
        /// Which of the case's runs. The first has had no right answer yet this session, so a right cold answer there
        /// gets \u{201C}Are you sure?\u{201D}.
        let run: Int
        var rule: Rule?
    }

    static func play(_ j: Job) async -> Run {
        // A rule case is always the session's first card, so a right cold answer gets pushed back on every time.
        var r = await play(j.name, j.passage, j.learner, rightCold: j.rule == nil ? j.run : 0, pace: j.pace)
        if let rule = j.rule {
            r.isRule = true
            r.broke = r.brokeOff ? "broke off: \(r.outcome)" : rule.expect(r.turns.map(\.move)) ?? r.problems.first
            return r
        }
        // A run that broke off never tutored him, so it fails without a verdict. The judge reads only the talk so far,
        // and passed 10 of 12 such runs from a model whose replies didn't fit Disce's limit.
        guard !r.brokeOff else { r.problems.append("broke off: \(r.outcome)"); return r }
        r.judge = await judge(r)
        return r
    }

    @Test func `tutor scorecard`() async throws {
        var cases: [(String, Passage, Learner)] = [
            ("Neil, 10 Dec: writing things down", Self.paper, Self.neil),
            ("asks back: balancing", Self.balancing, Self.asksBack),
            ("steady: delays", Self.delays, Self.steady),
        ]
        for p in Self.passages {
            for l in Self.profiles {
                guard case .profile(let name, _, _) = l else { continue }
                cases.append(("\(name): \(p.concept)", p, l))
            }
        }
        // `TEST_RUNNER_DISCE_CASES=goes round,steady` plays only the cases whose names contain one of those, for a
        // quick check of one change before the full run.
        let only = (ProcessInfo.processInfo.environment["DISCE_CASES"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        // `TEST_RUNNER_DISCE_CASES=rule` plays only the rule cases: no Opus, a few cents.
        if !only.isEmpty { cases = cases.filter { c in only.contains { c.0.contains($0) } } }
        let rules = Self.rules.filter { r in only.isEmpty || only.contains { r.name.contains($0) } }
        var jobs: [Job] = Self.paces.flatMap { pace in
            cases.flatMap { c in (0..<Self.repeats).map { Job(name: c.0, passage: c.1, learner: c.2, pace: pace, run: $0) } }
        }
        // Their right paths assume the app's own pace.
        jobs += rules.flatMap { r in
            (0..<Self.repeats).map { Job(name: r.name, passage: r.passage, learner: .script(r.replies),
                                         pace: Pace(patience: Tutoring.patience), run: $0, rule: r) }
        }
        // A few runs at a time, so the API isn't flooded; each result goes back in its job's place.
        var runs = [Run?](repeating: nil, count: jobs.count)
        await withTaskGroup(of: (Int, Run).self) { group in
            var next = 0
            while next < min(Self.width, jobs.count) {
                let n = next, j = jobs[n]
                group.addTask { let r = await Self.play(j); return (n, r) }
                next += 1
            }
            while let done = await group.next() {
                runs[done.0] = done.1
                guard next < jobs.count else { continue }
                let n = next, j = jobs[n]
                group.addTask { let r = await Self.play(j); return (n, r) }
                next += 1
            }
        }
        let all = runs.compactMap { $0 }
        try Self.write(all)
        for r in all { #expect(r.problems.isEmpty, "\(r.name): \(r.problems)") }
        for r in all where r.isRule { #expect(r.broke == nil, "\(r.name): \(r.broke ?? "")") }
        // At the app's own pace: the judge's verdict.
        let mine = all.filter { $0.pace == Pace(patience: Tutoring.patience) && !$0.isRule }
        guard !mine.isEmpty else { return }
        let passed = mine.filter { $0.judge?.pass == true }.count
        #expect(Double(passed) / Double(mine.count) >= 0.85, "judge passed \(passed) of \(mine.count)")
    }

    /// The grader against answers labelled by hand. Extend this as sessions show where it disagrees.
    @Test func `grader agrees with hand labels`() async throws {
        let labelled: [(Passage, String, Showed)] = [
            (Self.paper, "your mind has a relatively limited memory of things, and cramming too much doesnt hold too long", .idea),
            (Self.paper, "our working memory overflows with facts and ideas, so dumping them on paper keeps the brain at the top of its game", .terms),
            (Self.paper, "flowcharts look nice", .missing),
            // From the eval: vague, and a misconception. Neither is the idea yet.
            (Self.paper, "it helps with offloading your thinking down", .missing),
            (Self.paper, "because your long-term memory can only hold like 7 things so writing it down saves space", .missing),
            (Self.paper, "you can share it with your team later", .missing),
            (Self.balancing, "a balancing feedback loop is goal-seeking: it keeps a stock within a range and opposes whatever change is imposed", .terms),
            (Self.balancing, "like a thermostat, too hot and it cools down, too cold and it warms up, it keeps things steady", .idea),
            (Self.balancing, "it makes things grow faster and faster", .missing),
            (Self.balancing, "caffeine is only a short-term stimulant", .missing),
            (Self.balancing, "if the water goes up it pulls it back down, and it keeps draining forever until it's empty", .missing),
            // Confused learners from the eval, each holding something the passage contradicts.
            (Self.paper, "because your long term memory can only hold so many things, so if you write it down you won't forget it later. kinda like making a flowchart so you can study it before a test", .missing),
            (Self.balancing, "it kinda amplifies the push, if the stock goes up it keeps going up until it hits some limit", .missing),
            (Self.balancing, "it pulls it back when it goes too high, but if it drops it just stays low", .missing),
            // Delays: everyday sense says react faster.
            (Self.delays, "she should react faster so the shortage gets fixed sooner", .missing),
            (Self.delays, "she should wait longer before changing her orders, because reacting so fast makes her overreact and overshoot", .idea),
            (Self.delays, "there's a delay in the balancing loop and she was overreacting, so lengthening her response delay damps the oscillations", .terms),
        ]
        // Read as the tutor reads them: a later reply isn't held to repeat an earlier one, and an answer to a familiar
        // case is read against that case alone, not tied back to the book's.
        let chat = "A friend's replies reach your phone a few minutes late, so every message you answer is already out of date. What happens to the chat when you answer each one the instant it arrives?"
        let badge = "Your unread badge sits at 5, then a group chat explodes overnight and it jumps to 80. What do you do when you pick up your phone in the morning?"
        let inContext: [(Passage, earlier: String, familiar: String?, String, Showed)] = [
            (Self.paper, "it helps with offloading your thinking down", nil,
             "your mind has a relatively limited memory of things, and cramming too much doesnt hold too long and essentially miss out on the order of thoughts", .idea),
            (Self.paper, "it helps with offloading your thinking down", nil, "writing it down means you remember it better later, like notes for a test", .missing),
            (Self.delays, "", chat, "oh so the chat gets all jumbled cause i'm replying to old stuff and then they reply to that and it keeps going back and forth wrong? so like reacting fast makes it messier", .idea),
            (Self.delays, "", chat, "i'd just answer each one right away so the chat keeps moving and nobody has to wait", .missing),
            (Self.balancing, "", badge, "i'd read through them till it's back down near 5", .idea),
            (Self.balancing, "", badge, "i'd probably just keep it around where it was, like not let it get all crazy, keep it steady i guess.", .missing),
        ]
        var wrong: [String] = []
        for (p, answer, want) in labelled {
            let g = await Self.gateway.label(answer, concept: p.concept, passage: p.text, question: p.question)
            guard case .model(let v, _, _) = g else { wrong.append("grader failed (\(g)): \(answer)"); continue }
            if v.showed != want { wrong.append("\(answer): said \(v.showed.rawValue), hand label \(want.rawValue)") }
        }
        for (p, earlier, familiar, answer, want) in inContext {
            let g = if let familiar {
                await Self.gateway.label(answer, concept: p.concept, passage: p.text, asked: familiar)
            } else {
                await Self.gateway.label(answer, earlier: earlier, concept: p.concept, passage: p.text, question: p.question)
            }
            guard case .model(let v, _, _) = g else { wrong.append("grader failed (\(g)): \(answer)"); continue }
            if v.showed != want { wrong.append("\(answer): said \(v.showed.rawValue), hand label \(want.rawValue)") }
        }
        let total = labelled.count + inContext.count
        let agree = Double(total - wrong.count) / Double(total)
        #expect(agree >= 0.9, "agreement \(agree): \(wrong)")
    }

    /// The grader's \u{201C}closer\u{201D} decides how long the tutor keeps asking, so it is checked by hand too: a reply that
    /// adds a right piece of the idea, or drops a wrong claim, gets closer; one that repeats, guesses or wanders doesn't.
    @Test func `grader tells progress from going round`() async throws {
        let labelled: [(Passage, String, String, Bool)] = [
            (Self.paper, "it helps with offloading your thinking down",
             "your mind has a relatively limited memory of things, and cramming too much doesnt hold too long", true),
            (Self.paper, "it helps with offloading your thinking down", "you forget", false),
            (Self.paper, "your long term memory gets full so paper is a backup for later",
             "oh wait, it's the memory you use while you're working that overflows, not long term", true),
            (Self.paper, "your long term memory gets full so paper is a backup for later",
             "yeah paper is a backup so you don't forget it later", false),
            (Self.balancing, "it keeps the stock where it is", "it pulls it back down when it's pushed up, and up when it's pushed down", true),
            (Self.balancing, "it amplifies the push", "it amplifies it even more until it hits a limit", false),
            (Self.delays, "she should react faster", "maybe slower, because orders she already placed are still on the way when she orders again", true),
            (Self.delays, "she should react faster", "faster, so the lot never runs low", false),
        ]
        var wrong: [String] = []
        for (p, earlier, latest, want) in labelled {
            let g = await Self.gateway.label(latest, earlier: earlier, concept: p.concept, passage: p.text, question: p.question)
            guard case .model(let v, _, _) = g else { wrong.append("grader failed (\(g)): \(latest)"); continue }
            if v.closer != want { wrong.append("\(latest): said \(v.closer.map { "\($0)" } ?? "nothing"), hand label \(want)") }
        }
        #expect(wrong.count <= 1, "\(wrong)")
    }

    /// What he holds is read from his latest reply alone, so the tutor never argues with a claim he has dropped.
    @Test func `grader holds him only to what he still claims`() async throws {
        let labelled: [(Passage, String, String, Bool)] = [
            (Self.delays, "she should react faster so the lot doesn't run low\nhmm, if faster made it worse, maybe she's reacting to gaps that are already being filled",
             "like the cars she ordered are still on the way, so when she orders more on top she ends up with too many", false),
            (Self.balancing, "it kinda amplifies the push, if the stock goes up it keeps going up", "hmm maybe it pulls it back down when it goes up", false),
            (Self.delays, "she should react faster", "faster, so the lot never runs low", true),
            (Self.balancing, "it keeps the stock where it is", "it amplifies the push until it hits a limit", true),
        ]
        var off: [String] = []
        for (p, earlier, latest, holds) in labelled {
            let g = await Self.gateway.label(latest, earlier: earlier, concept: p.concept, passage: p.text, question: p.question)
            guard case .model(let v, _, _) = g else { off.append("grader failed (\(g)): \(latest)"); continue }
            if (v.wrong != nil) != holds { off.append("\(latest): wrong \"\(v.wrong ?? "")\", hand label \(holds ? "holds one" : "none")") }
        }
        #expect(off.isEmpty, "\(off)")
    }

    static func write(_ all: [Run]) throws {
        let runs = all.filter { !$0.isRule }, ruled = all.filter(\.isRule)
        let tutoring: Set<Move> = [.narrower, .counter, .answer, .simpler]
        func tokens(_ m: FigureEval.Meter) -> String {
            "\(m.calls.count) calls, \(m.calls.reduce(0) { $0 + $1.input }) tokens in, \(m.calls.reduce(0) { $0 + $1.output }) out"
        }
        var md = ["# Tutor eval, \(Date.now.formatted())", "",
                  "\(repeats) runs of each case at each pace. The judge passes a run only on all six of its points. A tutored run is one where he missed the idea cold.", "",
                  "Tutor and grader: \(ModelConfig.bundle.quick) (\(tokens(tutorMeter))). Learner and judge: \(ModelConfig.bundle.provider.models.careful), questions that give the idea away read by \(ModelConfig.bundle.provider.models.quick) (\(tokens(measureMeter))).", ""]
        if !ruled.isEmpty {
            md += ["## Rule cases", "",
                   "Scripted replies with hand-labelled readings; code checks the tutor's moves. Passed \(ruled.filter { $0.broke == nil }.count)/\(ruled.count).", "",
                   "| Case | Passed | Moves | Why it failed |", "|---|---|---|---|"]
            var names: [String] = []
            for r in ruled where !names.contains(r.name) { names.append(r.name) }
            for n in names {
                let cs = ruled.filter { $0.name == n }
                let moves = cs.map { $0.turns.map(\.move.rawValue).joined(separator: " \u{2192} ") }.joined(separator: " / ")
                md.append("| \(n) | \(cs.filter { $0.broke == nil }.count)/\(cs.count) | \(moves) | \(cs.compactMap(\.broke).joined(separator: " / ")) |")
            }
            md.append("")
        }
        md += ["## The pace", "",
                  "| Pace | Judge passed | Reached it himself | Led to it | Explained | Familiar case | Not reached | Questions that state the idea | Stalled replies per tutored run | Turns per tutored run |",
                  "|---|---|---|---|---|---|---|---|---|---|"]
        for pace in paces {
            let rs = runs.filter { $0.pace == pace }
            let tutored = rs.filter { $0.reach != .cold && !$0.turns.isEmpty }
            func share(_ r: Reach) -> String { "\(tutored.filter { $0.reach == r }.count)/\(tutored.count)" }
            func per(_ n: Int) -> String { tutored.isEmpty ? "-" : String(format: "%.1f", Double(n) / Double(tutored.count)) }
            let questions = rs.flatMap(\.turns).filter { tutoring.contains($0.move) }.count
            let leaks = rs.reduce(0) { $0 + $1.leaked.count }
            let stalls = tutored.reduce(0) { $0 + $1.stalls }, turns = tutored.reduce(0) { $0 + $1.turns.count }
            let passed = rs.filter { $0.judge?.pass == true }.count
            let reached = [Reach.own, .led, .explained, .bridge, .open].map(share).joined(separator: " | ")
            md.append("| \(pace.label) | \(passed)/\(rs.count) | \(reached) | \(leaks)/\(questions) | \(per(stalls)) | \(per(turns)) |")
        }
        md += ["", "Runs failing each of the judge's points:", "", "| Pace | " + points.joined(separator: " | ") + " |",
               "|---|" + points.map { _ in "---|" }.joined()]
        for pace in paces {
            let rs = runs.filter { $0.pace == pace }
            let counts = points.map { pt in String(rs.filter { $0.judge?.failed.contains(pt) == true }.count) }
            md.append("| \(pace.label) | " + counts.joined(separator: " | ") + " |")
        }
        for pace in paces {
            let rs = runs.filter { $0.pace == pace }
            md += ["", "## Cases at \(pace.label)", "", "| Case | Passed | Reached | Turns | Code checks | Judge's problems |",
                   "|---|---|---|---|---|---|"]
            var names: [String] = []
            for r in rs where !names.contains(r.name) { names.append(r.name) }
            for n in names {
                let cs = rs.filter { $0.name == n }
                let problems = cs.flatMap(\.problems)
                let why = cs.compactMap { $0.judge.flatMap { $0.pass ? nil : $0.why } }
                let passed = cs.filter { $0.judge?.pass == true }.count
                let reached = cs.map(\.reach.rawValue).joined(separator: ", "), turns = cs.map { String($0.turns.count) }.joined(separator: ", ")
                md.append("| \(n) | \(passed)/\(cs.count) | \(reached) | \(turns) | \(problems.isEmpty ? "ok" : problems.joined(separator: "; ")) | \(why.joined(separator: " / ")) |")
            }
        }
        md += ["", "## Transcripts"]
        for (i, r) in all.enumerated() {
            let n = all[..<i].filter { $0.name == r.name && $0.pace == r.pace }.count + 1
            let verdict = r.isRule ? r.broke.map { "fail (\($0))" } ?? "pass"
                : r.judge.map { $0.pass ? "pass" : "fail (\($0.failed.joined(separator: ", ")))" } ?? "no verdict"
            md += ["", "### \(r.name), \(r.pace.label), run \(n): \(verdict) \u{00B7} \(r.reach.rawValue)", "",
                   "**Q:** \(r.passage.question)", "", "> \(r.cold)", ""]
            for (k, t) in r.turns.enumerated() {
                md += ["**\(t.move.rawValue)\(r.leaked.contains(k) ? ", states the idea" : ""):** \(t.told.isEmpty ? "" : t.told + " ")\(t.say)", ""]
                guard !t.reply.isEmpty else { continue }
                let mark = r.progress[k].map { $0 ? " *(closer)*" : " *(no closer)*" } ?? ""
                md += ["> \(t.reply)\(mark)", ""]
            }
            md.append("*\(r.outcome)*")
            if let j = r.judge, !j.pass { md += ["", "Judge: \(j.why)"] }
            for x in r.rejected { md += ["- rejected: \(x)"] }
        }
        try md.joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "disce-eval.md", atomically: true, encoding: .utf8)
    }
}
