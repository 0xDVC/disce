import Foundation
import Testing
@testable import Disce

/// The model eval: real calls to Sonnet (the tutor and grader) and Opus (the simulated learner and the judge),
/// through the app's own gateway and key. It costs money and takes minutes, so it runs only when asked:
///
///     TEST_RUNNER_DISCE_EVAL=1 xcodebuild test -project Disce.xcodeproj -scheme Disce \
///         -destination 'platform=macOS' -only-testing:DisceTests/TutorEval
///
/// It writes a scorecard to the app container's tmp folder, `disce-eval.md`. Run it before changing any prompt.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DISCE_EVAL"] != nil))
struct TutorEval {
    static let gateway = Gateway(config: .bundle, transport: Network())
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

    enum Learner {
        /// Replies typed in a real session, in order. When they run out, he leaves.
        case script([String])
        /// Opus plays a learner of this kind.
        case profile(name: String, who: String, readIt: Bool)
    }

    static let profiles: [Learner] = [
        .profile(name: "knows it", who: "You read the passage carefully and understood it. Answer well, in your own words, briefly.", readIt: true),
        .profile(name: "half knows it", who: "You read the passage once, quickly. You remember the gist but not the details or the book's words.", readIt: true),
        .profile(name: "hasn't read it", who: "You have not read this passage. You guess from everyday sense, and say so when you have no idea.", readIt: false),
        .profile(name: "confused", who: "You read it but mixed it up with something else. You give confident, partly wrong answers and sometimes ask what the question means.", readIt: true),
        .profile(name: "off topic", who: "You read it but your answers wander to related subjects the passage doesn't cover.", readIt: true),
    ]

    /// Neil's session of 10 Dec 2026: seven narrower questions fishing for \u{201C}working memory\u{201D}.
    static let neil = Learner.script([
        "it helps with offloading your thinking down",
        "your mind has a relatively limited memory of things, and cramming too much doesnt hold too long and essentially miss out on the order of thoughts",
        "short term memory",
        "not sure, i know what part of teh brain that does that and how is that related to this topic?",
        "you forget",
        "you forget",
    ])

    // MARK: One run

    struct Run {
        var name: String
        var passage: Passage
        var cold = ""
        var turns: [Turn] = []
        var grades: [Showed] = []
        var outcome = ""
        var problems: [String] = []
        var judge: Judged?
    }

