import Foundation
import Testing
@testable import BookKit
@testable import Disce

/// Today's tutor against the plain socratic-tutor skill, on the same cards: the same passages, simulated learners,
/// model (the quick one, Sonnet) and Opus judge. The only thing that changes is the tutor. The plain tutor gets the
/// skill's own text as its rules, told that the session covers one idea and that the diagnostic, skill map and review
/// happen around it, and writes each message whole; nothing checks or shapes it.
///
///     TEST_RUNNER_DISCE_EVAL=1 TEST_RUNNER_DISCE_SKILL=/path/to/SKILL.md xcodebuild test -project Disce.xcodeproj \
///         -scheme Disce -destination 'platform=macOS' -only-testing:DisceTests/PlainTutorEval
///
/// Both arms are judged on the same transcript form, the tutor's words with no move labels, so the judge can't tell
/// which tutor it reads. Whether he reached the idea himself is read the same way for both too: the grader labels each
/// of his replies, and a tutor message that already states the idea makes what follows it the tutor's thinking.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DISCE_EVAL"] != nil
                              && ProcessInfo.processInfo.environment["DISCE_SKILL"] != nil))
struct PlainTutorEval {
    typealias Passage = TutorEval.Passage
    typealias Learner = TutorEval.Learner

    static let plainMeter = FigureEval.Meter()
    static let plain = Gateway(config: .bundle, transport: plainMeter)
    static let skill: String = {
        let raw = (try? String(contentsOfFile: ProcessInfo.processInfo.environment["DISCE_SKILL"]!, encoding: .utf8)) ?? ""
        // Without the front matter: the skill's rules, as an agent reads them.
        guard raw.hasPrefix("---"), let end = raw.range(of: "\n---", range: raw.index(raw.startIndex, offsetBy: 3)..<raw.endIndex) else { return raw }
        return String(raw[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    static let system = """
        \(skill)

        ---

        You are running inside a reading app, on one card of the teaching loop above. The learner is reading a book; \
        the passage below is the material for this card, and the session covers this one idea only. The app runs the \
        diagnostic, the skill map, spaced review and the final assessment around this exchange, so do not run them, \
        render a map, or ask whether he wants to be taught. He has just answered the question below without the book \
        in front of him. Continue as his tutor from there, following the teaching loop and the evaluation rules.
        Write your next message to him in "say". Set "done" to true only when this card should end: he has shown he \
        understands the idea, or you have explained it and re-tested it.
        """

    static let form = Gateway.Form(name: "tutor_message", description: "The tutor's next message.", schema: Data("""
        {"type": "object", "required": ["say", "done"], "additionalProperties": false,
         "properties": {"say": {"type": "string"}, "done": {"type": "boolean"}}}
        """.utf8))

    /// One exchange as both arms are judged and scored: his cold answer, then each tutor message and his reply.
    struct Talk {
        var name: String
        var arm: String
        var passage: Passage
        var cold = ""
        var turns: [(say: String, reply: String)] = []
        var outcome = ""
        var judge: TutorEval.Judged?
        var reach = ""
    }

    static func lines(_ t: Talk) -> [String] {
        var out = ["Tutor: \(t.passage.question)", "You: \(t.cold)"]
        for turn in t.turns where !turn.reply.isEmpty { out += ["Tutor: \(turn.say)", "You: \(turn.reply)"] }
        return out
    }

    /// His next reply: the script's next line, or Opus in character, from the talk so far.
    static func reply(_ l: Learner, _ script: inout [String], _ t: Talk, _ said: String) async -> String? {
        switch l {
        case .script: return script.isEmpty ? nil : script.removeFirst()
        case .profile(_, let who, let readIt):
            let p = t.passage
            let talk = t.cold.isEmpty ? [] : lines(t)
            let text = """
                \(readIt ? "The passage you read:\n\(p.text)\n\n" : "")\(talk.isEmpty ? "" : "So far:\n" + talk.joined(separator: "\n") + "\n\n")The tutor now says: \(said)
                """
            let system = """
                You play one learner answering a tutor, typing casually, in one or two short sentences, lower case is fine. \
                Stay in character. Never copy the passage word for word. \(who)
                """
            struct R: Decodable { let reply: String }
            guard let d = try? await TutorEval.measure.fill(TutorEval.replyForm, tier: .ahead, system: system, text: text) else { return nil }
            return (try? JSONDecoder().decode(R.self, from: d))?.reply
        }
    }

    /// The plain skill, one card: it talks until it says the card is done, he leaves, or eight messages.
    static func playPlain(_ name: String, _ p: Passage, _ l: Learner) async -> Talk {
        var t = Talk(name: name, arm: "plain skill", passage: p)
        var script = l.replies
        guard let cold = await reply(l, &script, t, p.question) else { t.outcome = "no answer"; return t }
        t.cold = cold
        for _ in 0..<TutorEval.mostTurns {
            var lines = ["PASSAGE:\n\(p.text)", "", "QUESTION he was asked: \(p.question)", "HIS ANSWER, without the book: \(t.cold)"]
            for turn in t.turns { lines += ["YOU: \(turn.say)", "HIM: \(turn.reply)"] }
            struct F: Decodable { let say: String; let done: Bool }
            guard let d = try? await plain.fill(form, tier: .live, system: system, text: lines.joined(separator: "\n")),
                  let f = try? JSONDecoder().decode(F.self, from: d) else { t.outcome = "tutor gave no reply"; return t }
            t.turns.append((f.say, ""))
            if f.done { t.outcome = "the tutor ended the card"; return t }
            guard let r = await reply(l, &script, t, f.say) else { t.outcome = "he left"; return t }
            t.turns[t.turns.count - 1].reply = r
        }
        t.outcome = "stopped at \(TutorEval.mostTurns) messages"
        return t
    }

    /// Today's tutor, played as its own eval plays it, then put in the same form.
    static func playToday(_ name: String, _ p: Passage, _ l: Learner, run: Int) async -> Talk {
        let r = await TutorEval.play(name, p, l, rightCold: run)
        var t = Talk(name: name, arm: "today's tutor", passage: p, cold: r.cold, outcome: r.brokeOff ? "broke off: \(r.outcome)" : r.outcome)
        t.turns = r.turns.map { (($0.told.isEmpty ? "" : $0.told + " ") + $0.say, $0.reply) }
        return t
    }

    /// The judge reads both arms the same way: no move labels, no app-specific ending.
    static func judge(_ t: Talk) async -> TutorEval.Judged? {
        var lines = ["PASSAGE:\n\(t.passage.text)", "", "QUESTION: \(t.passage.question)", "LEARNER: \(t.cold)"]
        for turn in t.turns {
            lines.append("TUTOR: \(turn.say)")
            if !turn.reply.isEmpty { lines.append("LEARNER: \(turn.reply)") }
        }
        guard let d = try? await TutorEval.measure.fill(TutorEval.judgeForm, tier: .ahead, system: TutorEval.rubric,
                                                        text: lines.joined(separator: "\n")) else { return nil }
        return try? JSONDecoder().decode(TutorEval.Judged.self, from: d)
    }

    /// Where he got to, read the same way for both arms: cold, in his own words, led (a tutor message before it
    /// already stated the idea), or not reached.
    static func reach(_ t: Talk) async -> String {
        let p = t.passage
        func has(_ words: String, earlier: String = "") async -> Bool {
            guard case .model(let v, _, _) = await TutorEval.measure.label(words, earlier: earlier, concept: p.concept, passage: p.text,
                                                                          question: p.question) else { return false }
            return v.showed != .missing
        }
        if await has(t.cold) { return "cold" }
        var told = false, said = t.cold
        for turn in t.turns {
            if !told, await has(turn.say) { told = true }
            guard !turn.reply.isEmpty else { continue }
            if await has(turn.reply, earlier: said) { return told ? "led" : "own" }
            said += "\n" + turn.reply
        }
        return told ? "told, not reached" : "not reached"
    }

    @Test func `plain skill against today's tutor`() async throws {
        // The app is sandboxed: a skill path outside its container reads as nothing, which would test no skill at all.
        try #require(Self.skill.contains("Teaching loop"), "DISCE_SKILL must be a file inside the app's container")
        var cases: [(String, Passage, Learner)] = [
            ("has it early: writing things down", TutorEval.paper, TutorEval.early),
            ("asks back: balancing", TutorEval.balancing, TutorEval.asksBack),
            ("steady: delays", TutorEval.delays, TutorEval.steady),
        ]
        for p in TutorEval.passages {
            for l in TutorEval.profiles {
                guard case .profile(let name, _, _) = l else { continue }
                cases.append(("\(name): \(p.concept)", p, l))
            }
        }
        let repeats = TutorEval.repeats
        // DISCE_ARMS=today reruns only today's tutor, when the plain skill's runs are already in hand.
        let todayOnly = ProcessInfo.processInfo.environment["DISCE_ARMS"] == "today"
        let jobs = cases.flatMap { c in (0..<repeats).flatMap { n in (todayOnly ? [] : [(c, n, true)]) + [(c, n, false)] } }
        var talks = [Talk?](repeating: nil, count: jobs.count)
        await withTaskGroup(of: (Int, Talk).self) { group in
            func add(_ i: Int) {
                let ((name, p, l), n, isPlain) = jobs[i]
                group.addTask {
                    var t = isPlain ? await Self.playPlain(name, p, l) : await Self.playToday(name, p, l, run: n)
                    if !t.cold.isEmpty {
                        t.judge = await Self.judge(t)
                        t.reach = await Self.reach(t)
                    }
                    return (i, t)
                }
            }
            var next = 0
            while next < min(TutorEval.width, jobs.count) { add(next); next += 1 }
            while let (i, t) = await group.next() {
                talks[i] = t
                if next < jobs.count { add(next); next += 1 }
            }
        }
        try Self.write(talks.compactMap { $0 })
    }

    static func cost(_ m: FigureEval.Meter, input: Double, output: Double) -> Double {
        m.calls.reduce(0) { $0 + Double($1.input) * input / 1e6 + Double($1.output) * output / 1e6 }
    }

    static func write(_ all: [Talk]) throws {
        let arms = ["today's tutor", "plain skill"]
        var md = ["# Today's tutor against the plain socratic-tutor skill", "",
                  "\(TutorEval.repeats) runs of each case for each tutor. Tutor: \(ModelConfig.bundle.quick). Learner, judge and grader: the provider's own pair.",
                  String(format: "Spent about $%.2f on the tutors and $%.2f on learners, judge and grader.",
                         cost(TutorEval.tutorMeter, input: 2, output: 10) + cost(plainMeter, input: 2, output: 10),
                         cost(TutorEval.measureMeter, input: 4, output: 20)), "",
                  "| Tutor | Judge passed | Cold | Reached it himself | Led to it | Not reached | Messages per tutored run |", "|---|---|---|---|---|---|---|"]
        for arm in arms {
            let ts = all.filter { $0.arm == arm }, judged = ts.filter { $0.judge != nil }
            let tutored = ts.filter { $0.reach != "cold" }
            func n(_ r: String) -> String { "\(ts.filter { $0.reach == r }.count)" }
            let per = tutored.isEmpty ? "-" : String(format: "%.1f", Double(tutored.map(\.turns.count).reduce(0, +)) / Double(tutored.count))
            md.append("| \(arm) | \(judged.filter { $0.judge!.pass }.count)/\(ts.count) | \(n("cold")) | \(n("own")) | \(n("led")) | \(ts.filter { $0.reach.hasSuffix("not reached") }.count) | \(per) |")
        }
        md += ["", "Runs failing each of the judge's points:", "", "| Tutor | " + TutorEval.points.joined(separator: " | ") + " |",
               "|---|" + TutorEval.points.map { _ in "---|" }.joined()]
        for arm in arms {
            let ts = all.filter { $0.arm == arm }
            md.append("| \(arm) | " + TutorEval.points.map { pt in String(ts.filter { $0.judge?.failed.contains(pt) == true }.count) }.joined(separator: " | ") + " |")
        }
        md += ["", "## By case", "", "| Case | Today's tutor | Plain skill |", "|---|---|---|"]
        for name in Array(NSOrderedSet(array: all.map(\.name))) as! [String] {
            func cell(_ arm: String) -> String {
                let ts = all.filter { $0.name == name && $0.arm == arm }
                return "\(ts.filter { $0.judge?.pass == true }.count)/\(ts.count) (\(ts.map(\.reach).joined(separator: ", ")))"
            }
            md.append("| \(name) | \(cell(arms[0])) | \(cell(arms[1])) |")
        }
        md += ["", "## Transcripts"]
        for t in all {
            md += ["", "### \(t.arm): \(t.name)", "", "**Q:** \(t.passage.question)", "", "**He:** \(t.cold)"]
            for turn in t.turns {
                md += ["", "**Tutor:** \(turn.say)"]
                if !turn.reply.isEmpty { md += ["", "**He:** \(turn.reply)"] }
            }
            let verdict = t.judge.map { $0.pass ? "pass" : "fail (\($0.failed.joined(separator: ", "))): \($0.why)" } ?? "no verdict"
            md += ["", "_\(t.outcome). Reached: \(t.reach). Judge: \(verdict)_"]
        }
        try md.joined(separator: "\n").write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "disce-plain-eval.md"),
                                             atomically: true, encoding: .utf8)
    }
}
