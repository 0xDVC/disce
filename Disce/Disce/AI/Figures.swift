import AppKit
import Foundation
import Synchronization
import WebKit

/// A Show Me figure: a small working model of the mechanism a section is about, written by the model a section ahead
/// of his reading, at his level, and run by code before it was saved. Its mark sits beside the sentence where the
/// book starts on the mechanism.
nonisolated struct ShowMe: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let mechanism: String
    /// The sentence the mark sits after: the first of the paragraph where the mechanism starts.
    let opens: String
    let spine: Int
    /// Where `opens` starts and how long it is, counted the way the reader script counts (a PDF: in its page's text).
    let offset: Int
    let length: Int
    /// The book's sentence the figure shows at work, where it is, and its printed page.
    let quote: String
    let quoteSpine: Int
    let quoteOffset: Int
    let page: String?
    let section: String
    /// How hard its question was pitched: 0 new, 1 has the idea, 2 has the book's terms.
    let level: Int
    /// The body of a function of the parts library that returns the figure object `DisceFigure.mount` runs.
    var script: String
}

/// The figure kit, the figure skill and its hand-made figures, bundled from `.agents/skills/drawing-disce-figures`:
/// the same files an agent draws figures with are the model's instructions here.
nonisolated enum FigureKit {
    static let folder = Bundle.main.url(forResource: "drawing-disce-figures", withExtension: nil)

    static func read(_ path: String) -> String {
        folder.flatMap { try? String(contentsOf: $0.appending(path: path), encoding: .utf8) } ?? ""
    }

    static let css = read("assets/figure.css")
    static let parts = read("assets/parts.js")
    static let runtime = read("assets/figure.js")
    /// The check every written figure passes before it is kept: `DisceCheck(script)` lists what is wrong.
    static let check = read("assets/check.js")

    /// A hand-made figure's script, in the form the model writes: the body of the function in `examples/NAME.html`.
    static func example(_ name: String) -> String {
        let html = read("examples/\(name).html")
        guard let a = html.range(of: "((P) => {\n"), let b = html.range(of: "\n\t})(DisceParts))", range: a.upperBound..<html.endIndex) else { return "" }
        return html[a.upperBound..<b.lowerBound].split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix("\t") ? String($0.dropFirst()) : String($0) }.joined(separator: "\n")
    }

    static let planRules = read("prompts/plan.md")
    static let lookRules = read("prompts/look.md")

    /// What the model writes a figure with: its brief, the skill without its front matter and its checking steps
    /// (Disce checks the figure itself), the parts library, and a timed and a stepped figure to copy the form of.
    static let writeRules: String = {
        var skill = read("SKILL.md")
        if let end = skill.range(of: "\n---\n", range: skill.index(skill.startIndex, offsetBy: min(3, skill.count))..<skill.endIndex) {
            skill = String(skill[end.upperBound...])
        }
        if let check = skill.range(of: "\n## Check it") { skill = String(skill[..<check.lowerBound]) }
        return """
            \(read("prompts/write.md"))
            # The figure skill
            \(skill.replacingOccurrences(of: "\n#", with: "\n##"))

            # The parts library, `P`

            ```js
            \(parts)
            ```

            # Example: a timed figure, the caravan (Kurose and Ross, section 1.4.1)

            ```js
            \(example("caravan"))
            ```

            # Example: a stepped figure, the Diffie-Hellman key exchange (Kurose and Ross, section 8.2.2)

            ```js
            \(example("diffie-hellman"))
            ```
            """
    }()

    /// Nothing a figure's page holds can reach the network or another file: its script and the kit are all inline.
    private static let sealed = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline' 'unsafe-eval'; img-src data:">"#

    /// JSON for a value in a page's script. JSONSerialization writes `/` as `\/`, so `</script>` can't close the tag.
    static func js(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    /// The page the pane shows: the kit, and the figure's script run and mounted in the reader's theme. It has no
    /// source line, since the book's page is right beside it. Continue, each answer and the page link go to Disce as
    /// `showMe` messages.
    static func page(_ s: ShowMe, theme: String) -> String {
        let book: [String: Any] = ["source": "", "quote": s.quote, "page": s.page ?? NSNull()]
        return """
            <!doctype html><html lang="en" data-theme="\(theme)"><head><meta charset="utf-8">\(sealed)
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>\(css)
            .fig { max-width: none; margin: 0 auto; }
            /* The pane runs up under the title bar: the panel starts below its buttons, and what scrolls into view
               stops below the fade beneath them. */
            body { padding-top: \(Int(PageArea.bar))px; }
            .fig-stage { scroll-margin-top: \(Int(PageArea.bar) + 32)px; }</style>
            <script>\(parts)</script><script>\(runtime)</script></head>
            <body><article id="figure"></article><script>
            {
                const send = (m) => webkit.messageHandlers.showMe.postMessage(m)
                const root = document.getElementById('figure')
                const figure = Object.assign((new Function('P', \(js(s.script))))(DisceParts), \(js(book)))
                root.addEventListener('figure:continue', () => send({ type: 'continue' }))
                root.addEventListener('figure:answered', (e) => send({ type: 'answered', first: e.detail.first, right: e.detail.right }))
                root.addEventListener('click', (e) => { if (e.target.closest('.fig-page')) { e.preventDefault(); send({ type: 'page' }) } }, true)
                DisceFigure.mount(root, figure)
            }
            </script></body></html>
            """
    }

    /// The page a figure's script is checked on: the kit and its check, laid out the way the pane lays them out.
    static let checkPage = """
        <!doctype html><html data-theme="paper"><head><meta charset="utf-8">\(sealed)<style>\(css)
        .fig { max-width: none; }</style><script>\(parts)</script><script>\(runtime)</script><script>\(check)</script></head><body></body></html>
        """
}