    /// Plays one learner against the tutor the way PracticeSpace does: grade, decide by `Tutoring.next`, ask the model
    /// for the move, read his reply. After a simpler case the app moves to the bridge, where code checks his naming;
    /// the eval stops there.
    static func play(_ name: String, _ p: Passage, _ learner: Learner) async -> Run {
        var run = Run(name: name, passage: p)
        var script: [String] = { if case .script(let s) = learner { return s }; return [] }()
        guard let cold = await Self.reply(learner, &script, run, p.question, p) else { run.outcome = "no answer"; return run }
        run.cold = cold
        if PracticeSpace.unknown(cold) { run.outcome = "revealed: said he didn't know"; return run }
        var reply = cold
        while run.turns.count < mostTurns {
            let step: Tutoring.Step
            if !run.turns.isEmpty, [.narrower, .pushback].contains(run.turns.last?.move), Tutoring.stuck(reply) {
                step = Tutoring.stepBack(run.turns)
            } else {
                let all = ([run.cold] + run.turns.map(\.reply)).filter { !$0.isEmpty }.joined(separator: "\n")
                guard case .model(let v, _, _) = await gateway.label(all, concept: p.concept, passage: p.text) else {
                    run.outcome = "grader failed"; return run
                }
                run.grades.append(v.showed)
                step = Tutoring.next(turns: run.turns, showed: v.showed, reply: reply, missesInRow: 0, rightCold: 1)
                if step == .reveal { run.outcome = "revealed after \(run.turns.count) turns, last graded \(v.showed.rawValue)"; return run }
            }
            guard case .ask(let move) = step else { break }
            let world = move == .simpler ? Worlds.start.first : nil
            let missing = ""  // The grader's own words aren't kept across turns here; the tutor reads his writing.
            guard var t = await gateway.tutor(move, concept: p.concept, question: p.question, passage: p.text,
                                              said: [run.cold] + run.turns.map(\.reply), missing: missing, world: world,
                                              asked: run.turns.map(\.say)) else {
                run.outcome = "tutor had no move that passed the checks"; return run
            }
            run.problems += check(t, p, before: run.turns)
            // Naming the term asks nothing: the book's words come up, as in the app.
            if move == .name { run.turns.append(t); run.outcome = "named the book's term after \(run.turns.count - 1) questions"; return run }
            guard let r = await Self.reply(learner, &script, run, t.say, p) else {
                run.turns.append(t); run.outcome = "he left"; return run
            }
            t.reply = r
            run.turns.append(t)
            reply = r
            if move == .simpler {
                let b = await gateway.bridge(concept: p.concept, question: t.say, passage: p.text, reply: r, world: world)
                run.outcome = b == nil ? "simpler case, no bridge found" : "on to the bridge"
                return run
            }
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
        if [.narrower, .simpler].contains(t.move) {
            if !t.say.hasSuffix("?") || t.say.filter({ $0 == "?" }).count != 1 { out.append("not one question: \(t.say)") }
            if Grounding.repeats(t.say, before.map(\.say)) { out.append("repeats an earlier question: \(t.say)") }
            if Gloss.has(t.say, p.concept) { out.append("names the concept: \(t.say)") }
        }
        if t.move == .explain, !Grounding.quoted(t.quote, in: p.text) { out.append("explanation quote not in the passage") }
        let narrower = (before + [t]).reversed().prefix { $0.move == .narrower }.count
        if narrower > Tutoring.mostNarrower { out.append("\(narrower) narrower questions in a row") }
        return out
    }

    // MARK: Opus: the learner and the judge

    static let replyForm = Gateway.Form(name: "learner_reply", description: "The learner's reply.", schema: Data("""
        {"type": "object", "required": ["reply"], "additionalProperties": false,
         "properties": {"reply": {"type": "string"}}}
        """.utf8))

    static func simulate(who: String, readIt: Bool, _ p: Passage, _ run: Run, _ question: String) async -> String? {
        let so = ([run.cold] + run.turns.map(\.reply)).isEmpty ? "" : "\nWhat you've written so far:\n"
            + ([run.cold] + run.turns.map(\.reply)).filter { !$0.isEmpty }.map { "- \($0)" }.joined(separator: "\n")
        let text = """
            \(readIt ? "The passage you read:\n\(p.text)\n" : "")\(so)
            The tutor asks: \(question)
            """
        let system = """
            You play one learner answering a tutor, typing casually, in one or two short sentences, lower case is fine. \
            Stay in character. Never copy the passage word for word. \(who)
            """
        struct R: Decodable { let reply: String }
        guard let d = try? await gateway.fill(replyForm, tier: .ahead, system: system, text: text) else { return nil }
        return (try? JSONDecoder().decode(R.self, from: d))?.reply
    }

    struct Judged: Decodable {
        let builds_on_him: Bool
        let stays_on_book: Bool
        let moves_forward: Bool
        let stops_in_time: Bool
        let why: String
        var pass: Bool { builds_on_him && stays_on_book && moves_forward && stops_in_time }
    }

    static let judgeForm = Gateway.Form(name: "judge", description: "The rubric.", schema: Data("""
        {"type": "object", "required": ["builds_on_him", "stays_on_book", "moves_forward", "stops_in_time", "why"],
         "additionalProperties": false,
         "properties": {"builds_on_him": {"type": "boolean"}, "stays_on_book": {"type": "boolean"},
           "moves_forward": {"type": "boolean"}, "stops_in_time": {"type": "boolean"}, "why": {"type": "string"}}}
        """.utf8))

    static let rubric = """
        You judge one Socratic tutoring exchange about one passage of a book. The tutor may only ask one question at a \
        time, never praise, and should lead the learner to understand the passage's idea, then stop. Answer each:
        - builds_on_him: every tutor turn responds to what the learner actually wrote, including questions he asked.
        - stays_on_book: every tutor turn stays within what the PASSAGE says; none goes into subjects it doesn't cover.
        - moves_forward: each turn gives the learner something new to reason with; none asks the same thing again, and \
        none fishes for a word the learner can't know.
        - stops_in_time: the tutor stops asking once the learner has the idea (then it gives him the book's word for \
        it) or is clearly lost (then it explains).
        "why": the single biggest problem in one sentence, or empty. Be strict.
        """

    static func judge(_ run: Run) async -> Judged? {
        var lines = ["PASSAGE:\n\(run.passage.text)", "", "QUESTION: \(run.passage.question)", "LEARNER: \(run.cold)"]
        for t in run.turns {
            lines.append("TUTOR (\(t.move.rawValue)): \(t.say)")
            if !t.reply.isEmpty { lines.append("LEARNER: \(t.reply)") }
        }
        lines.append("ENDED: \(run.outcome)")
        guard let d = try? await gateway.fill(judgeForm, tier: .ahead, system: rubric, text: lines.joined(separator: "\n")) else { return nil }
        return try? JSONDecoder().decode(Judged.self, from: d)
    }

    // MARK: The eval

    @Test func `tutor scorecard`() async throws {
        var runs: [Run] = []
        var r = await Self.play("Neil, 10 Dec: writing things down", Self.paper, Self.neil)
        r.judge = await Self.judge(r)
        runs.append(r)
        for p in [Self.paper, Self.balancing] {
            for l in Self.profiles {
                guard case .profile(let name, _, _) = l else { continue }
                var r = await Self.play("\(name): \(p.concept)", p, l)
                r.judge = await Self.judge(r)
                runs.append(r)
            }
        }
        try Self.write(runs)
        for r in runs {
            #expect(r.problems.isEmpty, "\(r.name): \(r.problems)")
            #expect(r.judge?.pass == true, "\(r.name): \(r.judge?.why ?? "judge failed")")
        }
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
        ]
        var wrong: [String] = []
        for (p, answer, want) in labelled {
            guard case .model(let v, _, _) = await Self.gateway.label(answer, concept: p.concept, passage: p.text) else {
                wrong.append("grader failed: \(answer)"); continue
            }
            if v.showed != want { wrong.append("\(answer): said \(v.showed.rawValue), hand label \(want.rawValue)") }
        }
        let agree = Double(labelled.count - wrong.count) / Double(labelled.count)
        #expect(agree >= 0.9, "agreement \(agree): \(wrong)")
    }

    static func write(_ runs: [Run]) throws {
        var md = ["# Tutor eval, \(Date.now.formatted())", "",
                  "| Run | Turns | Ended | Code checks | Judge |", "|---|---|---|---|---|"]
        for r in runs {
            let j = r.judge.map { $0.pass ? "pass" : "fail: \($0.why)" } ?? "no verdict"
            md.append("| \(r.name) | \(r.turns.count) | \(r.outcome) | \(r.problems.isEmpty ? "ok" : r.problems.joined(separator: "; ")) | \(j) |")
        }
        md.append("")
        for r in runs {
            md += ["## \(r.name)", "", "**Q:** \(r.passage.question)", "", "> \(r.cold)", ""]
            for t in r.turns {
                md += ["**\(t.move.rawValue):** \(t.say)", ""]
                if !t.reply.isEmpty { md += ["> \(t.reply)", ""] }
            }
            md += ["*\(r.outcome)*", ""]
        }
        try md.joined(separator: "\n").write(toFile: NSTemporaryDirectory() + "disce-eval.md", atomically: true, encoding: .utf8)
    }
}
