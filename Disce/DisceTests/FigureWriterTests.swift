import Foundation
import Synchronization
import Testing
@testable import BookKit
@testable import Disce

/// Stands in for the network: passes the account check, then answers each message with the next of `replies`. It tells
/// `onCheck` when the account is being checked and `onMessage` how many messages have been sent, so a test can close
/// the reader while a request is out.
private actor Scripted: Transport {
    private var replies: [Data]
    private var onMessage: @Sendable (Int) async -> Void
    private let onCheck: @Sendable () -> Void
    private(set) var messages = 0

    init(_ replies: [Data], onCheck: @escaping @Sendable () -> Void = {}, onMessage: @escaping @Sendable (Int) async -> Void = { _ in }) {
        self.replies = replies
        self.onCheck = onCheck
        self.onMessage = onMessage
    }

    func whenSent(_ hook: @escaping @Sendable (Int) async -> Void) { onMessage = hook }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["anthropic-organization-id": "org-zdr"])!
        guard request.url!.path != "/v1/models" else {
            onCheck()
            return (try JSONSerialization.data(withJSONObject: ["data": []]), response)
        }
        messages += 1
        await onMessage(messages)
        let text = String(decoding: replies.isEmpty ? Data("{}".utf8) : replies.removeFirst(), as: UTF8.self)
        return (try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": text]]]), response)
    }
}

/// Stands in for the network by what each request asks: a plan picks the mechanism at the first of `opens` its section
/// holds, and nothing in a section that holds none; a figure comes back as `figure`. Keeps the order the plans and
/// figures were asked for in, and tells `onFigure` each time a figure is asked for.
private actor Routed: Transport {
    private let opens: [String]
    private let figure: Data
    private var onFigure: @Sendable (Int) async -> Void = { _ in }
    private(set) var asked: [String] = []
    private(set) var pictures = 0
    private(set) var plans: [String] = []
    private(set) var briefs: [String] = []

    init(opens: [String], figure: Data) {
        self.opens = opens
        self.figure = figure
    }

    func whenFigure(_ hook: @escaping @Sendable (Int) async -> Void) { onFigure = hook }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["anthropic-organization-id": "org-zdr"])!
        guard request.url!.path != "/v1/models" else { return (try JSONSerialization.data(withJSONObject: ["data": []]), response) }
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        if body.contains("image/png") || body.contains("image\\/png") { pictures += 1 }
        let text: Data
        if body.contains(FigureKit.planRules.prefix(60)) {
            asked.append("plan")
            plans.append(body)
            let picks: [[String: Any]] = opens.first(where: body.contains).map {
                [["mechanism": "The mechanism", "opens": $0, "after": $0, "shape": "stepped", "changes": "When it happens"]]
            } ?? []
            text = try JSONSerialization.data(withJSONObject: ["figures": picks, "why": "seen"])
        } else {
            asked.append("figure")
            briefs.append(body)
            await onFigure(asked.count { $0 == "figure" })
            text = figure
        }
        return (try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": String(decoding: text, as: UTF8.self)]]]), response)
    }
}

/// Closing a reader window stops Show Me asking for more figures for it, whatever the writer is doing at the time.
@MainActor struct FigureWriterTests {
    private nonisolated static let opens = "When a loss is detected, the sender halves its congestion window."
    private nonisolated static let section = [
        Passage(spine: 4, start: 0, text: "TCP\u{2019}s sender watches for loss. " + opens + " It then grows the window again, "
                + "one segment per round trip, until the next loss. The rate traces a saw: a slow climb, then a sudden drop.",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "264"),
        Passage(spine: 4, start: 300, text: "Nothing else about the connection changes while this goes on, and the receiver "
                + "never learns the window's size: only the sender keeps it.",
                chapter: "3.7 TCP Congestion Control", chapterKey: 9, page: "265"),
    ]

    /// The section after, and the sentence its mechanism opens on.
    private nonisolated static let next: (Passage, String) = {
        let opens = "Newer ones fold the handshake into the first round trip."
        return (Passage(spine: 5, start: 0, text: "Transport protocols keep changing. " + opens + " They carry several streams over "
                        + "one connection, so one lost packet no longer holds up every stream behind it, and the sender can still "
                        + "pace itself to the path.",
                        chapter: "3.8 Evolution of Transport-Layer Functionality", chapterKey: 10, page: "270"), opens)
    }()