/// Runs a figure's script before anyone sees it, in a web view of its own: the same engine the pane uses, with no
/// network, in a process of its own, so a script that never ends is dropped instead of hanging Disce. The kit's check
/// (`assets/check.js`) runs it through every phase at the pane's narrowest and widest and lists what is wrong: a
/// missing field, a hint at the right answer, a drawing that throws, writes NaN, doesn't parse or never moves, values
/// on top of each other, a name with no clear spot, or words over their length. An empty list passes.
@MainActor
final class FigureCheck: NSObject, WKNavigationDelegate {
    private var loaded: CheckedContinuation<Void, Never>?

    static func problems(_ script: String, limit: TimeInterval = 10) async -> [String] {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
        let check = FigureCheck()
        web.navigationDelegate = check
        await withCheckedContinuation { c in
            check.loaded = c
            web.loadHTMLString(FigureKit.checkPage, baseURL: nil)
        }
        return await withCheckedContinuation { c in
            let once = Once(c)
            web.callAsyncJavaScript("return DisceCheck(script)", arguments: ["script": script], in: nil, in: .page) { result in
                switch result {
                case .success(let v): once.resume(v as? [String] ?? ["The check returned nothing."])
                case .failure(let e): once.resume(["The script fails: \(e.localizedDescription)"])
                }
            }
            // The web view goes with this closure, and its process with it.
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [web] in
                once.resume(["The script runs past \(Int(limit)) seconds."])
                web.stopLoading()
            }
        }
    }

    private func finished() { loaded?.resume(); loaded = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finished() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finished() }

    /// Resumes its continuation once: with the check's answer or the timeout, whichever comes first.
    private final class Once {
        private var c: CheckedContinuation<[String], Never>?
        init(_ c: CheckedContinuation<[String], Never>) { self.c = c }
        func resume(_ v: [String]) { c?.resume(returning: v); c = nil }
    }
}

