import Foundation
import SQLite3

/// The reader's record: every action on a book, appended to one local SQLite file and never changed afterwards.
/// Practice reads its evidence from here, so levels and review dates can always be rebuilt from it.
/// Nothing in it ever leaves the Mac.
final class EventLog {
    static let shared = EventLog(at: Library.shared.root.appending(path: "events.sqlite"))

    enum Kind: String {
        case opened, closed
        /// A spell of reading: `seconds` long, from its position to `to` in `data`.
        case read
        /// Read on from one contents entry into the very next one (not jumped): the section-end hook.
        case finishedSection
        case highlighted, recolored, noted, unhighlighted
        case bookmarked, unbookmarked
        case searched, lookedUp
        /// A question about a passage and the book's answer: `ref` is the passage's highlight, `data` how far he asked
        /// to go, his question, the answer, the book's words it rests on, and where the model ran.
        case asked
        /// A practice card answered: `ref` is the card, `data` its rating and the help seen before it, `seconds` the time it took.
        case answered
        /// The tutor worked a card with him after his cold answer: `ref` is the card, `data` each move and what he
        /// wrote back, the world a simpler case used, and what his writing reached in the end.
        case tutored
        /// A chapter recalled in his own words at its end: `data` has the entry, the words, how many of its ideas he
        /// had, and under "connect" the connecting case he answered, when he did.
        case recalled
        /// Two cold misses in a row in a chapter: the rest of it waits until he reads it again. `ref` is the chapter,
        /// the place is the first passage he missed there, and `data` has the chapter's title and each card he missed
        /// with where it sits.
        case setAside
        /// A Show Me figure's question answered: `ref` is the figure, `data` whether it was the first pick, whether
        /// it was right, and the level the figure was written at.
        case figured
    }

    struct Event: Equatable {
        var at: Date
        var kind: String
        var spine: Int?
        var place: Int?
        var ref: String?
        var seconds: Double?
        var data: String?
    }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Steps through a query's rows, handing each to `row`. False when it stopped on an error (busy, interrupted, a
    /// statement that never prepared) before its last row: what was read then is only part of the answer, and is
    /// never kept as the whole.
    private func step(_ stmt: OpaquePointer?, _ row: () -> Void) -> Bool {
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { row(); rc = sqlite3_step(stmt) }
        return rc == SQLITE_DONE
    }

    /// For tests: every read and write from now on stops as if interrupted, until called again with false.
    func interrupt(_ on: Bool) {
        if on { sqlite3_progress_handler(db, 1, { _ in 1 }, nil) } else { sqlite3_progress_handler(db, 0, nil, nil) }
    }

    init(at url: URL) {
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { sqlite3_close(db); db = nil; return }
        // The book-and-kind indexes are built here, on the main thread, the first time a log from before them is
        // opened: once, and about a tenth of a second for 200,000 events, years of reading.
        sqlite3_exec(db, """
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS event (
                id INTEGER PRIMARY KEY, at REAL NOT NULL, book TEXT NOT NULL, kind TEXT NOT NULL,
                spine INTEGER, place INTEGER, ref TEXT, seconds REAL, data TEXT);
            CREATE INDEX IF NOT EXISTS event_book ON event (book, at);
            CREATE INDEX IF NOT EXISTS event_book_kind ON event (book, kind, at);
            CREATE INDEX IF NOT EXISTS event_kind ON event (kind, at);
            """, nil, nil, nil)
        // A concept or boxed idea is named by its place, which two books can share, so its card's id has carried its
        // book since 15 December. A log from before has its answers, tutoring and chapters set aside renamed to match;
        // run again, this finds nothing left to rename.
        sqlite3_exec(db, """
            UPDATE event SET ref = book || '/' || ref
                WHERE kind IN ('answered', 'tutored') AND (ref LIKE 'concept:%' OR ref LIKE 'box:%');
            UPDATE event SET data = json_set(data, '$.missed', json((SELECT json_group_object(
                    CASE WHEN key LIKE 'concept:%' OR key LIKE 'box:%' THEN event.book || '/' || key ELSE key END, json(value))
                    FROM json_each(event.data, '$.missed'))))
                WHERE kind = 'setAside'
                  AND EXISTS (SELECT 1 FROM json_each(event.data, '$.missed') WHERE key LIKE 'concept:%' OR key LIKE 'box:%');
            """, nil, nil, nil)
        seen = dataVersion
    }