    /// One pick planned, then a figure the check fails (its title is too long), so the writer would ask for a rewrite.
    private static func replies() -> [Data] {
        let broken = FigureKit.example("caravan")
            .replacingOccurrences(of: "title: 'The caravan',", with: "title: 'The caravan of ten cars on the road',")
        let replies: [[String: Any]] = [
            ["figures": [["mechanism": "Halving on loss", "opens": opens, "shape": "stepped", "changes": "When a loss happens"]]],
            ["title": "Halving on loss", "quote": opens, "script": broken],
            ["title": "Halving on loss", "quote": opens, "script": broken],
        ]
        return replies.map { try! JSONSerialization.data(withJSONObject: $0) }
    }

    private static func writer(_ transport: Scripted, isOn: @escaping @Sendable () -> Bool = { true }) -> (FigureWriter, URL) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        return (FigureWriter(gateway: gateway, folder: folder, isOn: isOn), folder)
    }

    @Test func `an open reader plans, writes, and rewrites a figure that fails the check`() async throws {
        let transport = Scripted(Self.replies())
        let (writer, folder) = Self.writer(transport)
        let reader = FigureWriter.Closing()
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 3)
        let saved = try #require(FigureWriter.load(folder, book: "b").values.first)
        #expect(saved.picks.count == 1 && saved.left.isEmpty && saved.failed.count == 1)
    }

    @Test func `closing while the book is being cut into sections sends nothing`() async {
        let transport = Scripted(Self.replies())
        let (writer, folder) = Self.writer(transport)
        let reader = FigureWriter.Closing()
        // The window closes while the writer is busy cutting the book, before it has asked for anything.
        await writer.prepare(.init(book: "b", level: 1, reader: reader) {
            reader.close()
            return Chunk.cut(Self.section)
        })

        #expect(await transport.messages == 0)
        #expect(FigureWriter.load(folder, book: "b").isEmpty)
    }

    @Test func `closing while a figure is being written sends no rewrite, and leaves the figure to write again`() async throws {
        let reader = FigureWriter.Closing()
        // The window closes once the figure's request is out.
        let transport = Scripted(Self.replies(), onMessage: { if $0 == 2 { reader.close() } })
        let (writer, folder) = Self.writer(transport)
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 2)
        let saved = try #require(FigureWriter.load(folder, book: "b").values.first)
        #expect(saved.figures.isEmpty && saved.failed.isEmpty && saved.left.count == 1)
    }

    @Test func `a reader closed before it asks sends nothing`() async {
        let transport = Scripted(Self.replies())
        let (writer, _) = Self.writer(transport)
        let reader = FigureWriter.Closing()
        reader.close()
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })
        #expect(await transport.messages == 0)
    }

    @Test func `closing while the account is checked sends no book text`() async {
        let reader = FigureWriter.Closing()
        let transport = Scripted(Self.replies(), onCheck: { reader.close() })
        let (writer, folder) = Self.writer(transport)
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 0)
        #expect(FigureWriter.load(folder, book: "b").isEmpty)
    }

    @Test func `closing and then turning Show Me off while a figure is written still leaves it to write again`() async throws {
        let reader = FigureWriter.Closing(), on = Mutex(true)
        let transport = Scripted(Self.replies(), onMessage: { if $0 == 2 { reader.close(); on.withLock { $0 = false } } })
        let (writer, folder) = Self.writer(transport, isOn: { on.withLock { $0 } })
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 2)
        let saved = try #require(FigureWriter.load(folder, book: "b").values.first)
        #expect(saved.figures.isEmpty && saved.failed.isEmpty && saved.left.count == 1)
    }

    /// A plan takes seconds and a figure minutes: every section in reach is planned before any figure is written, so
    /// the next section's plan never waits behind this one's figure.
    @Test func `every section is planned before a figure is written`() async throws {
        let transport = Routed(opens: [Self.opens], figure: try #require(Self.replies().dropFirst().first))
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        await FigureWriter(gateway: gateway, folder: folder, isOn: { true })
            .prepare(.init(book: "b", level: 1, reader: FigureWriter.Closing()) { Chunk.cut(Self.section + [Self.next.0]) })

        // The figure fails the check and is rewritten once.
        #expect(await transport.asked == ["plan", "plan", "figure", "figure"])
        #expect(FigureWriter.load(folder, book: "b").count == 2)
    }

    /// Once he has moved on, the figure being written is kept, and the rest are written from his new place: none is
    /// paid for at a place he has left.
    @Test func `a reader who moves on gets figures from his new place, not the rest of the old one`() async throws {
        let far = Passage(spine: 20, start: 0, text: "Routers forward on the longest matching prefix. " + Self.next.1 + " A packet "
                          + "whose address matches several entries in the table goes out the interface of the most specific one, "
                          + "so a small block carved out of a larger one can be sent somewhere else.",
                          chapter: "4.3 The Internet Protocol", chapterKey: 20, page: "330")
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Routed(opens: [Self.opens, Self.next.1], figure: figure)
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = FigureWriter(gateway: gateway, folder: folder, isOn: { true }), reader = FigureWriter.Closing()
        // While the first figure is written, he jumps ahead to section 4.3.
        await transport.whenFigure { n in
            guard n == 1 else { return }
            await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut([far]) })
        }
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section + [Self.next.0]) })

        #expect(await transport.asked == ["plan", "plan", "figure", "plan", "figure"])
        let saved = FigureWriter.load(folder, book: "b")
        #expect(saved.values.map(\.figures.count).reduce(0, +) == 2)
        #expect(saved["5:0"]?.left.count == 1)
    }

    /// A plan saved when PDF sections were cut at page breaks is kept, so nothing is paid for twice.
    @Test func `a plan from the old page cut is kept, its figure moves to the section's end, and its last pick is written`() async throws {
        let text = Self.section[0].text as NSString
        func pick(_ sentence: String) -> FigureWriter.Pick {
            let r = text.range(of: sentence)
            return FigureWriter.Pick(mechanism: sentence, shape: "stepped", changes: "x", opens: sentence, spine: 4, offset: r.location, length: r.length)
        }
        let written = pick(Self.opens), left = pick("It then grows the window again, one segment per round trip, until the next loss.")
        let figure = ShowMe(id: written.id, title: "Halving on loss", mechanism: written.mechanism, opens: written.opens, spine: 4,
                            offset: written.offset, length: written.length, quote: written.opens, quoteSpine: 4,
                            quoteOffset: written.offset, page: "264", section: "3.7", level: 1, script: FigureKit.example("caravan"))
        let broken = try #require(Self.replies().dropFirst().first)
        let transport = Scripted([broken, broken])
        let (writer, folder) = Self.writer(transport)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(["old": FigureWriter.Saved(picks: [written, left], figures: [figure], model: "m", retention: "zdr")])
            .write(to: FigureWriter.file(folder, book: "b"))
        await writer.prepare(.init(book: "b", level: 1, reader: FigureWriter.Closing()) { Chunk.cut(Self.section) })

        // The pick written and rewritten, with no new plan.
        #expect(await transport.messages == 2)
        let saved = FigureWriter.load(folder, book: "b")
        #expect(saved.keys.sorted() == ["old"])
        let kept = try #require(saved["old"])
        #expect(kept.failed.keys.sorted() == [left.id])
        let mark = try #require(kept.figures.first?.mark)
        #expect(mark.spine == 4 && mark.offset == Self.section[1].start)
    }

    @Test func `a request waiting behind one the window closed on never cuts the book`() async {
        let reader = FigureWriter.Closing(), cuts = Mutex(0)
        let transport = Scripted(Self.replies())
        let (writer, _) = Self.writer(transport)
        // While the first request's plan is out, he reads on (a second request waits behind it), then closes the window.
        await transport.whenSent { n in
            guard n == 1 else { return }
            await writer.prepare(.init(book: "b", level: 1, reader: reader) {
                cuts.withLock { $0 += 1 }
                return Chunk.cut(Self.section)
            })
            reader.close()
        }
        await writer.prepare(.init(book: "b", level: 1, reader: reader) { Chunk.cut(Self.section) })

        #expect(await transport.messages == 1)
        #expect(cuts.withLock { $0 } == 0)
    }

    /// Fails as the connection does, `codes` in order, then answers.
    private actor Flaky: Transport {
        private var codes: [URLError.Code]
        private let then: Routed
        private(set) var tries = 0
        init(_ codes: [URLError.Code], then: Routed) { self.codes = codes; self.then = then }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            guard request.url!.path != "/v1/models" else { return try await then.send(request) }
            tries += 1
            guard codes.isEmpty else { throw URLError(codes.removeFirst()) }
            return try await then.send(request)
        }
    }

    /// Offline requests cost nothing, so both waits are used; one cut off may have been paid for, so it goes once more.
    @Test(arguments: [([.notConnectedToInternet, .cannotFindHost], 4, true), ([.networkConnectionLost], 3, true),
                      ([.networkConnectionLost, .networkConnectionLost], 2, false)] as [([URLError.Code], Int, Bool)])
    func `a dropped connection is tried again before Show Me stops`(codes: [URLError.Code], tries: Int, drawn: Bool) async throws {
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Flaky(codes, then: Routed(opens: [Self.opens], figure: figure))
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = FigureWriter(gateway: gateway, folder: folder, isOn: { true }, waits: [.zero, .zero])
        await writer.prepare(.init(book: "b", level: 1, reader: .init()) { Chunk.cut(Self.section) })
        #expect(await transport.tries == tries)
        #expect(FigureWriter.figures(folder, book: "b").isEmpty != drawn)
    }

    /// He selected the words and asked: they are drawn with Show Me off, once, and the section's own plan is untouched.
    @Test func `words he asks for are drawn with Show Me off, once, and marked where they end`() async throws {
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Routed(opens: [Self.opens], figure: figure)
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), on = Mutex(false)
        let writer = FigureWriter(gateway: gateway, folder: folder, isOn: { on.withLock { $0 } }), reader = FigureWriter.Closing()
        let words = "one segment per round trip", at = (Self.section[0].text as NSString).range(of: words)
        let spot = ShowMe.Spot(text: words, spine: 4, offset: at.location, length: at.length), book = UUID().uuidString
        let ask = FigureWriter.Request(book: book, level: 1, reader: reader, asked: .passage(spot)) { Chunk.cut(Self.section + [Self.next.0]) }
        // While it is drawn, the page has a greyed mark where the figure's own will be, and none after.
        let coming = Mutex<[ShowMeStatus.Coming]>([])
        await transport.whenFigure { _ in
            let now = await MainActor.run { ShowMeStatus.shared.coming[book] ?? [] }
            coming.withLock { $0 = now }
        }
        await writer.prepare(ask)
        #expect(ShowMeStatus.shared.coming[book] == nil)
        #expect(await transport.asked == ["plan", "figure"])
        let drawn = try #require(FigureWriter.figures(folder, book: book).first)
        #expect(drawn.mark == spot)
        #expect(coming.withLock { $0 } == [.init(id: drawn.id, mark: spot)])
        #expect(ShowMeStatus.shared.asked[book] == .ready(id: drawn.id))

        await writer.prepare(ask)
        #expect(await transport.asked == ["plan", "figure"])

        // Turned on later, the section still gets a plan and figure of its own.
        on.withLock { $0 = true }
        await writer.prepare(.init(book: book, level: 1, reader: reader) { Chunk.cut(Self.section) })
        #expect(await transport.asked == ["plan", "figure", "plan", "figure"])
        #expect(Set(FigureWriter.figures(folder, book: book).map(\.id)).count == 2)
    }

    /// Two things Ask offered to show about the same words, and the words themselves, are three figures: none opens in
    /// another's place, and each is planned and written for what was offered.
    @Test func `each idea Ask offers on the same words is a figure of its own`() async throws {
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Routed(opens: [Self.opens], figure: figure), book = UUID().uuidString
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = FigureWriter(gateway: gateway, folder: folder, isOn: { false })
        let words = "one segment per round trip", at = (Self.section[0].text as NSString).range(of: words)
        let spot = ShowMe.Spot(text: words, spine: 4, offset: at.location, length: at.length)
        let ideas = [nil, "how the window grows", "how a loss halves it", "how the window grows"]
        for idea in ideas {
            await writer.prepare(.init(book: book, level: 1, reader: .init(), asked: .passage(spot, idea: idea)) { Chunk.cut(Self.section) })
            // The id the reader looks for to open it.
            #expect(ShowMeStatus.shared.asked[book] == .ready(id: FigureWriter.key(spot, picture: nil, idea: idea)))
        }
        #expect(await transport.asked == ["plan", "figure", "plan", "figure", "plan", "figure"])
        #expect(await transport.plans.map { p in ideas.dropFirst().first { p.contains("THE IDEA TO SHOW HIM: \($0!)") } ?? nil }
            == [nil, "how the window grows", "how a loss halves it"])
        #expect(await transport.briefs.map { p in ideas.dropFirst().first { p.contains("offered to show him \($0!),") } ?? nil }
            == [nil, "how the window grows", "how a loss halves it"])
        #expect(FigureWriter.figures(folder, book: book).count == 3)
        #expect(ShowMeStatus.shared.coming[book] == nil)
    }

    /// Planned, then left when he read on: asked for by name it is drawn from its plan, not planned or paid for again.
    @Test func `an idea he read past is drawn when he asks for it`() async throws {
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Routed(opens: [Self.opens], figure: figure), book = UUID().uuidString
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let writer = FigureWriter(gateway: gateway, folder: folder, isOn: { false })
        let chunk = try #require(Chunk.cut(Self.section).first)
        let pick = try #require(try await writer.plan(chunk).picks.first)
        let plan = FigureWriter.Saved(picks: [pick], failed: [pick.id: ["crowded"]], model: "m", retention: "zero")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([chunk.key: plan]).write(to: FigureWriter.file(folder, book: book))

        await writer.prepare(.init(book: book, level: 1, reader: .init(), asked: .idea(pick.id)) { Chunk.cut(Self.section) })
        #expect(await transport.asked == ["plan", "figure"])
        #expect(FigureWriter.figures(folder, book: book).map(\.id) == [pick.id])
        #expect(FigureWriter.load(folder, book: book)[chunk.key]?.failed.isEmpty == true)
        #expect(ShowMeStatus.shared.coming[book] == nil)
    }

    @Test func `the wait for a figure counts the ones before it, less what the one being written has had`() {
        let spot = ShowMe.Spot(text: "", spine: 0, offset: 0, length: 0), t = Date()
        let coming = [("a", 60.0), ("b", 180), ("c", 180)].map { ShowMeStatus.Coming(id: $0.0, mark: spot, seconds: $0.1) }
        let now = ShowMeStatus.Now(work: .writing(mechanism: "", id: "b"), since: t.addingTimeInterval(-100))
        func wait(_ id: String, _ now: ShowMeStatus.Now?) -> Double? { ShowMeStatus.wait(for: id, in: coming, now: now, at: t) }
        // b is out already, so a, though he asked for it, comes after it.
        #expect(wait("b", now) == 80 && wait("a", now) == 140 && wait("c", now) == 320)
        #expect(wait("c", nil) == 420 && wait("gone", now) == nil)
    }

    /// One of the book's own figures, with no caption: the model sees it both times, and its mark goes after the
    /// sentence before it, not after a word \u{201C}Figure\u{201D} the book doesn't have.
    @Test func `a figure of the book he asks for goes with its picture, marked where it sits`() async throws {
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Routed(opens: [Self.opens], figure: figure)
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), book = UUID().uuidString
        let writer = FigureWriter(gateway: gateway, folder: folder, isOn: { false }), reader = FigureWriter.Closing()
        let place = NSMaxRange((Self.section[0].text as NSString).range(of: Self.opens))
        for ref in ["images/a.png", "images/b.png"] {
            await writer.prepare(.init(book: book, level: 1, reader: reader, asked: .passage(
                .init(text: "Figure", spine: 4, offset: place, length: 0), .init(ref: ref, png: Data("a picture".utf8)))) { Chunk.cut(Self.section) })
        }
        #expect(await transport.asked == ["plan", "figure", "plan", "figure"])
        #expect(await transport.pictures == 4)
        let drawn = FigureWriter.figures(folder, book: book)
        #expect(Set(drawn.map(\.id)).count == 2)
        #expect(drawn.allSatisfy { $0.mark.text == Self.opens })
    }

    @Test func `words with nothing to run say why, and one section asked for writes only that section`() async throws {
        let figure = try JSONSerialization.data(withJSONObject: ["title": "The mechanism", "quote": Self.opens, "script": FigureKit.example("caravan")])
        let transport = Routed(opens: [Self.opens], figure: figure)
        let gateway = Gateway(config: ModelConfig(key: "sk-test", zeroRetentionOrg: "org-zdr"), transport: transport)
        let writer = FigureWriter(gateway: gateway, folder: URL.temporaryDirectory.appending(path: UUID().uuidString), isOn: { false })
        let reader = FigureWriter.Closing(), book = UUID().uuidString
        let spot = ShowMe.Spot(text: "Transport protocols", spine: 5, offset: 0, length: 19)
        await writer.prepare(.init(book: book, level: 1, reader: reader, asked: .passage(spot)) { Chunk.cut([Self.next.0]) })
        #expect(ShowMeStatus.shared.asked[book] == .nothing("seen"))
        #expect(await transport.asked == ["plan"])
        await writer.prepare(.init(book: book, level: 1, reader: reader, asked: .section) { Chunk.cut(Self.section) })
        #expect(await transport.asked == ["plan", "plan", "figure"])
        guard case .ready? = ShowMeStatus.shared.asked[book] else { Issue.record("not ready"); return }
    }
}
