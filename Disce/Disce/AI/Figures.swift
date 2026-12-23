import AppKit
import Foundation
import Synchronization
import WebKit

/// A Show Me figure: a small working model of the mechanism a section is about, written by the model ahead of his
/// reading, at his level, and run by code before it was saved. Its mark sits after the sentence where the book
/// has finished explaining the mechanism, so the figure is offered once he has read what it asks about.
nonisolated struct ShowMe: Codable, Hashable, Sendable, Identifiable {
    /// A sentence of the book and where it is, counted the way the reader script counts (a PDF: in its page's text).
    nonisolated struct Spot: Codable, Hashable, Sendable {
        let text: String
        let spine: Int
        let offset: Int
        let length: Int
    }

    let id: String
    let title: String
    let mechanism: String
    /// The first sentence of the paragraph where the mechanism starts.
    let opens: String
    let spine: Int
    let offset: Int
    let length: Int
    /// The sentence the book's account of the mechanism ends on, which the mark sits after. Older figures have none,
    /// and keep their mark after `opens`.
    var after: Spot? = nil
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

    var mark: Spot { after ?? Spot(text: opens, spine: spine, offset: offset, length: length) }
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
    /// `showMe` messages. The panel eases in with `enter`, when it replaces another in the open pane; a pane that is
    /// opening brings it in with its own slide.
    static func page(_ s: ShowMe, theme: String, enter: Bool = true) -> String {
        let book: [String: Any] = ["source": "", "quote": s.quote, "page": s.page ?? NSNull()]
        return """
            <!doctype html><html lang="en" data-theme="\(theme)"><head><meta charset="utf-8">\(sealed)
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>\(css)
            .fig { max-width: none; margin: 0 auto; }
            /* The pane runs up under the title bar: the panel starts below its buttons, and what scrolls into view
               stops below the fade beneath them. */
            body { padding-top: \(Int(PageArea.bar))px; }
            .fig-stage { scroll-margin-top: \(Int(PageArea.bar) + 32)px; }
            \(enter ? "" : "#figure.fig-enter { animation: none; }")</style>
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
    /// Practice questions written as he reads were turned on or off.
    static let disceConcepts = Notification.Name("disceConcepts")
}

/// Why Show Me stopped writing, until a request goes through: Settings says it under its switch, and the reader of
/// that book says it at the page's foot, so a refused request doesn't leave Show Me looking idle.
@MainActor @Observable final class ShowMeStatus {
    static let shared = ShowMeStatus()

    struct Stop: Equatable {
        let book: String
        /// In a sentence, for Settings.
        let why: String
        /// In a few words, for the reader.
        let brief: String
        let at: Date
        /// The connection failed, not the key or the account, so it may work now.
        var passing = false
    }

    var stop: Stop?

    /// What the writer is asking the model for, by book, while a request is out: Settings shows it with how long it
    /// has been, since a request reports nothing until it's answered.
    enum Work: Equatable {
        case planning(sections: Int)
        case writing(mechanism: String, id: String)
    }
    struct Now: Equatable {
        let work: Work
        let since: Date
    }
    var now: [String: Now] = [:]

    /// What came of the words he last asked to be shown, by book: the reader's foot says it.
    enum Asked: Equatable {
        case drawing
        case ready(id: String)
        /// The words have nothing to run, and why, in a sentence.
        case nothing(String)
        /// With why, in a few words, when the provider refused.
        case failed(String?)
    }
    var asked: [String: Asked] = [:]

    /// Figures still to come, by book, where their marks will be: the page shows each greyed until it's ready. Only
    /// what the writer is really working through is here, so a mark never waits on a figure nobody is making.
    struct Coming: Equatable {
        let id: String
        let mark: ShowMe.Spot
        /// About how long its request takes: a minute when he asked for it, three when it's drawn ahead of him.
        var seconds = 60.0
    }

    /// About how many seconds until a figure still to come is ready: its own and those before it, less what the one
    /// being written has had. Nil when nobody is making it.
    nonisolated static func wait(for id: String, in coming: [Coming], now: Now?, at date: Date) -> TimeInterval? {
        let writing: String? = if case .writing(_, let id)? = now?.work { id } else { nil }
        let queue = coming.filter { $0.id == writing } + coming.filter { $0.id != writing }
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return nil }
        let had = queue[0].id == writing ? min(date.timeIntervalSince(now!.since), queue[0].seconds) : 0
        return queue[...i].reduce(0) { $0 + $1.seconds } - had
    }

    private(set) var coming: [String: [Coming]] = [:]

    func expect(_ all: [Coming], book: String) {
        guard coming[book] ?? [] != all else { return }
        coming[book] = all.isEmpty ? nil : all
        NotificationCenter.default.post(name: .disceFigures, object: book)
    }

    /// Show Me's requests for a book and what they took.
    struct Spent: Codable, Equatable {
        var requests = 0
        var tokens = 0
        var cost = 0.0
        /// Requests with a known price. Fewer than `requests` and the cost is a floor.
        var priced = 0
    }
    private(set) var spent: [String: Spent] = [:]
    /// Bumped each time a book's plans or figures are saved, so a view reading the saved file reads it again.
    var saves = 0

    private var ledger: URL { FigureWriter.shared.folder.appending(path: "spent.json") }

    private init() {
        spent = (try? Data(contentsOf: ledger)).flatMap { try? JSONDecoder().decode([String: Spent].self, from: $0) } ?? [:]
    }

    func add(book: String, tokens: Int, cost: Double?) {
        var s = spent[book] ?? Spent()
        s.requests += 1
        s.tokens += tokens
        if let cost { s.cost += cost; s.priced += 1 }
        spent[book] = s
        try? FileManager.default.createDirectory(at: ledger.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(spent).write(to: ledger, options: .atomic)
    }
}

/// The book Show Me's requests are for, carried with the writer's work so the gateway can count them against it.
nonisolated enum ShowMeBook {
    @TaskLocal static var id: String?
}

/// Writes Show Me figures as he reads, when he has turned them on: for the sections within reach of his place, the
/// model picks the mechanism each section is about, writes its figure at his level, and code runs the figure before
/// it's kept. A section is planned once and each figure written once, so reading back and forth costs nothing more.
actor FigureWriter {
    @MainActor static let shared = FigureWriter(gateway: .shared, folder: Library.shared.root.appending(path: "Figures"))

    /// Off until he turns it on in Settings: each figure is one long request to the careful model.
    nonisolated static let key = "showMeFigures"
    nonisolated static var on: Bool { UserDefaults.standard.bool(forKey: key) }
    /// How far past the start of his section figures are written, in characters: about a quarter of an hour of
    /// reading at the 240 words a minute adults read non-fiction (Brysbaert, 2019), longer for a dense book. A figure
    /// takes two to four minutes to write, so a shorter reach is often passed before its figure is ready. Each figure
    /// costs about 45 cents, so the reach is also what's paid for ahead of him, and lost if he stops reading the book.
    nonisolated static let reach = 20_000
    /// Sections planned at once. A plan takes about four seconds, so a reach of a dozen sections is planned in about
    /// fifteen, before the first figure is written.
    nonisolated static let planning = 4

    /// The sections from the one he's in (`k`) that start within `reach` characters of its start: at least that one
    /// and the next.
    nonisolated static func within(_ all: [Chunk], from k: Int, reach: Int = reach) -> ArraySlice<Chunk> {
        guard all.indices.contains(k) else { return [] }
        var end = k, before = 0
        while end < all.count, end < k + 2 || before < reach {
            before += all[end].text.count
            end += 1
        }
        return all[k..<end]
    }

    /// A figure is about 4,000 tokens of script after about 15,000 of thinking, and the thinking counts towards the
    /// limit: 12,000 can run out before the script begins.
    nonisolated static let tokens = 32_000

    private let gateway: Gateway
    let folder: URL
    /// Whether Show Me is on: the setting, or a test's own answer.
    private let isOn: @Sendable () -> Bool
    /// How long to wait before trying again when the connection fails.
    private let waits: [Duration]
    /// The latest request for each book being written now: a job finishing takes up where he has read to since.
    private var latest: [String: Request] = [:]
    /// What he asked for himself in each book, oldest first. Reading on never replaces one of these.
    private var asked: [String: [Request]] = [:]
    private var running: Set<String> = []
    /// The marks still to come: for what he asked for himself, and for the sections being written.
    private var askedMarks: [String: [ShowMeStatus.Coming]] = [:]
    private var sectionMarks: [String: [ShowMeStatus.Coming]] = [:]

    /// A reader window's word that it has closed. The window sets it the moment it closes, without waiting for the
    /// writer, so even work the writer is busy with (cutting the book into sections, say) sees it before its next
    /// request.
    nonisolated final class Closing: Sendable {
        private let closed = Mutex(false)
        var isClosed: Bool { closed.withLock { $0 } }
        func close() { closed.withLock { $0 = true } }
    }

    init(gateway: Gateway, folder: URL, isOn: @escaping @Sendable () -> Bool = { FigureWriter.on },
         waits: [Duration] = [.seconds(5), .seconds(30)]) {
        self.gateway = gateway
        self.folder = folder
        self.isOn = isOn
        self.waits = waits
    }

    nonisolated struct Request: Sendable {
        let book: String
        let level: Int
        /// The reader window asking: once it closes, nothing more is asked for it.
        let reader: Closing
        /// What he asked for himself; nil for figures written as he reads. Asked for, it's drawn whether or not Show Me
        /// is on, and nothing else is.
        var asked: Asked? = nil
        /// The sections to write, nearest his place first.
        let chunks: @Sendable () -> [Chunk]
    }

    /// Figures he asks for: one section's, or one for the words he selected.
    nonisolated enum Asked: Equatable, Sendable {
        case section
        /// With the book's own figure, when that's what he pointed at: the words are then its caption, if it has one.
        /// `idea` is what Ask offered to show him about the words, when that's how he came to ask.
        case passage(ShowMe.Spot, Picture? = nil, idea: String? = nil)
        /// One already planned that nobody is making, by its id: he read past it, or its request failed.
        case idea(String)
    }

    /// One of the book's own figures, as the model sees it.
    nonisolated struct Picture: Equatable, Sendable {
        /// Which figure it is, as a highlight of it says.
        let ref: String
        let png: Data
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
        /// Where the section has finished explaining it, which the mark sits after (none in older plans).
        var after: ShowMe.Spot? = nil
        /// Picked for words he selected, so it is never taken for the section's own pick at the same place.
        var asked: Bool? = nil
        /// The book's figure it was picked for: two without captions can sit at the same place in the text.
        var picture: String? = nil
        /// What Ask offered to show, so each offer on the same words is a figure of its own.
        var idea: String? = nil
        var spot: ShowMe.Spot { .init(text: opens, spine: spine, offset: offset, length: length) }
        var id: String { asked == true ? FigureWriter.key(spot, picture: picture, idea: idea) : "show:\(spine):\(offset)" }
    }

    /// What the planner made of a section: the picks code can stand behind, the model's reason for its call, and
    /// each pick dropped with why.
    nonisolated struct Plan: Sendable {
        let picks: [Pick]
        let why: String
        let dropped: [String]
    }

    /// A section's plan and what came of it: each pick written and passed, or failed with what the check found.
    /// `why` and `dropped` say why a section has no figure (older saves have neither).
    nonisolated struct Saved: Codable, Sendable {
        var picks: [Pick]
        var why: String?
        var dropped: [String]?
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
    /// before there are any (2 when the book's first answers showed he has its terms). A rung still waiting for its
    /// second check counts at what the first showed: pitching a figure needs his latest answers, not earned credit.
    /// Then his first picks on the last three figures move it: all three wrong takes it down one, all three right up one.
    nonisolated static func level(book: String, answers: [EventLog.Answer], picks: [Bool]) -> Int {
        let ladder = Ladder(answers)
        var seen = Set<String>(), rungs: [Int] = []
        for a in answers.reversed() where a.book == book && rungs.count < 8 && seen.insert(a.card).inserted {
            if let r = ladder.rungs[a.card] { rungs.append(min(max(r.level, r.check?.level ?? 0), 2)) }
        }
        var level = rungs.isEmpty ? (ladder.knowsTerms.contains(book) ? 2 : 1)
            : Int((Double(rungs.reduce(0, +)) / Double(rungs.count)).rounded())
        let last = picks.suffix(3)
        if last.count == 3 { level += !last.contains(true) ? -1 : !last.contains(false) ? 1 : 0 }
        return min(2, max(0, level))
    }

    func prepare(_ r: Request) async {
        guard !r.reader.isClosed else { return }
        if r.asked != nil { asked[r.book, default: []].append(r) } else { latest[r.book] = r }
        if case .passage(let spot, let picture, let idea)? = r.asked, spot.length > 0 {
            await expect(spot, as: Self.key(spot, picture: picture?.ref, idea: idea), r.book)
        }
        if case .idea(let id)? = r.asked, let p = Self.planned(id, in: Self.load(folder, book: r.book))?.pick { await expect(p.after ?? p.spot, as: id, r.book) }
        guard !running.contains(r.book) else { return }
        running.insert(r.book)
        defer { running.remove(r.book) }
        while let r = next(r.book) {
            await ShowMeBook.$id.withValue(r.book) { await write(r) }
            // Inside the loop, so a request that arrives while this waits is still taken up.
            await doing(r.book, nil)
        }
        askedMarks[r.book] = nil
        sectionMarks[r.book] = nil
        await showMarks(r.book)
    }

    nonisolated static func planned(_ id: String, in saved: [String: Saved]) -> (key: String, pick: Pick)? {
        for (key, s) in saved { if let p = s.picks.first(where: { $0.id == id }) { return (key, p) } }
        return nil
    }

    /// What words he asked about are saved under, and their figure's id.
    nonisolated static func key(_ spot: ShowMe.Spot, picture: String?, idea: String?) -> String {
        "asked:\(spot.spine):\(spot.offset):\(spot.length)" + [picture, idea].compactMap { $0.map { ":\($0)" } }.joined()
    }

    private func expect(_ spot: ShowMe.Spot, as key: String, _ book: String) async {
        guard askedMarks[book]?.contains(where: { $0.id == key }) != true else { return }
        askedMarks[book, default: []].append(.init(id: key, mark: spot))
        await showMarks(book)
    }

    /// The figures left to write in these sections, each marked where it will go.
    private func expect(_ chunks: [Chunk], in saved: [String: Saved], _ r: Request) async {
        sectionMarks[r.book] = chunks.flatMap { chunk in
            (Self.earlier(chunk, in: saved) + [chunk.key]).flatMap { saved[$0]?.left ?? [] }
                .filter { chunk.holds(spine: $0.spine, offset: $0.offset) }
                .map { .init(id: $0.id, mark: $0.after ?? Self.end(of: chunk) ?? $0.spot, seconds: r.asked == nil ? 180 : 60) }
        }
        await showMarks(r.book)
    }

    private func showMarks(_ book: String) async {
        let his = askedMarks[book] ?? []
        let all = his + (sectionMarks[book] ?? []).filter { s in !his.contains { $0.id == s.id } }
        await MainActor.run { ShowMeStatus.shared.expect(all, book: book) }
    }

    /// What to work on next: what he asked for, in the order he asked, before what is written as he reads.
    private func next(_ book: String) -> Request? {
        if let first = asked[book]?.first {
            asked[book]?.removeFirst()
            return first
        }
        return latest.removeValue(forKey: book)
    }

    /// Whether a request may still send: he asked for it, or Show Me is on, and its window is open.
    private func wanted(_ r: Request) -> Bool { (r.asked != nil || isOn()) && !r.reader.isClosed }

    /// Draws the words he selected: the mechanism they're about is picked, then its figure written, its mark after
    /// his last word. Words with nothing to run get no figure, and he is told why. The save is kept apart from the
    /// section's own plan, so the section can still be planned.
    private func draw(_ spot: ShowMe.Spot, _ picture: Picture?, idea: String?, _ r: Request, in chunks: [Chunk]) async {
        // A figure can sit between two paragraphs, or after a section's last: it goes with the text before it.
        guard let chunk = chunks.first(where: { $0.holds(spine: spot.spine, offset: spot.offset) })
                ?? chunks.last(where: { c in c.passages.first.map { ($0.spine, $0.start) <= (spot.spine, spot.offset) } ?? false })
                ?? chunks.first else { return await say(.failed(nil), r) }
        let key = Self.key(spot, picture: picture?.ref, idea: idea)
        let captioned = spot.length > 0
        if !captioned, let end = Self.end(of: chunk, before: (spot.spine, spot.offset)) { await expect(end, as: key, r.book) }
        let before = Self.load(folder, book: r.book)[key]
        // Asked for twice, it is drawn, and paid for, once.
        if let done = before?.figures.first { return await say(.ready(id: done.id), r) }
        var pick = before?.picks.first
        if pick == nil {
            guard wanted(r) else { return }
            await doing(r.book, .planning(sections: 1))
            let his = picture == nil ? "THE LEARNER'S WORDS:\n\(spot.text.prefix(3_000))"
                : "THE LEARNER'S FIGURE is the picture above. " + (captioned ? "Its caption:\n\(spot.text.prefix(3_000))" : "The book gives it no caption.")
            let text = "Section: \(chunk.section)\n\n\(chunk.text)\n\n\(his)" + (idea.map { "\n\nTHE IDEA TO SHOW HIM: \($0)" } ?? "")
            guard let plan = await attempt(r, { () async throws -> Plan in
                let data = try await self.gateway.fill(Gateway.planForm, tier: .live, system: FigureKit.planRules + "\n\n" + Gateway.askedPlanRules,
                                                       text: text, images: picture.map { [$0.png] } ?? [], cancelled: { r.reader.isClosed })
                guard let plan = Self.picks(data, in: chunk) else { throw Gateway.Refusal.badReply }
                return plan
            }) else { return await say(.failed(refusal), r) }
            guard let p = plan.picks.first else { return await say(plan.dropped.isEmpty ? .nothing(plan.why) : .failed(nil), r) }
            pick = Pick(mechanism: p.mechanism, shape: p.shape, changes: p.changes, opens: captioned ? spot.text : p.opens, spine: spot.spine,
                        offset: spot.offset, length: spot.length,
                        after: captioned ? spot : Self.end(of: chunk, before: (spot.spine, spot.offset)), asked: true, picture: picture?.ref, idea: idea)
            var saved = Self.load(folder, book: r.book)
            saved[key] = Saved(picks: [pick!], why: plan.why, model: await gateway.config.quick, retention: await gateway.config.retention)
            store(saved, book: r.book)
        }
        guard let pick else { return }
        await write(pick, under: key, in: chunk, r, picture: picture?.png)
    }

    /// One planned idea he asks for in Settings.
    private func draw(idea id: String, _ r: Request, in chunks: [Chunk]) async {
        let saved = Self.load(folder, book: r.book)
        guard let (key, pick) = Self.planned(id, in: saved) else { return }
        if saved[key]?.figures.contains(where: { $0.id == id }) == true { return await say(.ready(id: id), r) }
        guard let chunk = chunks.first(where: { $0.holds(spine: pick.spine, offset: pick.offset) }) else { return await say(.failed(nil), r) }
        await write(pick, under: key, in: chunk, r)
    }

    /// Writes a figure he is waiting for and saves what came of it under its plan's key.
    private func write(_ pick: Pick, under key: String, in chunk: Chunk, _ r: Request, picture: Data? = nil) async {
        guard wanted(r) else { return }
        await doing(r.book, .writing(mechanism: pick.mechanism, id: pick.id))
        guard let (figure, problems) = await attempt(r, { try await self.write(pick, in: chunk, level: r.level, for: r.reader, asked: true, live: true, picture: picture) })
        else { return await say(.failed(refusal), r) }
        var saved = Self.load(folder, book: r.book)
        if let figure {
            saved[key]?.figures.append(figure)
            saved[key]?.failed[pick.id] = nil
        } else {
            saved[key]?.failed[pick.id] = problems
            await MainActor.run { Reports.shared.note("figure failed its check", "\(problems.count) problems") }
        }
        store(saved, book: r.book)
        guard figure != nil else { return await say(.failed(nil), r) }
        await MainActor.run { NotificationCenter.default.post(name: .disceFigures, object: r.book) }
        await say(.ready(id: pick.id), r)
    }

    /// Tells the reader's foot what came of what he asked for, while its window is open.
    private func say(_ a: ShowMeStatus.Asked, _ r: Request) async {
        guard !r.reader.isClosed else { return }
        await MainActor.run { ShowMeStatus.shared.asked[r.book] = a }
    }

    /// What came of a section he asked for: its first figure, or why it has none.
    private func sum(_ r: Request, _ chunks: [Chunk]) async {
        let saved = Self.load(folder, book: r.book)
        let plans = chunks.flatMap { c in (Self.earlier(c, in: saved) + [c.key]).compactMap { saved[$0] } }
        let figures = plans.flatMap(\.figures).filter { f in chunks.contains { $0.holds(spine: f.spine, offset: f.offset) } }
        if let first = figures.min(by: { ($0.spine, $0.offset) < ($1.spine, $1.offset) }) { return await say(.ready(id: first.id), r) }
        if stopped != nil || plans.isEmpty || plans.contains(where: { !$0.picks.isEmpty || $0.dropped?.isEmpty == false }) {
            return await say(.failed(refusal), r)
        }
        await say(.nothing(plans.first?.why ?? ""), r)
    }

    /// Why the provider refused, in a few words, when that's what stopped a request.
    private var refusal: String? { stopped == nil ? nil : brief }

    /// Says what is being asked for now, or nothing.
    private func doing(_ book: String, _ work: ShowMeStatus.Work?) async {
        await MainActor.run { ShowMeStatus.shared.now[book] = work.map { .init(work: $0, since: .now) } }
    }

    /// Plans every section in reach not planned yet, a few at once, then writes the picks left nearest his place first,
    /// saving after each so its mark appears at once. A plan takes seconds and a figure minutes, so no plan waits
    /// behind a figure. Stops at the first refusal or failed request, since the next would fail the same way, when he
    /// turns it off, and when the reader's window closes. A request already sent when it closes is kept. A refusal is
    /// said in Settings and at the reader's foot until a request goes through.
    private func write(_ r: Request) async {
        // Cutting the book into sections can mean reading a whole PDF: not for a window that has closed.
        guard !r.reader.isClosed else { return }
        let chunks = r.chunks()
        switch r.asked {
        case .passage(let spot, let picture, let idea)?:
            await say(.drawing, r)
            await draw(spot, picture, idea: idea, r, in: chunks)
            askedMarks[r.book]?.removeAll { $0.id == Self.key(spot, picture: picture?.ref, idea: idea) }
            await showMarks(r.book)
        case .idea(let id)?:
            await say(.drawing, r)
            await draw(idea: id, r, in: chunks)
            askedMarks[r.book]?.removeAll { $0.id == id }
            await showMarks(r.book)
        case .section?:
            await say(.drawing, r)
            await work(r, chunks)
            await sum(r, chunks)
        case nil:
            await work(r, chunks)
        }
    }

    private func work(_ r: Request, _ chunks: [Chunk]) async {
        var saved = Self.load(folder, book: r.book)
        // An older figure with its mark after the sentence its mechanism opens on, before what it asks about, has it
        // moved to the end of its section, which costs nothing.
        var moved = false
        for chunk in chunks {
            for (key, s) in saved {
                for i in s.figures.indices where s.figures[i].after == nil && chunk.holds(spine: s.figures[i].spine, offset: s.figures[i].offset) {
                    saved[key]?.figures[i].after = Self.end(of: chunk)
                    moved = true
                }
            }
        }
        if moved {
            store(saved, book: r.book)
            await MainActor.run { NotificationCenter.default.post(name: .disceFigures, object: r.book) }
        }
        let todo = chunks.filter { saved[$0.key] == nil && Self.earlier($0, in: saved).isEmpty }
        for start in stride(from: 0, to: todo.count, by: Self.planning) {
            guard wanted(r) else { return }
            await doing(r.book, .planning(sections: min(todo.count, start + Self.planning) - start))
            let plans = await withTaskGroup(of: (String, Plan?).self) { group in
                for chunk in todo[start..<min(todo.count, start + Self.planning)] {
                    group.addTask { (chunk.key, await self.planned(chunk, for: r)) }
                }
                var out: [(String, Plan?)] = []
                for await plan in group { out.append(plan) }
                return out
            }
            let model = await gateway.config.careful, retention = await gateway.config.retention
            for case let (key, plan?) in plans {
                saved[key] = Saved(picks: plan.picks, why: plan.why, dropped: plan.dropped, model: model, retention: retention)
            }
            store(saved, book: r.book)
            guard !plans.contains(where: { $0.1 == nil }) else { return }
        }
        await expect(chunks, in: saved, r)
        for chunk in chunks {
            saved = Self.load(folder, book: r.book)
            for key in Self.earlier(chunk, in: saved) + [chunk.key] {
                for pick in saved[key]?.left ?? [] where chunk.holds(spine: pick.spine, offset: pick.offset) {
                    // A figure the window closed on before its rewrite throws, so it is saved neither written nor
                    // failed, and is written when the book is open again. Once he has moved on, the request from his
                    // new place takes over, so no figure is paid for at a place he has left.
                    guard wanted(r) else { return }
                    if r.asked == nil {
                        guard latest[r.book] == nil else { return }
                        // What he asks for goes first; this takes up again after it.
                        guard asked[r.book]?.isEmpty != false else { latest[r.book] = r; return }
                    }
                    await doing(r.book, .writing(mechanism: pick.mechanism, id: pick.id))
                    guard let written = await attempt(r, { try await self.write(pick, in: chunk, level: r.level, for: r.reader, asked: r.asked != nil, live: r.asked != nil) }) else {
                        // Refused or failed, so nothing is being written now.
                        return await expect([], in: saved, r)
                    }
                    let (figure, problems) = written
                    saved = Self.load(folder, book: r.book)
                    if let figure { saved[key]?.figures.append(figure) } else {
                        saved[key]?.failed[pick.id] = problems
                        // How many problems, not what they say: the check quotes the figure, which quotes the book.
                        await MainActor.run { Reports.shared.note("figure failed its check", "\(problems.count) problems") }
                    }
                    store(saved, book: r.book)
                    if figure != nil { await MainActor.run { NotificationCenter.default.post(name: .disceFigures, object: r.book) } }
                    await expect(chunks, in: saved, r)
                }
            }
        }
    }

    /// The plans another cut of the book made for this section's text (older PDF sections were cut at page breaks).
    /// They stand, so nothing is planned, or paid for, twice, and their picks still to write are written with this
    /// section's.
    nonisolated static func earlier(_ chunk: Chunk, in saved: [String: Saved]) -> [String] {
        saved.compactMap { key, s in key != chunk.key && !key.hasPrefix("asked:") && s.picks.contains { chunk.holds(spine: $0.spine, offset: $0.offset) } ? key : nil }
    }

    /// One section's plan, or nil when Show Me is off, the window has closed, or the request failed.
    private func planned(_ chunk: Chunk, for r: Request) async -> Plan? {
        guard wanted(r) else { return nil }
        return await attempt(r) { try await self.plan(chunk, for: r.reader) }
    }

    /// Why the last request was refused, until one goes through. A window closing isn't a refusal.
    private(set) var stopped: String?
    private var brief: String?

    private func attempt<T: Sendable>(_ r: Request, _ request: () async throws -> T) async -> T? {
        do {
            let result = try await patiently(r, request)
            if stopped != nil { stopped = nil; await MainActor.run { ShowMeStatus.shared.stop = nil } }
            return result
        } catch {
            guard !r.reader.isClosed, !(error is CancellationError) else { return nil }
            let stop = ShowMeStatus.Stop(book: r.book, why: Gateway.reason(error), brief: Gateway.brief(error), at: .now, passing: error is URLError)
            stopped = stop.why
            brief = stop.brief
            await MainActor.run { ShowMeStatus.shared.stop = stop }
            return nil
        }
    }

    /// A request that never got through costs nothing, so it is tried again after each wait. One cut off part way may
    /// have been paid for, so it is tried only once more.
    private func patiently<T: Sendable>(_ r: Request, _ request: () async throws -> T) async throws -> T {
        var left = waits[...]
        while true {
            do { return try await request() } catch let error as URLError {
                guard let wait = left.popFirst(), !r.reader.isClosed else { throw error }
                if [.networkConnectionLost, .timedOut].contains(error.code) { left = [] }
                try await Task.sleep(for: wait)
                guard wanted(r) else { throw error }
            }
        }
    }

    private func store(_ saved: [String: Saved], book: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: Self.file(folder, book: book), options: .atomic)
        Task { @MainActor in ShowMeStatus.shared.saves += 1 }
    }

    /// A section's picks, what the model gave for its call, and each pick dropped with why. A reply that doesn't fill
    /// in the form throws, so the section is planned again rather than saved as having nothing to show.
    func plan(_ chunk: Chunk, for reader: Closing = Closing()) async throws -> Plan {
        let data = try await gateway.fill(Gateway.planForm, tier: .ahead, system: FigureKit.planRules, text: "Section: \(chunk.section)\n\n\(chunk.text)",
                                          cancelled: { reader.isClosed })
        guard let plan = Self.picks(data, in: chunk) else { throw Gateway.Refusal.badReply }
        return plan
    }

    /// A planned figure written, quoted and run: the figure when the check passed, or what the check found. A figure
    /// that fails goes back once with what failed, since most failures are a crowded spot or a long sentence that a
    /// rewrite fixes, and throwing the figure away would waste the long request that wrote it.
    /// `asked` when he asked for it himself, so its rewrite doesn't wait on Show Me being on; `picture` is the book's
    /// own figure he asked about. With `live` he is waiting for it, so the quick model writes it, thinking less: about
    /// a minute, where the careful one takes three.
    func write(_ p: Pick, in chunk: Chunk, level: Int, for reader: Closing = Closing(), asked: Bool = false,
               live: Bool = false, picture: Data? = nil) async throws -> (ShowMe?, [String]) {
        let text = Self.brief(p, in: chunk, level: level) + (picture == nil ? "" : "\n\n" + Gateway.pictureRules)
        let images = picture.map { [$0] } ?? []
        struct Filled: Decodable { let title: String; let quote: String; let script: String }
        var data = try await gateway.fill(Gateway.figureForm, tier: live ? .live : .ahead, system: FigureKit.writeRules, text: text, tokens: Self.tokens, effort: live ? "medium" : nil, reused: true, images: images,
                                          cancelled: { reader.isClosed })
        guard var f = try? JSONDecoder().decode(Filled.self, from: data) else { return (nil, ["The reply wasn't a figure."]) }
        var problems = await FigureCheck.problems(f.script)
        if !problems.isEmpty {
            // The window closed while the figure was being written: no rewrite, and the figure is left to try again,
            // even if Show Me was turned off too.
            if reader.isClosed { throw CancellationError() }
            guard asked || isOn() else { return (nil, problems) }
            let fix = """
                You wrote this figure for it before:

                ```js
                \(f.script)
                ```

                Disce's check found:

                \(problems.map { "- \($0)" }.joined(separator: "\n"))

                Write the figure again with each of these fixed, keeping what works.
                """
            data = try await gateway.fill(Gateway.figureForm, tier: live ? .live : .ahead, system: FigureKit.writeRules, text: text, own: fix, tokens: Self.tokens, effort: live ? "medium" : nil, reused: true, images: images,
                                          cancelled: { reader.isClosed })
            guard let again = try? JSONDecoder().decode(Filled.self, from: data) else { return (nil, problems) }
            f = again
            problems = await FigureCheck.problems(f.script)
        }
        guard problems.isEmpty else { return (nil, problems) }
        // The book's sentence as the book has it, found in the section; failing that, the one the mechanism opens on.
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
                       offset: p.offset, length: p.length, after: p.after ?? Self.end(of: chunk),
                       quote: quote, quoteSpine: at.0, quoteOffset: at.1, page: page,
                       section: chunk.section, level: level, script: f.script), [])
    }

    /// The look-back. The writer lays a figure out by its numbers without seeing it, and its captions are where that
    /// shows: about one figure in four has a caption naming a count or state its picture doesn't show. So once a
    /// figure has passed the check, the writer gets two pictures of it, at the question and at the end, with the
    /// captions, and fixes what disagrees. A fix that fails the check is dropped and the figure kept as it was.
    /// Returns the figure to keep and what the writer found. Only the figure eval runs it: it goes into `write(_ r:)`
    /// once a full run shows it pays for its cost, about 45% more per figure.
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
                                                  own: own, tokens: Self.tokens, reused: true, images: shots.pictures),
              let looked = try? JSONDecoder().decode(Looked.self, from: data)
        else { return (show, []) }
        guard !looked.mismatches.isEmpty, !looked.script.isEmpty, await FigureCheck.problems(looked.script).isEmpty else { return (show, looked.mismatches) }
        var fixed = show
        fixed.script = looked.script
        return (fixed, looked.mismatches)
    }

    /// What a figure is written from: the pick, the learner's level and the section.
    nonisolated static func brief(_ p: Pick, in chunk: Chunk, level: Int) -> String {
        // What Ask offered is the mechanism then: the planner's name for it is often wider, and the words he asked about
        // can be about its opposite.
        let start = p.idea.map { """
            Disce offered to show him \($0), and he said yes. The run after his answer is where he sees exactly that \
            happen, so the question asks what happens in that case, and the title names it. The opposite case is only \
            for what he tries afterwards.
            """ } ?? "The text starts on it at: \(p.opens)"
        return """
        Section: \(chunk.section)
        The learner's level: \(level)
        The mechanism: \(p.idea ?? p.mechanism)
        Shape: \(p.shape)
        What the learner changes: \(p.changes)
        \(start)

        The section:

        \(chunk.text)
        """
    }

    /// The model's picks that code can stand behind: at most two, each with a shape and an opening sentence found in
    /// one passage of the section, which names the figure. Its mark goes after the sentence the model says the
    /// explanation ends on, found at or after the opening one; failing that, after the section's last sentence, since
    /// a mark too late costs a moment and one too early asks about what he hasn't read yet. Each one left out is noted
    /// with why. Nil when the reply doesn't fill in the form.
    nonisolated static func picks(_ data: Data, in chunk: Chunk) -> Plan? {
        struct Filled: Decodable {
            struct Item: Decodable { let mechanism: String; let opens: String; let after: String?; let shape: String; let changes: String }
            let figures: [Item]
            let why: String?
        }
        guard let filled = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        var out: [Pick] = [], dropped: [String] = []
        for (i, f) in filled.figures.enumerated() {
            let mechanism = squash(f.mechanism)
            guard i < 2 else { dropped.append("\(mechanism): a third pick, and a section gets two at most"); continue }
            guard !mechanism.isEmpty, ["timed", "stepped"].contains(f.shape) else {
                dropped.append("\(mechanism.isEmpty ? "(no mechanism)" : mechanism): no mechanism, or a shape that\u{2019}s neither timed nor stepped")
                continue
            }
            guard let (p, r) = chunk.passages.lazy.compactMap({ p in Grounding.locate(f.opens, in: p.text).map { (p, $0) } }).first else {
                dropped.append("\(mechanism): its opening sentence isn\u{2019}t in the section: \u{201C}\(squash(f.opens))\u{201D}")
                continue
            }
            let start = (p.spine, p.start + r.location)
            let after = f.after.flatMap { a in
                chunk.passages.lazy.compactMap { q -> ShowMe.Spot? in
                    guard let s = Grounding.locate(a, in: q.text), (q.spine, q.start + s.location) >= start else { return nil }
                    return ShowMe.Spot(text: (q.text as NSString).substring(with: s), spine: q.spine, offset: q.start + s.location, length: s.length)
                }.first
            }
            let pick = Pick(mechanism: mechanism, shape: f.shape, changes: squash(f.changes),
                            opens: squash((p.text as NSString).substring(with: r)), spine: p.spine, offset: start.1, length: r.length,
                            after: after ?? end(of: chunk))
            if !out.contains(where: { $0.id == pick.id }) { out.append(pick) }
        }
        return Plan(picks: out, why: squash(filled.why ?? ""), dropped: dropped)
    }

    /// The section's last sentence, where a mark goes when the model's own end isn't found; or the last one before a
    /// place, for a figure with no caption to go after.
    nonisolated static func end(of chunk: Chunk, before place: (spine: Int, offset: Int)? = nil) -> ShowMe.Spot? {
        guard let p = place == nil ? chunk.passages.last : chunk.passages.last(where: { ($0.spine, $0.start) < place! }) else { return nil }
        var text = p.text as NSString
        if let place, place.spine == p.spine { text = text.substring(to: min(text.length, place.offset - p.start)) as NSString }
        var last: NSRange?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.bySentences, .reverse]) { s, r, _, stop in
            if s?.contains(where: { !$0.isWhitespace }) == true { last = r; stop.pointee = true }
        }
        guard let last else { return nil }
        let sentence = text.substring(with: last), trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = (sentence as NSString).range(of: trimmed).location
        return ShowMe.Spot(text: trimmed, spine: p.spine, offset: p.start + last.location + lead, length: (trimmed as NSString).length)
    }
}

extension Gateway {
    /// Added to the plan's rules when he selected words and asked to be shown them: his choice stands in for the
    /// question of what the section is built around.
    nonisolated static let askedPlanRules = """
        This time the learner selected the words under THE LEARNER'S WORDS and asked to be shown them. Pick the one \
        mechanism those words are about, even when it is a side example or a detail of the section, and even when the \
        section is a survey. Use the rest of the section to get it right. A comparison or a calculation counts when \
        changing one value in it changes a result. Return exactly one pick, or none only when nothing in his words can \
        be run or changed, such as a name, a date or an opinion. "opens" and "after" are still copied from the section. \
        When there is none, "why" is one short, plain sentence to him saying why, at most 15 words.
        When THE LEARNER'S FIGURE comes instead, he pointed at one of the book's own figures, the picture above, and \
        wants to understand what it is there to teach. Pick the idea a reader should take from it, read from what is \
        drawn in it (its parts, labels, arrows and axes) and from what the section says about it, and name that idea \
        as the mechanism, not the drawing: for a diagram of a network's layers, how each layer turns the numbers it \
        gets into the ones it passes on, not the layers themselves. Prefer "stepped", so he walks through it at his \
        own pace. A chart counts when moving along it, or changing what it plots, shows why it has its shape. None \
        only for a photo, a logo or a plain list.
        When THE IDEA TO SHOW HIM comes too, Disce answered his question about those words or that figure, offered to \
        show him this, and he said yes. It settles which idea to pick: pick that one, from what the section says of it.
        """

    /// Added to a figure's brief when it brings one of the book's own figures to life.
    nonisolated static let pictureRules = """
        The picture above is the book's own figure the learner pointed at. He can already see it on the page, so \
        redrawing it, or lighting its parts in turn, teaches him nothing. Walk him through the idea it stands for: \
        open on its parts, their names and how they are laid out, so he recognises it, then go inside them and show \
        what the picture can't, with real values he can follow from one step to the next, such as the numbers one \
        layer hands the next. Each step's caption says what just happened and why. Leave out any of its parts the idea \
        doesn't need. Use its numbers when it has them. Don't guess at a label you can't read. The question can't be \
        answered by looking at the book's figure: it asks what the model does when something in it changes.
        """

    nonisolated static let planForm = Form(name: "figures", description: "The mechanism the section is about, if it has one to run.",
                                           schema: Data("""
        {"type": "object", "required": ["figures", "why"], "additionalProperties": false,
         "properties": {"figures": {"type": "array", "items": {
           "type": "object", "required": ["mechanism", "opens", "after", "shape", "changes"], "additionalProperties": false,
           "properties": {
             "mechanism": {"type": "string", "description": "What the figure shows, in at most eight words."},
             "opens": {"type": "string", "description": "The first sentence of the paragraph where the mechanism starts, copied exactly."},
             "after": {"type": "string", "description": "The sentence the explanation of the mechanism ends on, copied exactly: the mark goes after it."},
             "shape": {"type": "string", "enum": ["timed", "stepped"]},
             "changes": {"type": "string", "description": "The value the learner changes, and what it changes."}}}},
           "why": {"type": "string", "description": "One sentence: what the section is built around, and why that gets a figure or none."}}}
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