    /// Goes up each time an answer or a chapter set aside is logged, and whenever another connection has written to
    /// the file: what was read from the log about practice before then is out of date.
    var practiced: Int {
        catchUp()
        return logged
    }
    private var logged = 0
    /// Every answer, as `answers()` last read them, until the next answer is logged.
    private var answered: [Answer]?
    /// The file's `data_version` when last looked at. It moves when another connection commits, which this one's
    /// counts and kept answers can't see. Nil when the last look failed: then nothing kept is known to be current.
    private var seen: Int64?

    /// Nil when SQLite couldn't say.
    private var dataVersion: Int64? {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "PRAGMA data_version", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : nil
    }

    /// Another connection wrote to the log, or whether one did can't be told: anything may have been added, so
    /// what's kept is read again. A failed look counts as a change, and so does the first that works after it.
    private func catchUp() {
        let v = dataVersion
        guard v == nil || v != seen else { return }
        seen = v
        answered = nil
        logged += 1
    }

    isolated deinit { sqlite3_close(db) }

    /// Whether the event went in: a busy or full disk, or a log that wouldn't open, loses it.
    @discardableResult
    func add(_ kind: Kind, book: String, at p: Position?, ref: String? = nil, seconds: Double? = nil,
             data: [String: Any] = [:], time: Date = .now) -> Bool {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO event (at, book, kind, spine, place, ref, seconds, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, time.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 2, book, -1, Self.transient)
        sqlite3_bind_text(stmt, 3, kind.rawValue, -1, Self.transient)
        if let p { sqlite3_bind_int64(stmt, 4, Int64(p.spine)); sqlite3_bind_int64(stmt, 5, Int64(p.offset)) }
        if let ref { sqlite3_bind_text(stmt, 6, ref, -1, Self.transient) }
        if let seconds { sqlite3_bind_double(stmt, 7, seconds) }
        if !data.isEmpty, let json = try? JSONSerialization.data(withJSONObject: data, options: .sortedKeys) {
            sqlite3_bind_text(stmt, 8, String(decoding: json, as: UTF8.self), -1, Self.transient)
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
        if kind == .answered { answered = nil }
        if kind == .answered || kind == .setAside { logged += 1 }
        return true
    }

    /// A book's events, oldest first: only those of `kinds`, when any are given.
    func events(book: String, kinds: [Kind] = []) -> [Event] { eventRows(book: book, kinds: kinds).rows }

    private func eventRows(book: String, kinds: [Kind]) -> (rows: [Event], whole: Bool) {
        var stmt: OpaquePointer?
        let only = kinds.isEmpty ? "" : " AND kind IN (\(kinds.indices.map { "?\($0 + 2)" }.joined(separator: ", ")))"
        sqlite3_prepare_v2(db, "SELECT at, kind, spine, place, ref, seconds, data FROM event WHERE book = ?1\(only) ORDER BY id", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, book, -1, Self.transient)
        for (i, k) in kinds.enumerated() { sqlite3_bind_text(stmt, Int32(i + 2), k.rawValue, -1, Self.transient) }
        var out: [Event] = []
        func int(_ i: Int32) -> Int? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, i)) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(stmt, i).map { String(cString: $0) } }
        let whole = step(stmt) {
            out.append(Event(at: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)), kind: text(1) ?? "",
                             spine: int(2), place: int(3), ref: text(4),
                             seconds: sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 5),
                             data: text(6)))
        }
        return (out, whole)
    }

    struct Answer {
        let at: Date
        let book: String
        let card: String
        let rating: Rating
        let seconds: Double
        var help: Help = .none
        /// From rung 2: the new case he was asked to apply the idea to.
        var asked: String? = nil
        /// From rung 3: the new case asked whether what happened would still happen had one thing been different.
        var whatIf = false
        /// What the grader read in his cold answer; nil when he rated himself.
        var label: Showed? = nil
        /// A right answer that gave way when the tutor pushed back on it.
        var caved = false
        /// A cold miss that went straight to the book's words, the tutor skipped by chance.
        var skipped = false
    }

    /// Every practice answer in every book, oldest first: the evidence card memories are rebuilt from.
    func answers() -> [Answer] { answerRows().rows }

    /// Kept for the next call only when read to the end.
    private func answerRows() -> (rows: [Answer], whole: Bool) {
        catchUp()
        if let answered { return (answered, true) }
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, """
            SELECT at, book, ref, json_extract(data, '$.rating'), coalesce(seconds, 0), json_extract(data, '$.help'),
                   json_extract(data, '$.case'), json_extract(data, '$.label'), coalesce(json_extract(data, '$.caved'), 0),
                   coalesce(json_extract(data, '$.skipped'), 0), coalesce(json_extract(data, '$.whatIf'), 0)
            FROM event WHERE kind = 'answered' ORDER BY at, id
            """, -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        var out: [Answer] = []
        let whole = step(stmt) {
            guard let ref = sqlite3_column_text(stmt, 2), let r = Rating(rawValue: Int(sqlite3_column_int64(stmt, 3))) else { return }
            out.append(Answer(at: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                              book: String(cString: sqlite3_column_text(stmt, 1)), card: String(cString: ref),
                              rating: r, seconds: sqlite3_column_double(stmt, 4),
                              help: sqlite3_column_text(stmt, 5).flatMap { Help(rawValue: String(cString: $0)) } ?? .none,
                              asked: sqlite3_column_text(stmt, 6).map { String(cString: $0) },
                              whatIf: sqlite3_column_int64(stmt, 10) != 0,
                              label: sqlite3_column_text(stmt, 7).flatMap { Showed(rawValue: String(cString: $0)) },
                              caved: sqlite3_column_int64(stmt, 8) != 0, skipped: sqlite3_column_int64(stmt, 9) != 0))
        }
        if whole { answered = out }
        return (out, whole)
    }

    /// One card the tutor worked with him: whether it came to explaining the idea, and what his writing reached.
    struct Tutored {
        let at: Date
        let card: String
        let explained: Bool
        let reached: Showed?
    }

    /// Every card the tutor worked in a book, oldest first.
    func tutored(book: String) -> [Tutored] {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, """
            SELECT at, ref, EXISTS (SELECT 1 FROM json_each(data, '$.moves') WHERE json_extract(value, '$.move') = 'explain'),
                   json_extract(data, '$.reached') FROM event
            WHERE kind = 'tutored' AND book = ? ORDER BY at, id
            """, -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, book, -1, Self.transient)
        var out: [Tutored] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let ref = sqlite3_column_text(stmt, 1) else { continue }
            out.append(Tutored(at: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)), card: String(cString: ref),
                                explained: sqlite3_column_int64(stmt, 2) != 0,
                                reached: sqlite3_column_text(stmt, 3).flatMap { Showed(rawValue: String(cString: $0)) }))
        }
        return out
    }

    /// A chapter's connecting case, as he answered it at the chapter's end.
    struct ConnectingCase {
        let at: Date
        /// The chapter's title.
        let title: String
        /// The two ideas it took, by name, as they were when he answered.
        let names: [String]
        let question: String
        let answer: String
        /// What the grader read in his answer; nil when it couldn't be read.
        let label: Showed?
        /// What it found missing, in a few words.
        let missing: String
    }

    /// Every connecting case answered in a book, oldest first.
    func connectingCases(book: String) -> [ConnectingCase] {
        events(book: book, kinds: [.recalled]).compactMap { e in
            guard let data = e.data?.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let c = o["connect"] as? [String: Any], let question = c["case"] as? String else { return nil }
            return ConnectingCase(at: e.at, title: o["title"] as? String ?? "", names: c["names"] as? [String] ?? [],
                                  question: question, answer: c["answer"] as? String ?? "",
                                  label: (c["label"] as? String).flatMap(Showed.init), missing: c["missing"] as? String ?? "")
        }
    }

    /// Every spell of reading in a book: where it began, where it ended, and how long it took.
    func reads(book: String) -> [Reading.Spell] { readRows(book: book).rows }

    private func readRows(book: String) -> (rows: [Reading.Spell], whole: Bool) {
        let (events, whole) = eventRows(book: book, kinds: [.read])
        return (events.compactMap { e in
            guard let spine = e.spine, let seconds = e.seconds,
                  let data = e.data?.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let to = o["to"] as? [Int], to.count == 2
            else { return nil }
            return Reading.Spell(from: Position(spine: spine, offset: e.place ?? 0), to: Position(spine: to[0], offset: to[1]),
                                 seconds: seconds, at: e.at, chars: o["chars"] as? Int)
        }, whole)
    }

    /// A chapter set aside until he reads it again.
    struct Aside {
        let at: Date
        let book: String
        /// The chapter, as `Practice.chapter` names it.
        let chapter: String
        let title: String
        /// The cards he missed there, and where each sits: the passages to read again.
        let missed: [String: Position]

        /// What he has really read of the book since it was set aside.
        func since(_ spells: [Reading.Spell], pdf: Bool) -> Reading { Reading(spells.filter { $0.at >= at }, pdf: pdf) }

        /// The cards he missed whose passages he has read again, and hasn't answered since: asked first, cold.
        func again(_ since: Reading, answers: [Answer]) -> [String: Position] {
            missed.filter { id, p in since.has(p) && !answers.contains { $0.card == id && $0.at > at } }
        }
    }

    /// A book's chapters set aside that still have questions to ask again, and which of their passages real reading
    /// since has passed over: what the page's foot checks on each turn, kept in memory so turning a page reads no
    /// events, and its work doesn't grow with his reading. Reloaded once `practiced` moves on.
    struct Rereads {
        /// The log's `practiced` when this was read.
        let practiced: Int
        let pdf: Bool
        /// Each one cut to the cards he hasn't answered since: one with none left is done with, and dropped.
        private(set) var asides: [Aside]
        /// For each of `asides`, the cards whose passages a spell of real reading since has passed over.
        private(set) var reread: [Set<String>]

        /// Nil when the log couldn't be read to the end, or changed while it was being read: what was read then
        /// would leave chapters out, or set answers from before the change beside reading from after it. Either way
        /// it is tried again on the next turn. `midway` runs between reading the answers and the reading, for tests.
        init?(_ log: EventLog, book: String, pdf: Bool, midway: () -> Void = {}) {
            practiced = log.practiced
            self.pdf = pdf
            let (all, whole) = log.asideRows(book: book)
            guard whole else { return nil }
            asides = []
            reread = []
            guard !all.isEmpty else { return }
            let (answers, answered) = log.answerRows()
            guard answered else { return nil }
            asides = all.compactMap { a in
                let missed = a.missed.filter { id, _ in !answers.contains { $0.card == id && $0.at > a.at } }
                return missed.isEmpty ? nil : Aside(at: a.at, book: a.book, chapter: a.chapter, title: a.title, missed: missed)
            }
            guard !asides.isEmpty else { return }
            midway()
            let (spells, read) = log.readRows(book: book)
            guard read else { return nil }
            reread = asides.map { a in
                let since = a.since(spells, pdf: pdf)
                return Set(a.missed.filter { since.has($0.value) }.keys)
            }
            // Something came in while this was read: the answers may be older than the reading.
            guard log.practiced == practiced else { return nil }
        }

        /// A spell of reading just logged: the passages it passed over are kept, not the spell.
        mutating func read(_ s: Reading.Spell) {
            for (i, ids) in covered(by: s) { reread[i].formUnion(ids) }
        }

        /// The passages missed that reading since has passed over, with `current`, the spell under way, in order.
        func due(_ current: Reading.Spell?) -> [Position] {
            var reread = reread
            if let current { for (i, ids) in covered(by: current) { reread[i].formUnion(ids) } }
            return asides.indices.flatMap { i in asides[i].missed.filter { reread[i].contains($0.key) }.values }
                .sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
        }

        /// For each chapter set aside before `s`, the missed cards it passed over, if it was real reading.
        private func covered(by s: Reading.Spell) -> [(Int, [String])] {
            let r = Reading([s], pdf: pdf)
            return asides.indices.compactMap { i in
                guard s.at >= asides[i].at else { return nil }
                let ids = asides[i].missed.filter { r.has($0.value) }.map(\.key)
                return ids.isEmpty ? nil : (i, ids)
            }
        }
    }

    /// Every chapter set aside, in one book or all of them, oldest first.
    func asides(book: String? = nil) -> [Aside] { asideRows(book: book).rows }

    private func asideRows(book: String?) -> (rows: [Aside], whole: Bool) {
        var stmt: OpaquePointer?
        // Two forms, not `?1 IS NULL OR book = ?1`, which keeps SQLite from using an index.
        let only = book == nil ? "" : " AND book = ?1"
        sqlite3_prepare_v2(db, "SELECT at, book, ref, data FROM event WHERE kind = 'setAside'\(only) ORDER BY at, id", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        if let book { sqlite3_bind_text(stmt, 1, book, -1, Self.transient) }
        var out: [Aside] = []
        let whole = step(stmt) {
            guard let ref = sqlite3_column_text(stmt, 2), let data = sqlite3_column_text(stmt, 3),
                  let o = try? JSONSerialization.jsonObject(with: Data(String(cString: data).utf8)) as? [String: Any],
                  let missed = o["missed"] as? [String: [Int]] else { return }
            out.append(Aside(at: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                             book: String(cString: sqlite3_column_text(stmt, 1)), chapter: String(cString: ref),
                             title: o["title"] as? String ?? "",
                             missed: missed.compactMapValues { $0.count == 2 ? Position(spine: $0[0], offset: $0[1]) : nil }))
        }
        return (out, whole)
    }

    /// How often each familiar world's case led him on to the book's terms: what orders the worlds.
    func worlds() -> [String: Int] {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, """
            SELECT json_extract(data, '$.world'), count(*) FROM event
            WHERE kind = 'tutored' AND json_extract(data, '$.world') IS NOT NULL AND json_extract(data, '$.reached') = 'terms'
            GROUP BY 1
            """, -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        var out: [String: Int] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let w = sqlite3_column_text(stmt, 0) else { continue }
            out[String(cString: w)] = Int(sqlite3_column_int64(stmt, 1))
        }
        return out
    }

    /// Seconds read on each day since a moment, keyed by the day's start.
    func readingByDay(since: Date) -> [Date: Double] {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT at, seconds FROM event WHERE kind = 'read' AND at >= ? AND seconds IS NOT NULL", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
        var out: [Date: Double] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let d = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)))
            out[d, default: 0] += sqlite3_column_double(stmt, 1)
        }
        return out
    }

    /// Seconds spent reading since a moment (such as the start of today), in one book or all of them: the minutes in the reading calendar.
    func readingSeconds(since: Date, book: String? = nil) -> Double {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT total(seconds) FROM event WHERE kind = 'read' AND at >= ? AND (?2 IS NULL OR book = ?2)", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
        if let book { sqlite3_bind_text(stmt, 2, book, -1, Self.transient) } else { sqlite3_bind_null(stmt, 2) }
        return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_double(stmt, 0) : 0
    }
}

