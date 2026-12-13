import AppKit
import Foundation
import PDFKit
import Testing
import WebKit
@testable import Disce

/// The Show Me eval: Disce's own figure writer on sections of real books and papers, with Opus judging each section's
/// call and each figure from its words and two pictures of it. Each figure is a long request to Opus, so a full run
/// costs real money and takes half an hour or more; it runs only when given a list of books:
///
///     TEST_RUNNER_DISCE_FIGURE_EVAL=/path/books.json xcodebuild test -project Disce.xcodeproj -scheme Disce \
///         -destination 'platform=macOS' -only-testing:DisceTests/FigureEval
///
/// The list is `[{"name": "Raft", "file": "/path/raft.pdf", "find": ["leader election"], "sample": 4, "write": 2}]`.
/// `find` takes the sections whose title or text holds each phrase; without it, `sample` sections (4) are spread
/// through the book. At most `write` figures (2) are written per book, at level `TEST_RUNNER_DISCE_FIGURE_LEVEL` (1).
/// Each figure that passes is judged as written, then the look-back runs on it, and what the look-back changed is
/// played and judged again, so its effect shows on the same figures. It writes `scorecard.md`, `sections.json`,
/// `figures.json` and each figure's pictures to the app container's tmp folder, `disce-figure-eval/`. Run it before
/// and after changing the figure skill or its prompts.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DISCE_FIGURE_EVAL"] != nil))
struct FigureEval {
    nonisolated struct Source: Decodable, Sendable {
        let name: String
        let file: String
        let find: [String]?
        let sample: Int?
        let write: Int?
    }

    /// One section the planner read, and what the judge made of its call.
    nonisolated struct Section: Codable, Sendable {
        let book: String
        let section: String
        var picks: [String] = []
        var seconds = 0
        var call = "error"
        var should = ""
        var why = ""
        /// Whether each pick's mark sits where the section has just finished explaining it; nil without a pick.
        var placed: Verdict?
    }

    nonisolated struct Verdict: Codable, Sendable {
        let pass: Bool
        let why: String
    }

    nonisolated struct Judged: Codable, Sendable {
        let faithful, answerable, predicts, plain, agrees, readable, core: Verdict
        let ship: Bool
        let notes: String
        static var criteria: [(String, KeyPath<Judged, Verdict>)] { [
            ("faithful", \.faithful), ("answerable", \.answerable), ("predicts", \.predicts), ("plain", \.plain),
            ("agrees", \.agrees), ("readable", \.readable), ("core", \.core),
        ] }
    }

    /// The figure's own words, read from its script.
    nonisolated struct Words: Codable, Sendable {
        let prompt: String
        let choices: [String]
        let right: Int
        let hint: [String?]
        let why: [String]
        let lesson: String
        let slider: String?
    }

    /// What a reader saw, played the way the pane plays it.
    nonisolated struct Played: Codable, Sendable {
        var ask = "", hint = "", done = "", verdict = ""
        var run: [String] = []
        var pictures: [String] = []
    }

    nonisolated struct Figure: Codable, Sendable {
        let book: String
        let section: String
        let mechanism: String
        let shape: String
        var title = ""
        var problems: [String] = []
        var requests = 0
        var seconds = 0
        var input = 0
        var output = 0
        var quote = ""
        var script = ""
        var words: Words?
        var played: Played?
        var judged: Judged?
        /// The look-back on the same figure: what it found, its cost, and when it changed the script, the new script
        /// played and judged again.
        var found: [String] = []
        var lookSeconds = 0
        var lookInput = 0
        var lookOutput = 0
        var looked = ""
        var lookedPlayed: Played?
        var lookedJudged: Judged?
        var passed: Bool { !script.isEmpty }
        /// The verdict on the figure a reader gets: the looked-back one when the look-back changed it.
        var final: Judged? { lookedJudged ?? judged }
    }