/// A figure as a reader sees it at its question and at its end, for the look-back to hold its captions against. It's
/// drawn in a web view with no window, which gets no animation frames, so the page plays as it does with Reduce Motion
/// on: the answer runs straight to the end, each step lands at once, and nothing fades in.
@MainActor
final class FigureShots: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    nonisolated struct Shots: Sendable {
        let ask: String
        /// The captions in between: the run's own and each moment it holds on, or each step's.
        let run: [String]
        let done: String
        /// PNGs at the question and at the end.
        let pictures: [Data]
    }

    private static let still = """
        const media = window.matchMedia.bind(window)
        window.matchMedia = (q) => q.includes('prefers-reduced-motion')
            ? { matches: true, media: q, onchange: null, addListener() {}, removeListener() {}, addEventListener() {}, removeEventListener() {} }
            : media(q)
        document.addEventListener('DOMContentLoaded', () => document.head.append(Object.assign(document.createElement('style'),
            { textContent: '*, *::before, *::after { animation: none !important; transition: none !important; }' })))
        """

    private var loaded: CheckedContinuation<Void, Never>?

    static func take(_ s: ShowMe) async -> Shots? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let shots = FigureShots()
        config.userContentController.add(shots, name: "showMe")
        config.userContentController.addUserScript(WKUserScript(source: still, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // The pane's width, and short, so each picture is as tall as the panel and no taller.
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 440, height: 300), configuration: config)
        web.navigationDelegate = shots
        await withCheckedContinuation { c in
            shots.loaded = c
            web.loadHTMLString(FigureKit.page(s, theme: "paper"), baseURL: nil)
        }
        struct Asked: Decodable { let ask: String; let run: [String]; let right: Int }
        let read = """
            const f = (new Function('P', script))(DisceParts)
            return JSON.stringify({ ask: document.querySelector('.fig-caption')?.innerText.trim() ?? '', right: f.right,
              run: (Array.isArray(f.steps) ? f.steps.map((s) => s.say) : [f.runSay, ...f.holds.map((h) => h.say)]).filter((s) => s) })
            """
        let play = """
            const q = (s) => document.querySelector(s)
            q(`.fig-choice[data-i="${right}"]`).click()
            q('[data-act=check]').click()
            for (let i = 0; i < 12 && !q('[data-act=continue]'); i++) q('[data-act=next]')?.click()
            return q('.fig-caption')?.innerText.trim() ?? ''
            """
        guard let json = try? await web.callAsyncJavaScript(read, arguments: ["script": s.script], contentWorld: .page) as? String,
              let asked = try? JSONDecoder().decode(Asked.self, from: Data(json.utf8)),
              let first = await picture(web),
              let done = try? await web.callAsyncJavaScript(play, arguments: ["right": asked.right], contentWorld: .page) as? String,
              let last = await picture(web)
        else { return nil }
        return Shots(ask: asked.ask, run: asked.run, done: done, pictures: [first, last])
    }

    /// The whole panel, however tall it has grown.
    private static func picture(_ web: WKWebView) async -> Data? {
        let h = (try? await web.evaluateJavaScript("document.documentElement.scrollHeight")) as? Double ?? 300
        web.frame.size.height = h
        try? await Task.sleep(for: .milliseconds(200))
        let image = try? await web.takeSnapshot(configuration: nil)
        return image?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?.resume(); loaded = nil }
    /// The page tells its host about each answer; nobody here needs them.
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {}
}

extension Notification.Name {
    /// A figure was saved for the book named as the object, or (no object) Show Me was turned on or off.
    static let disceFigures = Notification.Name("disceFigures")
}