/// Counts reading time the way a person would: only while the book's window is in front and he is there, turning
/// pages or touching the mouse, trackpad or keys. Each sign of him adds the time since the last one, up to three minutes; a longer gap means the reader was away, so it
/// ends the spell without crediting the gap. Losing the window credits the time since the last movement, up to the
/// same three minutes, since the last page was still being read.
nonisolated struct ReadingClock {
    static let idle: TimeInterval = 180

    struct Spell: Equatable {
        var start: Date
        var seconds: TimeInterval
    }

    private(set) var spell: Spell?
    private var last: Date?

    /// The page moved at `t`. Returns the spell that ended while the reader was away, if one did.
    mutating func tick(_ t: Date) -> Spell? {
        // Activity is reported as when it happened, which can be before the last tick: nothing new.
        if let l = last, spell != nil, t <= l { return nil }
        if let l = last, spell != nil, t.timeIntervalSince(l) <= Self.idle {
            spell!.seconds += max(0, t.timeIntervalSince(l))
            last = t
            return nil
        }
        let ended = spell
        spell = Spell(start: t, seconds: 0)
        last = t
        return ended
    }

    /// The window went to the back, or the book closed, at `t`.
    mutating func stop(_ t: Date) -> Spell? {
        guard var s = spell, let l = last else { return nil }
        s.seconds += min(max(0, t.timeIntervalSince(l)), Self.idle)
        spell = nil
        last = nil
        return s
    }
}
