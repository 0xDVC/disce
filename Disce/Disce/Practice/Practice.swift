import Foundation
import Observation
import PDFKit

extension Notification.Name {
    /// Asks an open book's window to go to a place: object is \u{201C}book id\u{201D}, userInfo has \u{201C}spine\u{201D} and \u{201C}offset\u{201D}.
    static let disceGo = Notification.Name("disceGo")
    /// Asks an open book's window to take over with practice: object is the book id.
    static let discePractice = Notification.Name("discePractice")
}

/// Today's practice. Cards come from the books; each card's memory is rebuilt from the answers in the event log every
/// time, so nothing about scheduling is stored that the log can't reproduce. A session in a book's window practises
/// that book; the memories still cover the whole library.
@Observable
final class Practice {
    static let shared = Practice()
    /// A book whose window should open straight into practice.
    static var pending: String?

    /// Practice takes over a book's window: the book named, or the one read last. Opens it if it's closed.
    static func begin(_ book: String? = nil, open: (String) -> Void) {
        let library = Library.shared
        guard let id = book ?? library.books.max(by: { ($0.opened ?? $0.added) < ($1.opened ?? $1.added) })?.id else { return }
        pending = id
        NotificationCenter.default.post(name: .discePractice, object: id)
        open(id)
    }

    /// The book this session practises; nil for the whole library.
    let book: String?
    /// A stretch just read: the session is one question on it, not the day's cards.
    let focus: Stretch?
    /// A chapter or section he asked to go over now.
    let drill: Drill?
    init(book: String? = nil, focus: Stretch? = nil, drill: Drill? = nil) { self.book = book; self.focus = focus; self.drill = drill }

    nonisolated struct Drill: Sendable {
        /// Its contents entry.
        let entry: Int
        let title: String
        /// What he asked, said and noted there: what new cases aim at.
        let his: String
        let chunks: @Sendable () -> [Chunk]
        /// Questions in one go. He can ask for more at the end.
        static let most = 6
    }

    /// The parts of the drill's chapter he has read.
    private var drilling: [Chunk] = []

    /// What stopped the chapter's questions being written.
    private(set) var trouble: (any Error)?

    /// The questions to ask when he goes over a chapter: ideas never asked first, in reading order, then those he
    /// answered longest ago.
    nonisolated static func drilled(_ cards: [Card], in chunks: [Chunk], last: [String: Date]) -> [Card] {
        let inside = cards.filter { c in chunks.contains { $0.holds(spine: c.spine, offset: c.offset) } }
        let fresh = inside.filter { last[$0.id] == nil }
        return Array((fresh + inside.filter { last[$0.id] != nil }.sorted { last[$0.id]! < last[$1.id]! }).prefix(Drill.most))
    }

    /// A stretch of one book he has just read, from where the last check left off to his place now.
    nonisolated struct Stretch: Equatable, Sendable {
        let from: Position
        let to: Position
        let pdf: Bool
        /// Coming back after a day: the question is on the last thing read, not the first.
        var latest = false
        /// A chapter read again after it was set aside: the questions he missed there, asked again.
        var again = false

        func contains(_ p: Position) -> Bool {
            guard (p.spine, p.offset) >= (from.spine, from.offset) else { return false }
            // A PDF place is a page: everything on the page he's on counts.
            return pdf ? p.spine <= to.spine : (p.spine, p.offset) <= (to.spine, to.offset)
        }
    }

