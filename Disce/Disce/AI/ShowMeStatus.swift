import Foundation
import Observation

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
