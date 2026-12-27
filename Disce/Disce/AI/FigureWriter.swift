import BookKit
import Foundation
import Synchronization

/// The book Show Me's requests are for, carried with the writer's work so the gateway can count them against it.
nonisolated enum ShowMeBook {
    @TaskLocal static var id: String?
}

/// Writes the Show Me figures he asks for: the model picks the mechanism his words or section are about, writes its
/// figure at his level, and code runs the figure before it's kept. Each is planned and written once, so asking again
/// costs nothing more.
actor FigureWriter {
    @MainActor static let shared = FigureWriter(gateway: .shared, folder: Library.shared.root.appending(path: "Figures"))

    /// Sections planned at once, when he asks for a chapter: a plan takes about four seconds.
    nonisolated static let planning = 4

    /// A figure is about 4,000 tokens of script after about 15,000 of thinking, and the thinking counts towards the
    /// limit: 12,000 can run out before the script begins.
    nonisolated static let tokens = 32_000

    private let gateway: Gateway
    let folder: URL
    /// How long to wait before trying again when the connection fails.
    private let waits: [Duration]
    /// What he asked for in each book, oldest first.
    private var asked: [String: [Request]] = [:]
    private var running: Set<String> = []
    /// The marks still to come: for the words he asked about, and for the sections being written.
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

    init(gateway: Gateway, folder: URL, waits: [Duration] = [.seconds(5), .seconds(30)]) {
        self.gateway = gateway
        self.folder = folder
        self.waits = waits
    }

    nonisolated struct Request: Sendable {
        let book: String
        let level: Int
        /// The reader window asking: once it closes, nothing more is asked for it.
        let reader: Closing
        /// What he asked for.
        let asked: Asked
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
    nonisolated struct Pick: Codable, Hashable, Sendable, Placed {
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
        JSONFile.load(file(folder, book: book)) ?? [:]
    }

    /// Every figure written for a book, in reading order.
    nonisolated static func figures(_ folder: URL, book: String) -> [ShowMe] {
        load(folder, book: book).values.flatMap(\.figures).inReadingOrder()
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
        asked[r.book, default: []].append(r)
        if case .passage(let spot, let picture, let idea) = r.asked, spot.length > 0 {
            await expect(spot, as: Self.key(spot, picture: picture?.ref, idea: idea), r.book)
        }
        if case .idea(let id) = r.asked, let p = Self.planned(id, in: Self.load(folder, book: r.book))?.pick { await expect(p.after ?? p.spot, as: id, r.book) }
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
                .filter { chunk.holds($0) }
                .map { .init(id: $0.id, mark: $0.after ?? Self.end(of: chunk) ?? $0.spot) }
        }
        await showMarks(r.book)
    }

    private func showMarks(_ book: String) async {
        let his = askedMarks[book] ?? []
        let all = his + (sectionMarks[book] ?? []).filter { s in !his.contains { $0.id == s.id } }
        await MainActor.run { ShowMeStatus.shared.expect(all, book: book) }
    }

    /// What to work on next: what he asked for, in the order he asked.
    private func next(_ book: String) -> Request? {
        guard let first = asked[book]?.first else { return nil }
        asked[book]?.removeFirst()
        return first
    }

    /// Whether a request may still send: its window is open.
    private func wanted(_ r: Request) -> Bool { !r.reader.isClosed }

    /// Draws the words he selected: the mechanism they're about is picked, then its figure written, its mark after
    /// his last word. Words with nothing to run get no figure, and he is told why. The save is kept apart from the
    /// section's own plan, so the section can still be planned.
    private func draw(_ spot: ShowMe.Spot, _ picture: Picture?, idea: String?, _ r: Request, in chunks: [Chunk]) async {
        // A figure can sit between two paragraphs, or after a section's last: it goes with the text before it.
        guard let chunk = chunks.first(where: { $0.holds(spot) })
                ?? chunks.last(where: { c in c.passages.first.map { ($0.spine, $0.start) <= (spot.spine, spot.offset) } ?? false })
                ?? chunks.first else { return await say(.failed(nil), r) }
        let key = Self.key(spot, picture: picture?.ref, idea: idea)
        let captioned = spot.length > 0
        if !captioned, let end = Self.end(of: chunk, before: spot.position) { await expect(end, as: key, r.book) }
        let before = Self.load(folder, book: r.book)[key]
        // Asked for twice, it is drawn, and paid for, once.
        if let done = before?.figures.first { return await say(.ready(id: done.id), r) }
        let pick: Pick
        if let planned = before?.picks.first { pick = planned } else {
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
                        after: captioned ? spot : Self.end(of: chunk, before: spot.position), asked: true, picture: picture?.ref, idea: idea)
            var saved = Self.load(folder, book: r.book)
            saved[key] = Saved(picks: [pick], why: plan.why, model: await gateway.config.quick, retention: await gateway.config.retention)
            store(saved, book: r.book)
        }
        await write(pick, under: key, in: chunk, r, picture: picture?.png)
    }

    /// One planned idea he asks for in Settings.
    private func draw(idea id: String, _ r: Request, in chunks: [Chunk]) async {
        let saved = Self.load(folder, book: r.book)
        guard let (key, pick) = Self.planned(id, in: saved) else { return }
        if saved[key]?.figures.contains(where: { $0.id == id }) == true { return await say(.ready(id: id), r) }
        guard let chunk = chunks.first(where: { $0.holds(pick) }) else { return await say(.failed(nil), r) }
        await write(pick, under: key, in: chunk, r)
    }

    /// Writes a figure he is waiting for and saves what came of it under its plan's key.
    private func write(_ pick: Pick, under key: String, in chunk: Chunk, _ r: Request, picture: Data? = nil) async {
        guard wanted(r) else { return }
        await doing(r.book, .writing(mechanism: pick.mechanism, id: pick.id))
        guard let (figure, problems) = await attempt(r, { try await self.write(pick, in: chunk, level: r.level, for: r.reader, live: true, picture: picture) })
        else { return await say(.failed(refusal), r) }
        await keep(figure, problems, of: pick, under: key, r.book)
        guard figure != nil else { return await say(.failed(nil), r) }
        await say(.ready(id: pick.id), r)
    }

    /// Saves what came of a pick under its plan's key: its figure, whose mark then appears, or what the check found.
    /// Returns the book's plans as they are now.
    @discardableResult
    private func keep(_ figure: ShowMe?, _ problems: [String], of pick: Pick, under key: String, _ book: String) async -> [String: Saved] {
        var saved = Self.load(folder, book: book)
        if let figure {
            saved[key]?.figures.append(figure)
            saved[key]?.failed[pick.id] = nil
        } else {
            saved[key]?.failed[pick.id] = problems
            // How many problems, not what they say: the check quotes the figure, which quotes the book.
            await MainActor.run { Reports.shared.note("figure failed its check", "\(problems.count) problems") }
        }
        store(saved, book: book)
        if figure != nil { await announce(book) }
        return saved
    }

    /// Tells the book's window that its figures have changed.
    private func announce(_ book: String) async {
        await MainActor.run { NotificationCenter.default.post(name: .disceFigures, object: book) }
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
        let figures = plans.flatMap(\.figures).filter { f in chunks.contains { $0.holds(f) } }
        if let first = figures.min(by: { $0.position < $1.position }) { return await say(.ready(id: first.id), r) }
        if stop != nil || plans.isEmpty || plans.contains(where: { !$0.picks.isEmpty || $0.dropped?.isEmpty == false }) {
            return await say(.failed(refusal), r)
        }
        await say(.nothing(plans.first?.why ?? ""), r)
    }

    /// Says what is being asked for now, or nothing.
    private func doing(_ book: String, _ work: ShowMeStatus.Work?) async {
        await MainActor.run { ShowMeStatus.shared.now[book] = work.map { .init(work: $0, since: .now) } }
    }

    /// Plans every section asked for not planned yet, a few at once, then writes the picks left in reading order,
    /// saving after each so its mark appears at once. A plan takes seconds and a figure minutes, so no plan waits
    /// behind a figure. Stops at the first refusal or failed request, since the next would fail the same way, and when
    /// the reader's window closes. A request already sent when it closes is kept. A refusal is
    /// said in Settings and at the reader's foot until a request goes through.
    private func write(_ r: Request) async {
        // Cutting the book into sections can mean reading a whole PDF: not for a window that has closed.
        guard !r.reader.isClosed else { return }
        let chunks = r.chunks()
        switch r.asked {
        case .passage(let spot, let picture, let idea):
            await say(.drawing, r)
            await draw(spot, picture, idea: idea, r, in: chunks)
            askedMarks[r.book]?.removeAll { $0.id == Self.key(spot, picture: picture?.ref, idea: idea) }
            await showMarks(r.book)
        case .idea(let id):
            await say(.drawing, r)
            await draw(idea: id, r, in: chunks)
            askedMarks[r.book]?.removeAll { $0.id == id }
            await showMarks(r.book)
        case .section:
            await say(.drawing, r)
            await work(r, chunks)
            await sum(r, chunks)
        }
    }

    private func work(_ r: Request, _ chunks: [Chunk]) async {
        var saved = Self.load(folder, book: r.book)
        // An older figure with its mark after the sentence its mechanism opens on, before what it asks about, has it
        // moved to the end of its section, which costs nothing.
        var moved = false
        for chunk in chunks {
            for (key, s) in saved {
                for i in s.figures.indices where s.figures[i].after == nil && chunk.holds(s.figures[i]) {
                    saved[key]?.figures[i].after = Self.end(of: chunk)
                    moved = true
                }
            }
        }
        if moved {
            store(saved, book: r.book)
            await announce(r.book)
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
                for pick in saved[key]?.left ?? [] where chunk.holds(pick) {
                    // A figure the window closed on before its rewrite throws, so it is saved neither written nor
                    // failed, and can be asked for again.
                    guard wanted(r) else { return }
                    await doing(r.book, .writing(mechanism: pick.mechanism, id: pick.id))
                    guard let (figure, problems) = await attempt(r, { try await self.write(pick, in: chunk, level: r.level, for: r.reader, live: true) }) else {
                        // Refused or failed, so nothing is being written now.
                        return await expect([], in: saved, r)
                    }
                    saved = await keep(figure, problems, of: pick, under: key, r.book)
                    await expect(chunks, in: saved, r)
                }
            }
        }
    }

    /// The plans another cut of the book made for this section's text (older PDF sections were cut at page breaks).
    /// They stand, so nothing is planned, or paid for, twice, and their picks still to write are written with this
    /// section's.
    nonisolated static func earlier(_ chunk: Chunk, in saved: [String: Saved]) -> [String] {
        saved.compactMap { key, s in key != chunk.key && !key.hasPrefix("asked:") && s.picks.contains { chunk.holds($0) } ? key : nil }
    }

    /// One section's plan, or nil when the window has closed or the request failed.
    private func planned(_ chunk: Chunk, for r: Request) async -> Plan? {
        guard wanted(r) else { return nil }
        return await attempt(r) { try await self.plan(chunk, for: r.reader) }
    }

    /// What refused the last request, until one goes through. A window closing isn't a refusal.
    private var stop: ShowMeStatus.Stop?
    /// Why, in a few words.
    private var refusal: String? { stop?.brief }

    private func attempt<T: Sendable>(_ r: Request, _ request: () async throws -> T) async -> T? {
        do {
            let result = try await patiently(r, request)
            if stop != nil { stop = nil; await MainActor.run { ShowMeStatus.shared.stop = nil } }
            return result
        } catch {
            guard !r.reader.isClosed, !(error is CancellationError) else { return nil }
            let stop = ShowMeStatus.Stop(book: r.book, why: Gateway.reason(error), brief: Gateway.brief(error), at: .now, passing: error is URLError)
            self.stop = stop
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
        JSONFile.save(saved, to: Self.file(folder, book: book))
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
    /// `picture` is the book's own figure he asked about. With `live` he is waiting for it, so the quick model writes it, thinking less: about
    /// a minute, where the careful one takes three.
    func write(_ p: Pick, in chunk: Chunk, level: Int, for reader: Closing = Closing(), live: Bool = false,
               picture: Data? = nil) async throws -> (ShowMe?, [String]) {
        let text = Self.brief(p, in: chunk, level: level) + (picture == nil ? "" : "\n\n" + Gateway.pictureRules)
        let images = picture.map { [$0] } ?? []
        struct Filled: Decodable { let title: String; let quote: String; let script: String }
        func ask(own: String = "") async throws -> Filled? {
            let data = try await gateway.fill(Gateway.figureForm, tier: live ? .live : .ahead, system: FigureKit.writeRules, text: text, own: own,
                                              tokens: Self.tokens, effort: live ? "medium" : nil, reused: true, images: images,
                                              cancelled: { reader.isClosed })
            return try? JSONDecoder().decode(Filled.self, from: data)
        }
        guard var f = try await ask() else { return (nil, ["The reply wasn't a figure."]) }
        var problems = await FigureCheck.problems(f.script)
        if !problems.isEmpty {
            // The window closed while the figure was being written: no rewrite, and the figure is left to try again.
            if reader.isClosed { throw CancellationError() }
            let fix = """
                You wrote this figure for it before:

                ```js
                \(f.script)
                ```

                Disce's check found:

                \(Gateway.bullets(problems))

                Write the figure again with each of these fixed, keeping what works.
                """
            guard let again = try await ask(own: fix) else { return (nil, problems) }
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
        guard let shots = await FigureShots.take(show) else { return (show, []) }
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
    nonisolated static func end(of chunk: Chunk, before place: Position? = nil) -> ShowMe.Spot? {
        guard let p = chunk.passages.last(where: { p in place.map { Position(spine: p.spine, offset: p.start) < $0 } ?? true }) else { return nil }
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