    /// Every request a gateway sends, with its tokens, so each call's cost is known.
    nonisolated final class Meter: Transport, @unchecked Sendable {
        struct Call { let input: Int, output: Int }
        private let lock = NSLock()
        private var log: [Call] = []
        private let network = Network()

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (data, response) = try await network.send(request)
            let usage = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["usage"] as? [String: Any]
            // Anthropic splits the input by cache; OpenRouter gives one count, under OpenAI's names.
            let input = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "prompt_tokens"].compactMap { usage?[$0] as? Int }.reduce(0, +)
            let output = (usage?["output_tokens"] ?? usage?["completion_tokens"]) as? Int ?? 0
            lock.withLock { log.append(Call(input: input, output: output)) }
            return (data, response)
        }

        var calls: [Call] { lock.withLock { log } }
    }

    static let out = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "disce-figure-eval")
    static let level = Int(ProcessInfo.processInfo.environment["DISCE_FIGURE_LEVEL"] ?? "") ?? 1
    static let judgeMeter = Meter()
    /// The judge is always the provider's Opus, so a figure written with another model in Settings isn't judged by
    /// the model that wrote it.
    static let judge = Gateway(config: { var c = ModelConfig.bundle; c.careful = c.provider.models.careful; return c }(), transport: judgeMeter)
    /// Books run at once; within a book, sections and figures go one at a time, as the app writes them.
    static let width = 4

    // MARK: The books

    static func chunks(_ s: Source) async throws -> [Chunk] {
        let url = URL(fileURLWithPath: s.file), name = s.name
        let all = try await Task.detached { () throws -> [Chunk] in
            if url.pathExtension.lowercased() == "pdf" {
                return PDFDocument(url: url).map { Chunk.cut(pdfPassages($0, title: name)) } ?? []
            }
            return Chunk.cut(try EPUBBook(data: Data(contentsOf: url)).passages())
        }.value
        if let find = s.find {
            return find.compactMap { f in all.first { $0.section.localizedCaseInsensitiveContains(f) || $0.text.localizedCaseInsensitiveContains(f) } }
        }
        // Spread through the body, past the front matter and short of the back.
        let n = s.sample ?? 4, lo = all.count / 10, hi = all.count - all.count / 10
        guard hi - lo > n else { return Array(all.prefix(n)) }
        return (0..<n).map { all[lo + (2 * $0 + 1) * (hi - lo) / (2 * n)] }
    }

    static func run(_ s: Source) async -> ([Section], [Figure]) {
        let meter = Meter()
        let writer = FigureWriter(gateway: Gateway(config: .bundle, transport: meter), folder: out.appending(path: "saved"))
        guard let chunks = try? await Self.chunks(s), !chunks.isEmpty else {
            return ([Section(book: s.name, section: "(the book didn't open)")], [])
        }
        var sections: [Section] = [], figures: [Figure] = [], left = s.write ?? 2
        for chunk in chunks {
            var sec = Section(book: s.name, section: chunk.section)
            let start = Date()
            guard let picks = try? await writer.plan(chunk).picks else { sections.append(sec); continue }
            sec.seconds = Int(Date().timeIntervalSince(start))
            sec.picks = picks.map { "\($0.mechanism) (\($0.shape))" }
            await Self.judgeCall(&sec, picks, chunk)
            sections.append(sec)
            for pick in picks where left > 0 {
                left -= 1
                var fig = Figure(book: s.name, section: chunk.section, mechanism: pick.mechanism, shape: pick.shape)
                let before = meter.calls.count, start = Date()
                let result = try? await writer.write(pick, in: chunk, level: level)
                let calls = meter.calls.dropFirst(before)
                fig.seconds = Int(Date().timeIntervalSince(start))
                fig.requests = calls.count
                fig.input = calls.map(\.input).reduce(0, +)
                fig.output = calls.map(\.output).reduce(0, +)
                if let result {
                    fig.problems = result.1
                    if let show = result.0 {
                        fig.title = show.title
                        fig.quote = show.quote
                        fig.script = show.script
                        let name = "\(s.name)-\(figures.count + 1)"
                        let player = Player()
                        fig.words = await player.words(show)
                        fig.played = await player.play(show, right: fig.words?.right ?? 0, name: name)
                        player.close()
                        fig.judged = await Self.judgeFigure(fig, fig.words, fig.played, chunk)
                        await Self.lookBack(&fig, show, pick, chunk, writer, meter, name)
                    }
                } else {
                    fig.problems = ["The request failed."]
                }
                figures.append(fig)
            }
        }
        return (sections, figures)
    }

    /// The look-back on a figure already judged, and the judge again on what it changed.
    static func lookBack(_ fig: inout Figure, _ show: ShowMe, _ pick: FigureWriter.Pick, _ chunk: Chunk, _ writer: FigureWriter, _ meter: Meter, _ name: String) async {
        let before = meter.calls.count, start = Date()
        let (looked, found) = await writer.lookBack(show, pick, in: chunk, level: level)
        let calls = meter.calls.dropFirst(before)
        fig.lookSeconds = Int(Date().timeIntervalSince(start))
        fig.lookInput = calls.map(\.input).reduce(0, +)
        fig.lookOutput = calls.map(\.output).reduce(0, +)
        fig.found = found
        guard looked.script != show.script else { return }
        fig.looked = looked.script
        let player = Player()
        let words = await player.words(looked)
        fig.lookedPlayed = await player.play(looked, right: words?.right ?? 0, name: name + "-looked")
        player.close()
        fig.lookedJudged = await judgeFigure(fig, words, fig.lookedPlayed, chunk)
    }

    // MARK: Playing a figure

    /// The pane's page in a window of the pane's width, played as a reader plays it: a wrong answer and its hint,
    /// the right answer, then every step or the whole run, keeping the captions and taking a picture at the question
    /// and at the end.
    final class Player: NSObject, WKNavigationDelegate {
        final class Sink: NSObject, WKScriptMessageHandler {
            func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {}
        }

        let web: WKWebView
        let window: NSWindow
        private var loaded: CheckedContinuation<Void, Never>?

        override init() {
            let config = WKWebViewConfiguration()
            config.userContentController.add(Sink(), name: "showMe")
            web = WKWebView(frame: CGRect(x: 0, y: 0, width: 440, height: 1000), configuration: config)
            window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 440, height: 1000), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            super.init()
            web.navigationDelegate = self
            window.contentView = web
            window.orderFrontRegardless()
        }

        func close() { window.close() }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded?.resume(); loaded = nil }

        func js(_ s: String) async -> Any? { try? await web.evaluateJavaScript(s) }
        func text(_ sel: String) async -> String { await js("(document.querySelector('\(sel)')?.innerText ?? '').trim()") as? String ?? "" }
        func has(_ sel: String) async -> Bool { await js("!!document.querySelector('\(sel)')") as? Bool ?? false }
        func click(_ sel: String) async { _ = await js("document.querySelector('\(sel)')?.click(); 1") }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

        func load(_ s: ShowMe) async {
            await withCheckedContinuation { c in
                loaded = c
                web.loadHTMLString(FigureKit.page(s, theme: "paper"), baseURL: nil)
            }
            await wait(900)
        }

        func words(_ s: ShowMe) async -> Words? {
            await load(s)
            let json = await js("""
                (() => { const f = (new Function('P', \(FigureKit.js(s.script))))(DisceParts)
                  return JSON.stringify({ prompt: f.prompt, choices: f.choices, right: f.right, hint: f.hint, why: f.why,
                    lesson: f.lesson, slider: f.try ? `${f.try.label}, ${f.try.min} to ${f.try.max}` : null }) })()
                """) as? String
            return json.flatMap { try? JSONDecoder().decode(Words.self, from: Data($0.utf8)) }
        }

        func play(_ s: ShowMe, right: Int, name: String) async -> Played {
            var p = Played()
            await load(s)
            p.ask = await text(".fig-caption")
            if let png = await picture(name + "-ask") { p.pictures.append(png) }
            await click(".fig-choice[data-i=\"\(right == 0 ? 1 : 0)\"]")
            await click("[data-act=check]")
            await wait(600)
            p.hint = await text(".fig-why")
            await click(".fig-choice[data-i=\"\(right)\"]")
            await click("[data-act=check]")
            // The run's first caption crossfades in over the question's. Reading before it lands, and going on to the
            // next step, lost every stepped figure's first step (run of 12 Dec: 9 of 9).
            await wait(500)
            // Up to a minute: every step, or the whole run with its holds.
            for _ in 0..<240 {
                if await has("[data-act=continue]") { break }
                // The question's caption stays up a moment after Check, until the run's first one fades in.
                let c = await text(".fig-caption")
                if !c.isEmpty, c != p.run.last, !(p.run.isEmpty && c == p.ask) { p.run.append(c) }
                if await has("[data-act=next]") { await click("[data-act=next]"); await wait(1000) } else { await wait(250) }
            }
            await wait(800)
            p.done = await text(".fig-caption")
            p.verdict = await text(".fig-why")
            if let png = await picture(name + "-done") { p.pictures.append(png) }
            return p
        }

        /// The whole page as a PNG in the eval's folder; returns its file name.
        func picture(_ name: String) async -> String? {
            let h = (await js("document.documentElement.scrollHeight") as? Double) ?? 1000
            window.setContentSize(CGSize(width: 440, height: h))
            await wait(300)
            let png: Data? = await withCheckedContinuation { c in
                web.takeSnapshot(with: nil) { image, _ in
                    let rep = image?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
                    c.resume(returning: rep?.representation(using: .png, properties: [:]))
                }
            }
            let file = name.replacing(/[^A-Za-z0-9-]+/, with: "-") + ".png"
            guard let png, (try? png.write(to: FigureEval.out.appending(path: file))) != nil else { return nil }
            return file
        }
    }

    // MARK: The judge

    static func verdictSchema(_ about: String) -> String {
        #"{"type": "object", "required": ["pass", "why"], "additionalProperties": false, "description": "\#(about)", "properties": {"pass": {"type": "boolean"}, "why": {"type": "string", "description": "One short sentence."}}}"#
    }

    static let callForm = Gateway.Form(name: "call", description: "Whether the planner's call is right.", schema: Data("""
        {"type": "object", "required": ["call", "should", "why", "placed"], "additionalProperties": false,
         "properties": {"call": {"type": "string", "enum": ["right", "wrong"]},
           "should": {"type": "string", "description": "When the call is wrong: the mechanism the section is built around in at most eight words, or none."},
           "why": {"type": "string", "description": "One short sentence."},
           "placed": \(verdictSchema("Each pick's mark sits where the section has just finished explaining what its figure shows; pass when nothing was picked."))}}
        """.utf8))

    static let figureForm = Gateway.Form(name: "review", description: "The review of one figure.", schema: Data("""
        {"type": "object", "required": ["faithful", "answerable", "predicts", "plain", "agrees", "readable", "core", "ship", "notes"],
         "additionalProperties": false, "properties": {
           "faithful": \(verdictSchema("The drawing and run behave as the section says.")),
           "answerable": \(verdictSchema("The question picture and caption give everything the question needs.")),
           "predicts": \(verdictSchema("The question asks what happens, not for a sum or a term.")),
           "plain": \(verdictSchema("The words suit the level.")),
           "agrees": \(verdictSchema("Every number and state a caption names matches the picture.")),
           "readable": \(verdictSchema("Nothing overlaps, runs off or is too small.")),
           "core": \(verdictSchema("It shows the idea the section is built around, usable outside the book.")),
           "ship": {"type": "boolean"},
           "notes": {"type": "string", "description": "The one change that would most improve it, in one sentence."}}}
        """.utf8))

    static let callRubric = """
        You check one call by the planner in Disce, a reading app. For each section of a book a learner reads, the \
        planner decides which mechanism, if any, gets a Show Me figure: a small working model the learner predicts, \
        runs and changes. This is the planner's brief:

        \(FigureKit.planRules)

        The call is right when it picked the mechanism the section is built around, or picked nothing for a section \
        with nothing to run. It is wrong when it picked a side example, a definition, a list, history, an argument or \
        a mechanism the section only mentions; when it picked nothing where the section is built around something \
        that runs; or when it picked two where only one carries the section. A section cut from a PDF page may begin \
        or end mid-section; judge what the text holds.

        Each pick's coral mark sits in the text after one sentence, given with the pick; the learner meets it there \
        and opens the figure. It is placed right when a reader who stops at the mark has just read everything the \
        figure shows, and has not gone on past it into another subject. It is placed wrong when it comes before the \
        explanation ends, so the figure asks about what the reader hasn't reached and looks like it is about what \
        came before; or when it comes well after, past unrelated text.
        """

    static let figureRubric = """
        You review one Show Me figure that Disce, a reading app, wrote with a model for a section of a book. It opens \
        in a pane beside the page: a working model of the section's mechanism, one question the learner answers before \
        it runs (with a hint and one more try after a wrong answer), then the run or the steps, the reason their answer \
        was right or wrong, and a slider to change one value. You get the section's text, the learner's level (0 new \
        to these ideas, 1 has them in their own words, 2 uses the book's terms), the figure's words, the captions in \
        the order the run showed them, and two pictures of the panel: at the question, and at the end. Pass a \
        criterion only when a careful teacher would put the figure in front of a student as it is:

        - faithful: the parts, how they connect and what they do match what the section says, with nothing it contradicts.
        - answerable: the question picture and its caption, with the one change the question itself states ("Now it holds eight"), give a reader of the section everything the question needs; no value or earlier state it refers to is missing or unstated.
        - predicts: the question asks what happens, where, which comes first, or who can learn what; not a calculation, a definition or a term to recall.
        - plain: the words suit the level: everyday words, the book's terms only where they help, and no formula, symbol, percentile or rate of growth outside a value on a part.
        - agrees: every number and state a caption names matches what the pictures show at that moment.
        - readable: in the pictures nothing overlaps, runs off the panel or is too small to read, and the drawing reads as the thing it shows.
        - core: the figure is about the idea the section is built around, and seeing it work would help the reader use the idea outside the book.
        - ship: you would show it to a student as it is.
        """

    static func judgeCall(_ sec: inout Section, _ picks: [FigureWriter.Pick], _ chunk: Chunk) async {
        let picked = picks.isEmpty ? "nothing" : picks.map {
            "\($0.mechanism) (\($0.shape)), its mark after \u{201C}\($0.after?.text ?? $0.opens)\u{201D}"
        }.joined(separator: "; ")
        let text = "Section: \(chunk.section)\n\nThe planner picked: \(picked)\n\nThe section:\n\n\(chunk.text)"
        struct Call: Decodable { let call, should, why: String; let placed: Verdict }
        guard let d = try? await judge.fill(callForm, tier: .ahead, system: callRubric, text: text),
              let c = try? JSONDecoder().decode(Call.self, from: d) else { return }
        (sec.call, sec.should, sec.why) = (c.call, c.should, c.why)
        if !picks.isEmpty { sec.placed = c.placed }
    }

    static func judgeFigure(_ fig: Figure, _ words: Words?, _ played: Played?, _ chunk: Chunk) async -> Judged? {
        guard let w = words, let p = played else { return nil }
        let letters = ["A", "B", "C", "D"]
        let choices = w.choices.enumerated().map { "\(letters[$0])) \($1)\($0 == w.right ? " (right)" : "")" }
        let hints = w.hint.enumerated().compactMap { i, h in h.map { "\(letters[i]): \($0)" } }
        let text = """
            Section: \(chunk.section)
            Learner's level: \(level)

            The section:

            \(chunk.text)

            The figure, "\(fig.title)", \(fig.shape):
            Caption at the question: \(p.ask)
            Question: \(w.prompt)
            Choices: \(choices.joined(separator: "  "))
            Hints: \(hints.joined(separator: "  "))
            Why, for each choice: \(w.why.joined(separator: " | "))
            Lesson: \(w.lesson)
            The run's captions, in order: \(p.run.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "  "))
            Caption at the end: \(p.done)
            Slider: \(w.slider ?? "none")
            """
        let images = p.pictures.compactMap { try? Data(contentsOf: out.appending(path: $0)) }
        guard let d = try? await judge.fill(figureForm, tier: .ahead, system: figureRubric, text: text, images: images) else { return nil }
        return try? JSONDecoder().decode(Judged.self, from: d)
    }

    // MARK: The eval

    @Test func `figure scorecard`() async throws {
        let list = try JSONDecoder().decode([Source].self, from: Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.environment["DISCE_FIGURE_EVAL"]!)))
        // The writer's one rewrite only happens while Show Me is on.
        let was = UserDefaults.standard.object(forKey: FigureWriter.key)
        UserDefaults.standard.set(true, forKey: FigureWriter.key)
        defer { UserDefaults.standard.set(was, forKey: FigureWriter.key) }
        try? FileManager.default.removeItem(at: Self.out)
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)

        var results = [([Section], [Figure])?](repeating: nil, count: list.count)
        await withTaskGroup(of: (Int, [Section], [Figure]).self) { group in
            var next = 0
            while next < min(Self.width, list.count) {
                let n = next, s = list[n]
                group.addTask { let r = await Self.run(s); return (n, r.0, r.1) }
                next += 1
            }
            for await (n, sections, figures) in group {
                results[n] = (sections, figures)
                if next < list.count {
                    let m = next, s = list[m]
                    group.addTask { let r = await Self.run(s); return (m, r.0, r.1) }
                    next += 1
                }
            }
        }
        let sections = results.compactMap { $0?.0 }.flatMap { $0 }, figures = results.compactMap { $0?.1 }.flatMap { $0 }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(["sections": sections]).write(to: Self.out.appending(path: "sections.json"))
        try enc.encode(["figures": figures]).write(to: Self.out.appending(path: "figures.json"))
        try Self.scorecard(list.map(\.name), sections, figures).write(to: Self.out.appending(path: "scorecard.md"), atomically: true, encoding: .utf8)
        #expect(!figures.isEmpty)
    }

    static func scorecard(_ books: [String], _ sections: [Section], _ figures: [Figure]) -> String {
        func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "–" : "\(a)/\(b) (\(Int((Double(a) / Double(b) * 100).rounded()))%)" }
        let judgedCalls = sections.filter { $0.call != "error" }
        let passed = figures.filter(\.passed), judged = passed.compactMap(\.judged)
        let firstTry = passed.filter { $0.requests == 1 }.count
        let writerIn = figures.map(\.input).reduce(0, +), writerOut = figures.map(\.output).reduce(0, +)
        let judgeCalls = judgeMeter.calls
        var md = [
            "# Show Me eval, level \(level)", "",
            "- Planner calls the judge agrees with: \(pct(judgedCalls.filter { $0.call == "right" }.count, judgedCalls.count)) sections; \(sections.filter { !$0.picks.isEmpty }.count) got a pick.",
            "- Marks placed where the explanation ends: \(pct(sections.compactMap(\.placed).filter(\.pass).count, sections.compactMap(\.placed).count)) sections with a pick.",
            "- Figures that passed Disce's check: \(pct(passed.count, figures.count)), \(firstTry) on the first write.",
            "- Passed figures the judge would ship: \(pct(judged.filter(\.ship).count, judged.count)).",
        ]
        for (name, key) in Judged.criteria { md.append("  - \(name): \(pct(judged.filter { $0[keyPath: key].pass }.count, judged.count))") }
        // The same figures after the look-back, each judged again only when the look-back changed it.
        let after = passed.compactMap(\.final), changed = passed.filter { !$0.looked.isEmpty }
        md.append("- After the look-back, the judge would ship: \(pct(after.filter(\.ship).count, after.count)). It found something in \(passed.filter { !$0.found.isEmpty }.count) figures and changed \(changed.count); the rest of what it found failed the check or came without a script.")
        for (name, key) in Judged.criteria { md.append("  - \(name): \(pct(after.filter { $0[keyPath: key].pass }.count, after.count))") }
        let lookIn = passed.map(\.lookInput).reduce(0, +), lookOut = passed.map(\.lookOutput).reduce(0, +)
        if !passed.isEmpty { md.append("- Look-back: \(lookIn) in, \(lookOut) out; \(passed.map(\.lookSeconds).reduce(0, +) / passed.count) s a figure on average.") }
        md.append("- Writer tokens: \(writerIn) in, \(writerOut) out, over \(figures.map(\.requests).reduce(0, +)) figure requests. Judge: \(judgeCalls.map(\.input).reduce(0, +)) in, \(judgeCalls.map(\.output).reduce(0, +)) out.")
        if !figures.isEmpty { md.append("- Time to write a figure: \(figures.map(\.seconds).reduce(0, +) / figures.count) s on average, longest \(figures.map(\.seconds).max() ?? 0) s.") }
        for book in books {
            md += ["", "## \(book)", ""]
            for s in sections where s.book == book {
                md.append("- \(s.section): \(s.picks.isEmpty ? "none" : s.picks.joined(separator: "; ")). Judge: \(s.call)\(s.should.isEmpty || s.call == "right" ? "" : ", should be \(s.should)"). \(s.why)"
                          + (s.placed.map { $0.pass ? "" : " Mark misplaced: \($0.why)" } ?? ""))
            }
            for f in figures where f.book == book {
                md += ["", "### \(f.title.isEmpty ? f.mechanism : f.title)", ""]
                md.append("\(f.mechanism), \(f.shape), in \(f.section). \(f.passed ? "Passed the check\(f.requests > 1 ? " after a rewrite" : "")" : "Thrown away: \(f.problems.joined(separator: " "))"); \(f.seconds) s, \(f.input + f.output) tokens.")
                if let w = f.words { md.append("\nQ: \(w.prompt) → \(w.choices[safe: w.right] ?? "?")") }
                if let p = f.played { md.append("\n" + p.pictures.map { "![\($0)](\($0))" }.joined(separator: " ")) }
                if let j = f.judged {
                    md.append("\nShip: \(j.ship ? "yes" : "no"). " + Judged.criteria.map { "\($0.0) \(j[keyPath: $0.1].pass ? "✓" : "✗")" }.joined(separator: ", "))
                    for (name, key) in Judged.criteria where !j[keyPath: key].pass { md.append("- \(name): \(j[keyPath: key].why)") }
                    md.append("- Notes: \(j.notes)")
                }
                if f.passed {
                    md.append("\nLook-back, \(f.lookSeconds) s: \(f.found.isEmpty ? "found nothing." : f.found.joined(separator: " "))")
                    if let p = f.lookedPlayed { md.append("\n" + p.pictures.map { "![\($0)](\($0))" }.joined(separator: " ")) }
                    if let j = f.lookedJudged {
                        md.append("\nAfter: ship \(j.ship ? "yes" : "no"). " + Judged.criteria.map { "\($0.0) \(j[keyPath: $0.1].pass ? "✓" : "✗")" }.joined(separator: ", "))
                        for (name, key) in Judged.criteria where !j[keyPath: key].pass { md.append("- \(name): \(j[keyPath: key].why)") }
                    }
                }
            }
        }
        return md.joined(separator: "\n") + "\n"
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