/// Writes Show Me figures as he reads, when he has turned them on: for the section he's in and the next, the model
/// picks the mechanism each section is about, writes its figure at his level, and code runs the figure before it's
/// kept. A section is planned once and each figure written once, so reading back and forth costs nothing more.
actor FigureWriter {
    @MainActor static let shared = FigureWriter(gateway: .shared, folder: Library.shared.root.appending(path: "Figures"))

    /// Off until he turns it on in Settings: each figure is one long request to the careful model.
    nonisolated static let key = "showMeFigures"
    nonisolated static var on: Bool { UserDefaults.standard.bool(forKey: key) }
    /// How many sections are written: the one he's in and the next, so a figure is ready by the time he gets there.
    nonisolated static let ahead = 2
    /// A figure is about 4,000 tokens of script after about 15,000 of thinking (Kurose 1.4.1, 11 Dec: 12,000 ran out
    /// before the script began), and the thinking counts towards the limit.
    nonisolated static let tokens = 32_000

    private let gateway: Gateway
    let folder: URL
    /// Whether Show Me is on: the setting, or a test's own answer.
    private let isOn: @Sendable () -> Bool
    /// The latest request for each book being written now: a job finishing takes up where he has read to since.
    private var latest: [String: Request] = [:]
    private var running: Set<String> = []

    /// A reader window's word that it has closed. The window sets it the moment it closes, without waiting for the
    /// writer, so even work the writer is busy with (cutting the book into sections, say) sees it before its next
    /// request.
    nonisolated final class Closing: Sendable {
        private let closed = Mutex(false)
        var isClosed: Bool { closed.withLock { $0 } }
        func close() { closed.withLock { $0 = true } }
    }

    init(gateway: Gateway, folder: URL, isOn: @escaping @Sendable () -> Bool = { FigureWriter.on }) {
        self.gateway = gateway
        self.folder = folder
        self.isOn = isOn
    }

    nonisolated struct Request: Sendable {
        let book: String
        let level: Int
        /// The reader window asking: once it closes, nothing more is asked for it.
        let reader: Closing
        /// The sections to write, nearest his place first.
        let chunks: @Sendable () -> [Chunk]
    }

    /// One mechanism the model picked in a section, found in the text.
    nonisolated struct Pick: Codable, Hashable, Sendable {
        let mechanism: String
        let shape: String
        let changes: String
        let opens: String
        let spine: Int
        let offset: Int
        let length: Int
        var id: String { "show:\(spine):\(offset)" }
    }

    /// A section's plan and what came of it: each pick written and passed, or failed with what the check found.
    nonisolated struct Saved: Codable, Sendable {
        var picks: [Pick]
        var figures: [ShowMe] = []
        var failed: [String: [String]] = [:]
        let model: String
        let retention: String
        var left: [Pick] { picks.filter { p in failed[p.id] == nil && !figures.contains { $0.id == p.id } } }
    }

    nonisolated static func file(_ folder: URL, book: String) -> URL { folder.appending(path: "\(book).json") }

    nonisolated static func load(_ folder: URL, book: String) -> [String: Saved] {
        (try? Data(contentsOf: file(folder, book: book))).flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }

    /// Every figure written for a book, in reading order.
    nonisolated static func figures(_ folder: URL, book: String) -> [ShowMe] {
        load(folder, book: book).values.flatMap(\.figures).sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
    }

    /// How hard a figure asks, from 0 to 2: the rungs of the last ideas he answered in this book on his own, or 1
    /// before there are any (2 when the book's first answers showed he has its terms). Then his first picks on the
    /// last three figures move it: all three wrong takes it down one, all three right up one.
    nonisolated static func level(book: String, answers: [EventLog.Answer], picks: [Bool]) -> Int {
        let ladder = Ladder(answers)
        var seen = Set<String>(), rungs: [Int] = []
        for a in answers.reversed() where a.book == book && rungs.count < 8 && seen.insert(a.card).inserted {
            if let r = ladder.rungs[a.card] { rungs.append(min(r.level, 2)) }
        }
        var level = rungs.isEmpty ? (ladder.knowsTerms.contains(book) ? 2 : 1)
            : Int((Double(rungs.reduce(0, +)) / Double(rungs.count)).rounded())
        let last = picks.suffix(3)
        if last.count == 3 { level += !last.contains(true) ? -1 : !last.contains(false) ? 1 : 0 }
        return min(2, max(0, level))
    }

    func prepare(_ r: Request) async {
        guard !r.reader.isClosed else { return }
        latest[r.book] = r
        guard !running.contains(r.book) else { return }
        running.insert(r.book)
        defer { running.remove(r.book) }
        while let r = latest.removeValue(forKey: r.book) { await write(r) }
    }

    /// Plans each section not planned yet, then writes the picks left, saving after each so its mark appears at once.
    /// Stops at the first refusal or failed request, since the next would fail the same way, when he turns it off,
    /// and when the reader's window closes. A request already sent when it closes is kept.
    private func write(_ r: Request) async {
        // Cutting the book into sections can mean reading a whole PDF: not for a window that has closed.
        guard !r.reader.isClosed else { return }
        for chunk in r.chunks() {
            var saved = Self.load(folder, book: r.book)
            if saved[chunk.key] == nil {
                guard isOn(), !r.reader.isClosed, let picks = try? await plan(chunk, for: r.reader) else { return }
                saved[chunk.key] = Saved(picks: picks, model: await gateway.config.careful, retention: await gateway.config.retention)
                store(saved, book: r.book)
            }
            for pick in saved[chunk.key]?.left ?? [] {
                // A figure the window closed on before its rewrite throws, so it is saved neither written nor
                // failed, and is written when the book is open again.
                guard isOn(), !r.reader.isClosed, let written = try? await write(pick, in: chunk, level: r.level, for: r.reader) else { return }
                let (figure, problems) = written
                saved = Self.load(folder, book: r.book)
                if let figure { saved[chunk.key]?.figures.append(figure) } else { saved[chunk.key]?.failed[pick.id] = problems }
                store(saved, book: r.book)
                if figure != nil { await MainActor.run { NotificationCenter.default.post(name: .disceFigures, object: r.book) } }
            }
        }
    }

    private func store(_ saved: [String: Saved], book: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: Self.file(folder, book: book), options: .atomic)
    }

    func plan(_ chunk: Chunk, for reader: Closing = Closing()) async throws -> [Pick] {
        let data = try await gateway.fill(Gateway.planForm, tier: .ahead, system: FigureKit.planRules, text: "Section: \(chunk.section)\n\n\(chunk.text)",
                                          cancelled: { reader.isClosed })
        return Self.picks(data, in: chunk)
    }

    /// A planned figure written, quoted and run: the figure when the check passed, or what the check found. A figure
    /// that fails goes back once with what failed, since most failures are a crowded spot or a long sentence that a
    /// rewrite fixes, and throwing the figure away would waste the long request that wrote it.
    func write(_ p: Pick, in chunk: Chunk, level: Int, for reader: Closing = Closing()) async throws -> (ShowMe?, [String]) {
        let text = Self.brief(p, in: chunk, level: level)
        struct Filled: Decodable { let title: String; let quote: String; let script: String }
        var data = try await gateway.fill(Gateway.figureForm, tier: .ahead, system: FigureKit.writeRules, text: text, tokens: Self.tokens,
                                          cancelled: { reader.isClosed })
        guard var f = try? JSONDecoder().decode(Filled.self, from: data) else { return (nil, ["The reply wasn't a figure."]) }
        var problems = await FigureCheck.problems(f.script)
        if !problems.isEmpty {
            // The window closed while the figure was being written: no rewrite, and the figure is left to try again,
            // even if Show Me was turned off too.
            if reader.isClosed { throw CancellationError() }
            guard isOn() else { return (nil, problems) }
            let fix = """
                You wrote this figure for it before:

                ```js
                \(f.script)
                ```

                Disce's check found:

                \(problems.map { "- \($0)" }.joined(separator: "\n"))

                Write the figure again with each of these fixed, keeping what works.
                """
            data = try await gateway.fill(Gateway.figureForm, tier: .ahead, system: FigureKit.writeRules, text: text, own: fix, tokens: Self.tokens,
                                          cancelled: { reader.isClosed })
            guard let again = try? JSONDecoder().decode(Filled.self, from: data) else { return (nil, problems) }
            f = again
            problems = await FigureCheck.problems(f.script)
        }
        guard problems.isEmpty else { return (nil, problems) }
        // The book's sentence as the book has it, found in the section; failing that, the sentence the mark sits on.
        let words = Grounding.vocabulary(chunk.passages.map(\.text).joined(separator: "\n"))
        var quote = Grounding.mend(p.opens, words: words), at = (p.spine, p.offset)
        var page = chunk.passages.first { $0.spine == p.spine }?.page
        for passage in chunk.passages {
            guard Grounding.clean(f.quote), let r = Grounding.locate(f.quote, in: passage.text) else { continue }
            quote = Grounding.mend((passage.text as NSString).substring(with: r), words: words)
            at = (passage.spine, passage.start + r.location)
            page = passage.page
            break
        }
        let title = squash(f.title)
        return (ShowMe(id: p.id, title: title.isEmpty ? p.mechanism : title, mechanism: p.mechanism, opens: p.opens, spine: p.spine,
                       offset: p.offset, length: p.length, quote: quote, quoteSpine: at.0, quoteOffset: at.1, page: page,
                       section: chunk.section, level: level, script: f.script), [])
    }

    /// The look-back. The writer lays a figure out by its numbers without seeing it, and its captions are where that
    /// shows: in the eval of 12 Dec, a caption named a count or state its picture didn't show in 6 of 24 figures. So
    /// once a figure has passed the check, the writer gets two pictures of it, at the question and at the end, with
    /// the captions, and fixes what disagrees. A fix that fails the check is dropped and the figure kept as it was.
    /// Returns the figure to keep and what the writer found. Only the figure eval runs it for now, judging each figure
    /// before and after: it goes into `write(_ r:)` once a full run shows it pays for its cost, about 45% more per
    /// figure (12 Dec, cut short at 10 figures: real fixes in 3, none made worse, one more the judge would ship).
    func lookBack(_ show: ShowMe, _ p: Pick, in chunk: Chunk, level: Int) async -> (ShowMe, [String]) {
        guard Self.on, let shots = await FigureShots.take(show) else { return (show, []) }
        let own = """
            You wrote this figure for it:

            ```js
            \(show.script)
            ```

            The caption with the first picture, at the question: \(shots.ask)
            The run's captions, in order: \(shots.run.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "  "))
            The caption with the second picture, at the end: \(shots.done)

            \(FigureKit.lookRules)
            """
        struct Looked: Decodable { let mismatches: [String]; let script: String }
        guard let data = try? await gateway.fill(Gateway.lookForm, tier: .ahead, system: FigureKit.writeRules, text: Self.brief(p, in: chunk, level: level),
                                                  own: own, tokens: Self.tokens, images: shots.pictures),
              let looked = try? JSONDecoder().decode(Looked.self, from: data)
        else { return (show, []) }
        guard !looked.mismatches.isEmpty, !looked.script.isEmpty, await FigureCheck.problems(looked.script).isEmpty else { return (show, looked.mismatches) }
        var fixed = show
        fixed.script = looked.script
        return (fixed, looked.mismatches)
    }

    /// What a figure is written from: the pick, the learner's level and the section.
    nonisolated static func brief(_ p: Pick, in chunk: Chunk, level: Int) -> String {
        """
        Section: \(chunk.section)
        The learner's level: \(level)
        The mechanism: \(p.mechanism)
        Shape: \(p.shape)
        What the learner changes: \(p.changes)
        The text starts on it at: \(p.opens)

        The section:

        \(chunk.text)
        """
    }

    /// The model's picks that code can stand behind: at most two, each with a shape and an opening sentence found in
    /// one passage of the section, which gives the figure its place.
    nonisolated static func picks(_ data: Data, in chunk: Chunk) -> [Pick] {
        struct Filled: Decodable {
            struct Item: Decodable { let mechanism: String; let opens: String; let shape: String; let changes: String }
            let figures: [Item]
        }
        guard let filled = try? JSONDecoder().decode(Filled.self, from: data) else { return [] }
        var out: [Pick] = []
        for f in filled.figures.prefix(2) {
            let mechanism = squash(f.mechanism)
            guard !mechanism.isEmpty, ["timed", "stepped"].contains(f.shape) else { continue }
            for p in chunk.passages {
                guard let r = Grounding.locate(f.opens, in: p.text) else { continue }
                let pick = Pick(mechanism: mechanism, shape: f.shape, changes: squash(f.changes),
                                opens: squash((p.text as NSString).substring(with: r)), spine: p.spine, offset: p.start + r.location, length: r.length)
                if !out.contains(where: { $0.id == pick.id }) { out.append(pick) }
                break
            }
        }
        return out
    }
}

