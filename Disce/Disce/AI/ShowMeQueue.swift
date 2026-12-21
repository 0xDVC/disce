import SwiftUI

/// Settings' account of Show Me in each book it has worked on: what is being asked for now and for how long, each idea
/// planned in reading order with what came of it, and what the book's requests have cost. Only what is so: a request
/// reports nothing until it's answered, so the one out shows its time, not a bar that would be made up.
///
/// It is something to read, not to set, so it sits under the switch as the explanation does: type on the window's own
/// background, ordered by weight and grey, with no box, rules or colour. Each book is one line saying where it stands;
/// its ideas and cost show when he opens it, one book at a time.
struct ShowMeQueue: View {
    private let status = ShowMeStatus.shared
    private let library = Library.shared
    /// Books shown: the ones worked on most recently.
    private static let books = 3
    /// Ideas shown for a book, from the first not ready.
    private static let rows = 5
    @State private var opened: String?

    var body: some View {
        // Read again whenever the writer saves.
        let _ = status.saves
        let books = Self.recent(library.books.map(\.id), now: status.now)
        VStack(alignment: .leading, spacing: 12) {
            if books.isEmpty {
                Text("Nothing yet").foregroundStyle(.secondary)
            }
            ForEach(books, id: \.self) { id in
                BookQueue(title: library.record(id)?.title ?? "A removed book", saved: FigureWriter.load(FigureWriter.shared.folder, book: id),
                          now: status.now[id], spent: status.spent[id], rows: Self.rows, open: opened == id) {
                    opened = opened == id ? nil : id
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The books with saved plans, the one being written for first, then by when they were last saved.
    private static func recent(_ ids: [String], now: [String: ShowMeStatus.Now]) -> [String] {
        let folder = FigureWriter.shared.folder
        let dated: [(String, Date)] = ids.compactMap { id in
            let url = FigureWriter.file(folder, book: id)
            guard let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
            return (id, now[id] != nil ? .distantFuture : d)
        }
        return dated.sorted { $0.1 > $1.1 }.prefix(books).map(\.0)
    }
}

/// One book's Show Me work: a line with its title and where it stands, which opens to its ideas and what was planned
/// and spent.
private struct BookQueue: View {
    let title: String
    let saved: [String: FigureWriter.Saved]
    let now: ShowMeStatus.Now?
    let spent: ShowMeStatus.Spent?
    let rows: Int
    let open: Bool
    let toggle: () -> Void

    private enum State { case ready, writing, waiting, failed }
    private struct Idea: Identifiable {
        let id: String
        let name: String
        let state: State
    }

    /// Every idea planned, in reading order, with what came of it.
    private var ideas: [Idea] {
        let figures = Dictionary(saved.values.flatMap(\.figures).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let failed = saved.values.reduce(into: Set<String>()) { $0.formUnion($1.failed.keys) }
        let writing: String? = if case .writing(_, let id)? = now?.work { id } else { nil }
        var seen = Set<String>()
        return saved.values.flatMap(\.picks).filter { seen.insert($0.id).inserted }
            .sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
            .map { p in
                let state: State = figures[p.id] != nil ? .ready : p.id == writing ? .writing : failed.contains(p.id) ? .failed : .waiting
                return Idea(id: p.id, name: figures[p.id]?.title ?? p.mechanism, state: state)
            }
    }

    var body: some View {
        let ideas = ideas
        // From a little before the first idea not ready, so the list shows what's coming, not what's long done.
        let first = ideas.firstIndex { $0.state != .ready } ?? ideas.count
        let start = max(0, min(first - 1, ideas.count - rows))
        let shown = ideas[start..<min(ideas.count, start + rows)]
        VStack(alignment: .leading, spacing: 7) {
            Button(action: toggle) {
                HStack(spacing: 5) {
                    Text(title).fontWeight(.semibold).foregroundStyle(.primary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 12)
                    standing(ideas)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                ForEach(shown) { idea in
                    HStack(spacing: 12) {
                        Text(idea.name).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(idea.state == .waiting ? .secondary : .primary)
                        Spacer(minLength: 0)
                        state(idea.state)
                    }
                    .accessibilityElement(children: .combine)
                }
                let foot = [ideas.count > shown.count ? "\(ideas.count - shown.count) more" : nil, cost].compactMap(\.self)
                if !foot.isEmpty { Text(foot.joined(separator: " \u{00B7} ")).foregroundStyle(.secondary) }
            }
        }
    }

    /// Where the book stands, at its line's end: what is being asked for when its rows don't say, else how many are ready.
    @ViewBuilder private func standing(_ ideas: [Idea]) -> some View {
        if let now, case .planning(let n) = now.work {
            working("Planning \(n) section\(n == 1 ? "" : "s")", since: now.since)
        } else if let now, !open {
            working("Writing", since: now.since)
        } else if !ideas.isEmpty {
            Text("\(ideas.filter { $0.state == .ready }.count) of \(ideas.count) ready").monospacedDigit().foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func state(_ state: State) -> some View {
        switch state {
        case .ready: Text("Ready").foregroundStyle(.secondary)
        case .writing: if let now { working("Writing", since: now.since) }
        case .waiting: Text("Waiting").foregroundStyle(.secondary)
        case .failed: Text("Failed").foregroundStyle(.secondary)
        }
    }

    /// The one request out, with how long it has been out, since it says nothing until it's answered.
    private func working(_ what: String, since: Date) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(what).foregroundStyle(.secondary)
            elapsed(since: since)
        }
    }

    private func elapsed(since: Date) -> some View {
        TimelineView(.periodic(from: since, by: 1)) { t in
            Text(Duration.seconds(max(0, t.date.timeIntervalSince(since).rounded(.down))).formatted(.time(pattern: .minuteSecond)))
                .monospacedDigit().foregroundStyle(.secondary)
        }
    }

    /// What the book's requests have taken: dollars where OpenRouter priced them, tokens otherwise.
    private var cost: String? {
        guard let spent, spent.requests > 0 else { return nil }
        guard spent.priced > 0 else { return "\(spent.tokens.formatted()) tokens so far" }
        return "\(spent.priced < spent.requests ? "at least " : "")\(spent.cost.formatted(.currency(code: "USD"))) so far"
    }
}