    private(set) var cards: [Card] = []
    /// Books with a question he flagged out of practice: one with none left has been practised, not left unread.
    private(set) var flaggedBooks: Set<String> = []
    private(set) var memories: [String: Memory] = [:]
    /// Each concept's rung, rebuilt from the same answers as the memories.
    private(set) var ladder = Ladder()
    private(set) var answers: [EventLog.Answer] = []
    /// Cards whose book words were shown earlier in this session: when one comes back, it was helped.
    private var shownInSession: Set<String> = []
    /// The session: the card showing first. A missed card goes back in a few cards later.
    private(set) var queue: [Card] = []
    private(set) var done = 0
    private(set) var total = 0
    private(set) var loaded = false
    /// Cards answered today, in this session and earlier ones.
    private(set) var answeredToday = 0
    /// Cold answers in a row that didn't have the idea.
    private(set) var missesInRow = 0
    private var missedRow: [Card] = []
    /// The grader's reason for each miss in the row.
    private var missedWhy: [String: String] = [:]
    /// Cold answers in the book's terms since practice opened: every third, from the first, the tutor pushes back on.
    private(set) var rightCold = 0
    /// The chapter this session just set aside, and the questions he missed there: the space offers to read it again.
    var sentBack: SentBack?
    /// Chapters set aside, in every book, whose missed passages he hasn't read again yet.
    private(set) var waiting: [EventLog.Aside] = []
    /// Cards in those chapters that no reading since has passed over: none of them comes up until it has.
    private var held: Set<String> = []
    /// Questions on pages he has passed over only faster than reading pace, in reading order: they wait for it.
    private(set) var skimmed: [Card] = []
    /// Questions he missed before a chapter was set aside, whose passages he has read again since: asked first, cold.
    /// A miss on one gets the tutor, never another trip back: rereading again adds little.
    private(set) var retests: Set<String> = []

