import Foundation
import Observation
import PDFKit

extension Notification.Name {
    /// Asks an open book's window to go to a place: object is \u{201C}book id\u{201D}, userInfo has \u{201C}spine\u{201D} and \u{201C}offset\u{201D}.
    static let disceGo = Notification.Name("disceGo")
}

/// Today's practice across the whole library. Cards come from the books; each card's memory is rebuilt from the
/// answers in the event log every time, so nothing about scheduling is stored that the log can't reproduce.
@Observable
final class Practice {
    static let shared = Practice()

    private(set) var cards: [Card] = []
    private(set) var memories: [String: Memory] = [:]
    /// The session: the card showing first. A missed card goes back in a few cards later.
    private(set) var queue: [Card] = []
    private(set) var done = 0
    private(set) var total = 0
    private(set) var loaded = false
    /// Cards answered today, in this session and earlier ones.
    private(set) var answeredToday = 0

    private let log = EventLog.shared
    private let library = Library.shared

    /// Minutes a day Neil gives to practice: his decision, set in Settings.
    static let minutesKey = "practiceMinutes"
    var minutes: Double {
        let m = UserDefaults.standard.double(forKey: Self.minutesKey)
        return m > 0 ? m : 15
    }

    /// When the next card in the library falls due, once today's are done.
    var nextDue: Date? {
        cards.compactMap { memories[$0.id].map(FSRS.due) }.filter { $0 > .now }.min()
    }

    /// Reads the cards from every book again and plans today's session.
    func reload() async {
        let jobs = library.books.map { ($0, library.fileURL($0)) }
        let marks = library.root.appending(path: "Marks")
        cards = await Task.detached(priority: .userInitiated) { Self.cards(jobs, marks: marks) }.value
        let answers = log.answers()
        memories = [:]
        for a in answers { memories[a.card] = FSRS.review(memories[a.card], a.rating, at: a.at) }
        let today = Calendar.current.startOfDay(for: .now)
        let first = Dictionary(grouping: answers, by: \.card).compactMapValues { $0.first?.at }
        queue = Planner.plan(cards, memories: memories, recent: answers.map(\.rating),
                             newToday: first.values.filter { $0 >= today }.count, minutes: minutes,
                             spentToday: answers.filter { $0.at >= today }.reduce(0) { $0 + $1.seconds }, now: .now)
        total = queue.count
        done = 0
        answeredToday = answers.filter { $0.at >= today }.count
        loaded = true
    }

    /// Rates the card showing. A miss comes back three cards later in the same session.
    func answer(_ r: Rating, seconds: Double) {
        guard let c = queue.first else { return }
        record(c, r, seconds: seconds)
        queue.removeFirst()
        done += 1
        if r == .missed {
            queue.insert(c, at: min(3, queue.count))
            total += 1
        }
    }

    /// Logs one rating for a card and updates its memory: from a session, or from a chapter's check.
    func record(_ c: Card, _ r: Rating, seconds: Double = 0) {
        log.add(.answered, book: c.book, at: c.position, ref: c.id, seconds: seconds.rounded(), data: ["rating": r.rawValue])
        memories[c.id] = FSRS.review(memories[c.id], r, at: .now)
        answeredToday += 1
    }

    /// Days until a card would come back after each rating: shown on the rating buttons' help.
    func preview(_ r: Rating) -> Int? {
        guard let c = queue.first else { return nil }
        return FSRS.interval(FSRS.review(memories[c.id], r, at: .now).stability)
    }

    /// Opens the card's book at its words; an open window goes there, a closed one opens there.
    func open(_ c: Card) {
        library.setPosition(c.book, c.position)
        NotificationCenter.default.post(name: .disceGo, object: c.book, userInfo: ["spine": c.spine, "offset": c.offset])
        library.opener?(c.book)
    }

    nonisolated static func cards(_ jobs: [(BookRecord, URL)], marks: URL) -> [Card] {
        var out: [Card] = []
        for (r, url) in jobs {
            let highlights = (try? Data(contentsOf: marks.appending(path: "\(r.id).json")))
                .flatMap { try? JSONDecoder().decode([Highlight].self, from: $0) } ?? []
            guard let data = try? Data(contentsOf: url) else { continue }
            switch r.kind {
            case .epub:
                guard let book = try? EPUBBook(data: data) else { continue }
                var texts: [Int: BookText] = [:]
                out += Deck.cards(book: r.id, boxes: book.boxes(), highlights: highlights) { h in
                    if texts[h.spine] == nil { texts[h.spine] = book.plainText(h.spine) }
                    let page = texts[h.spine]?.pages.last { $0.offset <= h.start }?.label
                    let chapter = book.contents.last { !$0.detected && $0.spine <= h.spine }?.title ?? book.title
                    return [chapter, page.map { "page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
                }
            case .pdf:
                guard let doc = PDFDocument(data: data) else { continue }
                let labels = printedPageLabels(doc)
                let contents = ReaderModel.outline(of: doc, labels: labels)
                out += Deck.cards(book: r.id, boxes: [], highlights: highlights) { h in
                    let page = labels.indices.contains(h.spine) ? labels[h.spine] ?? String(h.spine + 1) : String(h.spine + 1)
                    let chapter = contents.last { $0.spine <= h.spine }?.title ?? r.title
                    return "\(chapter) \u{00B7} page \(page)"
                }
            }
        }
        return out
    }
}