extension Gateway {
    nonisolated static let planForm = Form(name: "figures", description: "The mechanism the section is about, if it has one to run.",
                                           schema: Data("""
        {"type": "object", "required": ["figures"], "additionalProperties": false,
         "properties": {"figures": {"type": "array", "items": {
           "type": "object", "required": ["mechanism", "opens", "shape", "changes"], "additionalProperties": false,
           "properties": {
             "mechanism": {"type": "string", "description": "What the figure shows, in at most eight words."},
             "opens": {"type": "string", "description": "The first sentence of the paragraph where the mechanism starts, copied exactly."},
             "shape": {"type": "string", "enum": ["timed", "stepped"]},
             "changes": {"type": "string", "description": "The value the learner changes, and what it changes."}}}}}}
        """.utf8))

    nonisolated static let figureForm = Form(name: "figure", description: "One Show Me figure.", schema: Data("""
        {"type": "object", "required": ["title", "quote", "script"], "additionalProperties": false,
         "properties": {
           "title": {"type": "string", "description": "The figure's title, at most five words."},
           "quote": {"type": "string", "description": "The one sentence from the passage the figure shows at work, copied exactly."},
           "script": {"type": "string", "description": "The body of a function of P that returns the figure object."}}}
        """.utf8))

    nonisolated static let lookForm = Form(name: "look", description: "What disagrees in a figure's pictures, and the figure fixed.", schema: Data("""
        {"type": "object", "required": ["pictures", "walk", "mismatches", "script"], "additionalProperties": false,
         "properties": {
           "pictures": {"type": "string", "description": "What each picture shows, part by part."},
           "walk": {"type": "string", "description": "The run caption by caption, from the first picture to the second."},
           "mismatches": {"type": "array", "items": {"type": "string"}, "description": "Each caption that disagrees with its picture, or label that is covered, in one sentence."},
           "script": {"type": "string", "description": "The whole script with each mismatch fixed, or empty when there are none."}}}
        """.utf8))
}