    /// What a missed answer needs from the reread, in a line: the claim the passage contradicts, else what it left out.
    static func why(_ v: Verdict) -> String? {
        let wrong = (v.wrong ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let missing = v.missing.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wrong.isEmpty { return "You said \u{201C}\(wrong)\u{201D}. Read what the book says instead." }
        if !missing.isEmpty { return "Read for \(missing.prefix(1).lowercased() + missing.dropFirst())." }
        return nil
    }

    struct SentBack: Equatable {
        let title: String
        /// In reading order: the first is where he goes back to.
        let missed: [Card]
        /// What each cold answer lacked or got wrong, by card, as the grader read it: what to read for. None when he
        /// rated himself.
        var why: [String: String] = [:]
        /// The question the tutor opened each highlight with, by card.
        var questions: [String: String] = [:]
    }

    private let log = EventLog.shared
    private let library = Library.shared

    /// Cards he has read and never been asked, in this session's book or chapter: what another round would draw on.
    var unasked: Int {
        cards.filter { c in
            (book == nil || c.book == book) && memories[c.id] == nil && !held.contains(c.id)
                && (drill == nil || drilling.contains { $0.holds(spine: c.spine, offset: c.offset) })
        }.count
    }

    /// When the next card in the library falls due, once today's are done. A card held for a reread comes back with
    /// the reading, not on a date.
    var nextDue: Date? {
        cards.filter { (book == nil || $0.book == book) && !held.contains($0.id) }
            .compactMap { memories[$0.id].map(FSRS.due) }.filter { $0 > .now }.min()
    }

    func reload() async {
        let jobs = library.books.map { ($0, library.fileURL($0)) }
        let marks = library.root.appending(path: "Marks")
        let concepts = ConceptWriter.shared.folder
        // A chapter he asks to go over gets its questions now, whether or not they are written as he reads. Only for
        // the sections he has passed over: the rest would be paid for and never asked.
        var chapter: [Chunk] = []
        if let drill, let book {
            let passed = Reading(log.reads(book: book), pdf: library.record(book)?.kind == .pdf, paced: false)
            let sections = await Task.detached(priority: .userInitiated) { drill.chunks() }.value
                .filter { c in c.passages.contains { passed.has(Position(spine: $0.spine, offset: $0.start)) } }
            chapter = sections
            drilling = sections
            trouble = await ConceptWriter.shared.prepare(book: book, waiting: true) { sections }
        }
        let all = await Task.detached(priority: .userInitiated) { Self.cards(jobs, marks: marks, concepts: concepts) }.value
        // Practice follows reading: only what he has read comes up. A passage he marked or asked about, he was on.
        let spells = Dictionary(uniqueKeysWithValues: library.books.map { ($0.id, log.reads(book: $0.id)) })
        let pdfs = Set(library.books.filter { $0.kind == .pdf }.map(\.id))
        let read = Dictionary(uniqueKeysWithValues: spells.map { ($0.key, Reading($0.value, pdf: pdfs.contains($0.key))) })
        let asked = chapter
        let retired = log.retired()
        flaggedBooks = Set(all.filter { retired.contains($0.id) }.map(\.book))
        cards = all.filter { c in
            guard !retired.contains(c.id) else { return false }
            if case .highlight = c.source { return true }
            return read[c.book]?.has(c.position) ?? false
                || c.book == book && asked.contains { $0.holds(spine: c.spine, offset: c.offset) }
        }
        // Questions on pages he went through faster than anyone reads: not asked, since there is nothing to recall
        // and a blank answer then teaches little, and the session's end says they wait for the reading.
        let passed = Dictionary(uniqueKeysWithValues: spells.map { ($0.key, Reading($0.value, pdf: pdfs.contains($0.key), paced: false)) })
        skimmed = all.filter { c in
            c.source == .concept && !retired.contains(c.id) && (book == nil || c.book == book) && !(read[c.book]?.has(c.position) ?? false)
                && (passed[c.book]?.has(c.position) ?? false)
        }
        sentBack = nil
        missesInRow = 0
        missedRow = []
        missedWhy = [:]
        answers = log.answers()
        // A chapter set aside waits until he reads it again: each of its cards comes back once real reading since
        // has passed over it, and the ones he missed come first. Once every passage he missed has been read again,
        // the rest of the chapter opens too: a part he never goes back to isn't held from him for good.
        var again = Set<String>()
        held = []
        waiting = []
        for a in log.asides() {
            let since = a.since(spells[a.book] ?? [], pdf: pdfs.contains(a.book))
            let unread = a.missed.filter { !since.has($0.value) }
            if !unread.isEmpty {
                waiting.append(EventLog.Aside(at: a.at, book: a.book, chapter: a.chapter, title: a.title, missed: unread))
                held.formUnion(cards.filter { Self.chapter($0) == a.chapter && !since.has($0.position) }.map(\.id))
            }
            again.formUnion(a.again(since, answers: answers).keys)
        }
        retests = again.subtracting(held)
        let retesting = cards.filter { retests.contains($0.id) && (book == nil || $0.book == book) }
        ladder = Ladder(answers)
        shownInSession = []
        memories = [:]
        for a in answers { memories[a.card] = FSRS.review(memories[a.card], a.rating, at: a.at) }
        let today = Calendar.current.startOfDay(for: .now)
        // Each book's new cards are taken nearest his place in it first; `cards` itself stays in reading order.
        var pool: [Card] = []
        for b in library.books where book == nil || b.id == book {
            let open = cards.filter { $0.book == b.id && !held.contains($0.id) && !retests.contains($0.id) }
            pool += Deck.nearest(open, to: b.position ?? Position(spine: 0, offset: 0))
        }
        if drill != nil {
            queue = Self.drilled(cards.filter { $0.book == book }, in: chapter, last: memories.mapValues(\.last))
        } else if let focus, case let back = retesting.filter({ focus.contains($0.position) }), !back.isEmpty {
            // Read again: every question he missed there, before anything else.
            queue = back
        } else if let focus {
            // One question on the stretch: an idea not yet asked first, else the one most nearly forgotten.
            let inside = pool.filter { $0.source == .concept && focus.contains($0.position) }
                .sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
            let fresh = inside.filter { memories[$0.id] == nil }
            let pick = (focus.latest ? fresh.last : fresh.first)
                ?? inside.min { FSRS.retrievability(memories[$0.id]!, at: .now) < FSRS.retrievability(memories[$1.id]!, at: .now) }
            queue = pick.map { [$0] } ?? []
        } else {
            queue = retesting + Planner.plan(pool, memories: memories, now: .now)
            // Practice opens on a question that's there: one still to be written is, while he answers it.
            if retesting.isEmpty, let i = queue.firstIndex(where: { !tutor($0).waits }) { queue.insert(queue.remove(at: i), at: 0) }
        }
        total = queue.count
        done = 0
        answeredToday = answers.filter { $0.at >= today }.count
        loaded = true
    }

    /// Rates the card showing, by his cold answer. A miss comes back three cards later in the same session, unless
    /// the tutor already worked it with him or it was drawn to skip the tutor: then it comes back tomorrow, after a
    /// night, not while it's still in front of him.
    func answer(_ r: Rating, seconds: Double, graded: Graded? = nil, tutored: [Turn] = [], reached: Showed? = nil,
                opening: String? = nil, asked: String? = nil, among: [String] = [], whatIf: Bool = false, skipped: Bool = false) {
        guard let c = queue.first else { return }
        record(c, r, seconds: seconds, help: shownInSession.contains(c.id) ? .shown : .none, graded: graded,
               caved: Tutoring.caved(tutored, reached: reached), opening: opening, asked: asked, among: among, whatIf: whatIf, skipped: skipped)
        if !tutored.isEmpty {
            var data: [String: Any] = ["moves": tutored.map { t -> [String: Any] in
                var m: [String: Any] = ["move": t.move.rawValue, "say": t.say, "reply": t.reply]
                if !t.quote.isEmpty { m["quote"] = t.quote }
                if !t.told.isEmpty { m["told"] = t.told }
                // Whether his reply got him closer: where he struggled productively, and where he stalled, and why.
                if let s = t.showed { m["showed"] = s.rawValue }
                if let c = t.closer { m["closer"] = c }
                if let why = t.why { m["why"] = why }
                // What he flagged it for: his own label for the move, against which the eval's judge is checked.
                if let flag = t.flag {
                    m["flag"] = Turn.Flag.allCases.first { $0.name == flag.reason }?.rawValue ?? ""
                    m["flagWhy"] = flag.why
                }
                // Each phrase, its term, his wrong tries, and whether he named it or was given it.
                if !t.glosses.isEmpty {
                    m["glosses"] = t.glosses.map { ["phrase": $0.phrase, "term": $0.term, "tried": $0.tried, "given": $0.given] as [String: Any] }
                }
                return m
            }]
            if let world = tutored.first(where: { $0.move == .simpler })?.world { data["world"] = world }
            if let reached { data["reached"] = reached.rawValue }
            log.add(.tutored, book: c.book, at: c.position, ref: c.id, data: data)
        }
        shownInSession.insert(c.id)
        queue.removeFirst()
        done += 1
        if case .model(let v, _, _)? = graded, v.showed == .terms { rightCold += 1 }
        let missedCold: Bool = if case .model(let v, _, _)? = graded { v.showed == .missing } else { r == .missed }
        // A question asked again after rereading never sends him back a second time, nor when a miss without the tutor
        // brings it back later in the session. Modeled in tla/Retests.tla.
        let counts = missedCold && !retests.contains(c.id)
        missesInRow = counts ? missesInRow + 1 : 0
        missedRow = counts ? missedRow + [c] : []
        if !counts { missedWhy = [:] } else if case .model(let v, _, _)? = graded, let why = Self.why(v) { missedWhy[c.id] = why }
        // Two cold misses from one chapter in a run of misses: he doesn't have it yet, and more questions there would
        // only ask him to guess. The rest of that chapter waits until he has read it again, and the questions he
        // missed go back with him, to read for.
        if let chapter = Self.setAside(missedRow) {
            let before = queue.count
            queue.removeAll { Self.chapter($0) == chapter }
            total -= before - queue.count
            // The same card twice, when a miss came straight back with nothing left after it, is one question.
            var seen = Set<String>()
            let missed = missedRow.filter { Self.chapter($0) == chapter && seen.insert($0.id).inserted }
                .sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
            let title = c.context.components(separatedBy: " \u{00B7} ").first ?? ""
            let places = Dictionary(uniqueKeysWithValues: missed.map { ($0.id, $0.position) })
            log.add(.setAside, book: c.book, at: missed.first?.position, ref: chapter,
                    data: ["title": title, "missed": places.mapValues { [$0.spine, $0.offset] }])
            waiting.append(EventLog.Aside(at: .now, book: c.book, chapter: chapter, title: title, missed: places))
            held.formUnion(cards.filter { Self.chapter($0) == chapter }.map(\.id))
            sentBack = SentBack(title: title, missed: missed, why: missedWhy.filter { id, _ in missed.contains { $0.id == id } },
                                questions: Dictionary(answers.compactMap { a in a.opening.map { (a.card, $0) } }, uniquingKeysWith: { $1 }))
            missedWhy = [:]
            missesInRow = 0
            missedRow = []
            return
        }
        // A one-question check doesn't ask again straight away: the miss waits for the chapter's end or the next day.
        // Nor does a miss drawn to skip the tutor: it differs from a tutored one only in the tutoring, or the two
        // can't be compared.
        // One whose question he flagged isn't asked again at all.
        if r == .missed, tutored.isEmpty, !skipped, focus == nil, cards.contains(where: { $0.id == c.id }) {
            queue.insert(c, at: min(3, queue.count))
            total += 1
        }
    }

    /// He flagged this card's question, a new case of it, or a tutor's move on it (`words`). Kept in the log, and sent
    /// when he lets flags go. A flagged question of the card's own is never asked again.
    func flag(_ c: Card, _ what: FlagPlace, words: String, how: String, bare: Bool, _ f: Flagged, in reader: ReaderModel) {
        var data: [String: Any] = ["what": what.rawValue, "words": words, "how": how, "why": f.why, "retired": what == .question]
        if let r = f.reason { data["reason"] = r }
        log.add(.flagged, book: c.book, at: c.position, ref: c.id, data: data)
        if what == .question { cards.removeAll { $0.id == c.id }; flaggedBooks.insert(c.book) }
        // Bare, the words are the book's alone: that no question was written is the whole of the problem.
        Reports.shared.flag(f, what.rawValue, words: bare ? nil : words, how: how, page: c.spine, in: reader)
    }

    enum FlagPlace: String { case question = "question", newCase = "new case", tutor = "tutor\u{2019}s message" }

    /// The card showing goes, unanswered: its question was flagged.
    func pass() {
        guard let c = queue.first else { return }
        let before = queue.count
        queue.removeFirst()
        // One missed earlier and waiting to come back goes with it, unless only its new case was at fault.
        if !cards.contains(where: { $0.id == c.id }) { queue.removeAll { $0.id == c.id } }
        total -= before - queue.count
    }

    /// Highlights removed while practice is open take their cards with them: none is asked or counted as due.
    func drop(highlights ids: Set<String>) {
        func gone(_ c: Card) -> Bool { if case .highlight = c.source { ids.contains(c.id) } else { false } }
        let before = queue.count
        queue.removeAll(where: gone)
        total -= before - queue.count
        cards.removeAll(where: gone)
    }

    /// The first passage still to be read again in this book's chapters set aside: where Read It Again goes.
    func readAgain(in book: String) -> Card? {
        let ids = Set(waiting.filter { $0.book == book }.flatMap(\.missed.keys))
        return cards.filter { ids.contains($0.id) }.min { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
    }

    /// The chapter a card is from, as its context names it (\u{201C}Bathtubs 101 \u{00B7} page 17\u{201D}).
    static func chapter(_ c: Card) -> String? {
        c.context.components(separatedBy: " \u{00B7} ").first.map { "\(c.book)/\($0)" }
    }

    /// The chapter a run of cold misses sends him back to: the last miss's, once the run holds two from it. One miss
    /// in one chapter and one in another are two ideas he lacks, not a chapter.
    static func setAside(_ run: [Card]) -> String? {
        guard let last = run.last, let chapter = chapter(last) else { return nil }
        return run.filter { Self.chapter($0) == chapter }.count >= 2 ? chapter : nil
    }

    /// Logs one rating for a card and updates its memory: from a session, or from a chapter's check.
    func record(_ c: Card, _ r: Rating, seconds: Double = 0, help: Help = .none, graded: Graded? = nil, caved: Bool = false,
                opening: String? = nil, asked: String? = nil, among: [String] = [], whatIf: Bool = false, skipped: Bool = false) {
        let now = Date.now
        var data: [String: Any] = ["rating": r.rawValue, "help": help.rawValue]
        if let opening { data["opening"] = opening }
        if let asked { data["case"] = asked }
        if whatIf { data["whatIf"] = true }
        if !among.isEmpty { data["among"] = among }
        if caved { data["caved"] = true }
        if skipped { data["skipped"] = true }
        // What the model read in his answer, beside what he chose, and where it ran: so it's always visible what
        // left the Mac, and when he disagreed with it. The rung moves on the model's reading, the schedule on his.
        var label: Showed?
        if case .model(let v, let model, let retention)? = graded {
            label = v.showed
            data["label"] = v.showed.rawValue
            data["quote"] = v.quote
            data["missing"] = v.missing
            if let wrong = v.wrong { data["wrong"] = wrong }
            if let why = v.why { data["why"] = why }
            data["model"] = model
            data["retention"] = retention
        }
        log.add(.answered, book: c.book, at: c.position, ref: c.id, seconds: seconds.rounded(), data: data, time: now)
        memories[c.id] = FSRS.review(memories[c.id], r, at: now)
        answers.append(EventLog.Answer(at: now, book: c.book, card: c.id, rating: r, seconds: seconds.rounded(), help: help,
                                       asked: asked, opening: opening, whatIf: whatIf, label: label, caved: caved, skipped: skipped))
        ladder = Ladder(answers)
        answeredToday += 1
    }

    /// The ideas a new case for this card is set among: up to three others from its book that he has at least in his
    /// own words, nearest it in the book, where the ideas most alike tend to sit. None for his first case of an idea,
    /// which comes on its own, as blocked practice comes before mixed; none with fewer than two to mix it with.
    func among(_ c: Card) -> [Card] {
        guard answers.contains(where: { $0.card == c.id && $0.asked != nil }) else { return [] }
        let have = cards.filter { $0.book == c.book && $0.id != c.id && $0.source == .concept && earned($0) >= 1 }
        let near = Array(Deck.nearest(have, to: c.position).prefix(3))
        return near.count >= 2 ? near : []
    }

    /// The tutor session for a card, with what it takes from this run: the misses before it, the right cold answers,
    /// the worlds that have worked for him, at rung 2 and up the new case to ask it through, a what-if from rung 3,
    /// and whether a miss on it skips the tutor.
    func tutor(_ c: Card) -> TutorSession {
        // A what-if asks how the idea itself works, so it isn't set among the others: telling them apart is rung 3's.
        // Only cause and effect has a what-if: a definition or a convention stays with new cases.
        let r = rung(c), whatIf = r >= 3 && c.mechanism
        // Going over a chapter again, an idea asked before is asked through a new case too: the same question again
        // would only test whether he remembers his answer.
        let newCase = c.source == .concept && (r >= 2 || drill != nil && memories[c.id] != nil)
            ? TutorSession.NewCase(before: answers.filter { $0.card == c.id }.compactMap(\.asked),
                                   among: whatIf ? [] : among(c).map { $0.concept ?? $0.cue }, whatIf: whatIf, his: drill?.his ?? "")
            : nil
        // Asked again after rereading, a miss gets the tutor: the passage alone didn't do it. Otherwise one card in
        // five, drawn now, skips it on a miss: what comes back of ideas tutored can only be told from what comes back
        // of ideas read when chance, not the kind of miss, decides which is which.
        let retest = retests.contains(c.id)
        // A highlight's question comes back until he has the book's terms; after that, or when he goes over the chapter
        // again, he gets a different one.
        let openings = answers.filter { $0.card == c.id }.compactMap(\.opening)
        let setup = TutorSession.Setup(missesInRow: retest ? 0 : missesInRow, rightCold: rightCold,
                                       worlds: Worlds.ranked(log.worlds()), newCase: newCase,
                                       opening: r >= 2 || drill != nil ? nil : openings.last, openings: openings,
                                       skip: !retest && Int.random(in: 0..<Self.skipOneIn) == 0)
        if let s = Self.sessions[c.id], s.take(up: c, setup) { return s }
        let s = TutorSession(card: c, setup: setup)
        Self.sessions[c.id] = s
        return s
    }

    /// Each card's latest session, while Disce is open: a question written and not yet answered is asked, not paid for
    /// and waited for again.
    private static var sessions: [String: TutorSession] = [:]

    /// Has the next card's question written while he answers this one, so it's there when he gets to it. Only the
    /// next: he may stop here, and each one costs.
    func prepareNext() {
        guard let c = queue.dropFirst().first else { return }
        let s = tutor(c)
        if s.waits { Task { await s.start() } }
    }

    /// One cold miss in this many skips the tutor, by chance.
    static let skipOneIn = 5

    /// The card's rung now: 0 new, 1 the idea, 2 the book's terms, 3 applies them to a new case.
    func rung(_ c: Card) -> Int { ladder.level(c.id, book: c.book, memory: memories[c.id], at: .now) }

    /// The rung a concept has earned so far, for showing progress: one never answered is still new.
    func earned(_ c: Card) -> Int { memories[c.id] == nil ? 0 : rung(c) }

    /// What to do with a card: once he has the book's terms, an author's idea asks where it stops working.
    func prompt(_ c: Card) -> String {
        guard rung(c) >= 2 else { return c.prompt }
        switch c.source {
        case .concept: return "Explain it with the book\u{2019}s terms, then where it stops working."
        case .box, .highlight(.key): return "Where does it stop working?"
        default: return c.prompt
        }
    }

    /// Days until a card would come back after each rating: shown on the rating buttons' help.
    func preview(_ r: Rating) -> Int? {
        guard let c = queue.first else { return nil }
        return FSRS.interval(FSRS.review(memories[c.id], r, at: .now).stability)
    }

    /// Opens the card's book at its words; an open window goes there, a closed one opens there.
    func open(_ c: Card) {
        library.setPosition(c.book, c.position)
        NotificationCenter.default.post(name: .disceGo, object: c.book, userInfo: ["spine": c.spine, "offset": c.offset, "spot": c.answer])
        library.opener?(c.book)
    }

    nonisolated static func cards(_ jobs: [(BookRecord, URL)], marks: URL, concepts: URL) -> [Card] {
        var out: [Card] = []
        for (r, url) in jobs {
            let first = out.count
            let highlights = (try? Data(contentsOf: marks.appending(path: "\(r.id).json")))
                .flatMap { try? JSONDecoder().decode([Highlight].self, from: $0) }?
                // A passage marked as a question, or asked about, waits a night: it comes back tomorrow, not while
                // the answer is still in front of him.
                .filter { $0.meaning != .question || $0.created < Calendar.current.startOfDay(for: .now) } ?? []
            let talks = (try? Data(contentsOf: marks.appending(path: "\(r.id).talks.json")))
                .flatMap { try? JSONDecoder().decode([UUID: [AskTurn]].self, from: $0) } ?? [:]
            guard let data = try? Data(contentsOf: url) else { continue }
            switch r.kind {
            case .epub:
                guard let book = try? EPUBBook(data: data) else { continue }
                var texts: [Int: BookText] = [:]
                out += Deck.cards(book: r.id, boxes: book.boxes(), highlights: highlights, talks: talks) { h in
                    if texts[h.spine] == nil { texts[h.spine] = book.plainText(h.spine) }
                    let page = texts[h.spine]?.pages.last { $0.offset <= h.start }?.label
                    let chapter = texts[h.spine].flatMap { book.chapters(h.spine, $0)(h.start) }?.title ?? book.title
                    return [chapter, page.map { "page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
                }
            case .pdf:
                guard let doc = PDFDocument(data: data) else { continue }
                let labels = printedPageLabels(doc)
                let contents = ReaderModel.outline(of: doc, labels: labels)
                out += Deck.cards(book: r.id, boxes: [], highlights: highlights, talks: talks) { h in
                    let page = labels.indices.contains(h.spine) ? labels[h.spine] ?? String(h.spine + 1) : String(h.spine + 1)
                    let chapter = contents.last { $0.spine <= h.spine }?.title ?? r.title
                    return "\(chapter) \u{00B7} page \(page)"
                }
            }
            // Concepts are written a chapter ahead; practice asks only about what he has reached.
            let reached = ConceptWriter.concepts(concepts, book: r.id).filter { c in r.position.map { c.spine <= $0.spine } ?? false }
            out = Array(out[..<first]) + Deck.concepts(book: r.id, reached, besides: Array(out[first...]))
            out[first...].sort { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
        }
        return out
    }
}
