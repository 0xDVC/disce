import SwiftUI

/// What requests to a model took, as the provider's replies counted it.
nonisolated struct Spend: Codable, Equatable, Sendable {
    var requests = 0
    /// Tokens sent: Disce's instructions, the book's text and any picture, and any the provider kept from last time.
    var sent = 0
    /// Tokens received, the model's thinking among them.
    var received = 0
    var cost = 0.0
    /// Requests with a known price. Fewer than `requests` and the cost is a floor.
    var priced = 0

    static func + (a: Spend, b: Spend) -> Spend {
        Spend(requests: a.requests + b.requests, sent: a.sent + b.sent, received: a.received + b.received,
              cost: a.cost + b.cost, priced: a.priced + b.priced)
    }

    /// Anthropic's dollars per million tokens sent and received, for the two models Disce asks it for (December 2026).
    /// Its replies count tokens and give no price.
    private static let prices = ["claude-sonnet-5-5": (sent: 2.0, received: 10.0), "claude-opus-5-5": (sent: 4.0, received: 20.0)]

    /// One request, from the `usage` in Anthropic's reply. `input_tokens` leaves out instructions kept between requests:
    /// storing them costs 1.25 times the price of sending them for five minutes and twice for an hour, and using them
    /// again 0.05 times, for these two models.
    static func anthropic(_ usage: [String: Any]?, model: String) -> Spend {
        func count(_ key: String) -> Int { usage?[key] as? Int ?? 0 }
        let fresh = count("input_tokens"), stored = count("cache_creation_input_tokens"), again = count("cache_read_input_tokens")
        let hour = (usage?["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"] as? Int ?? 0
        let sent = fresh + stored + again, received = count("output_tokens")
        guard usage != nil, let p = prices[model] else { return Spend(requests: 1, sent: sent, received: received) }
        return Spend(requests: 1, sent: sent, received: received,
                     cost: ((Double(fresh) + 1.25 * Double(stored - hour) + 2 * Double(hour) + 0.05 * Double(again)) * p.sent + Double(received) * p.received) / 1_000_000,
                     priced: 1)
    }

    /// One request, from the `usage` in OpenRouter's reply, which says what it charged.
    static func openRouter(_ usage: [String: Any]?) -> Spend {
        let cost = (usage?["cost"] as? NSNumber)?.doubleValue
        return Spend(requests: 1, sent: usage?["prompt_tokens"] as? Int ?? 0, received: usage?["completion_tokens"] as? Int ?? 0,
                     cost: cost ?? 0, priced: cost == nil ? 0 : 1)
    }
}

/// Every model request's tokens and cost, added up by day, job and model, for Settings' Usage page. It holds counts
/// only, none of the book or his words, and stays on this Mac.
@Observable final class UsageLog {
    static let shared = UsageLog(at: Library.shared.root.appending(path: "usage.json"))

    struct Row: Codable, Equatable {
        /// The start of the day the requests were made.
        let day: Date
        /// The form the model filled in, which says what the request was for.
        let form: String
        let model: String
        var spend: Spend
    }

    private(set) var rows: [Row]
    private let file: URL

    init(at file: URL) {
        self.file = file
        rows = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Row].self, from: $0) } ?? []
    }

    func add(_ spend: Spend, form: String, model: String, at time: Date = .now) {
        let day = Calendar.current.startOfDay(for: time)
        if let i = rows.lastIndex(where: { $0.day == day && $0.form == form && $0.model == model }) {
            rows[i].spend = rows[i].spend + spend
        } else {
            rows.append(Row(day: day, form: form, model: model, spend: spend))
        }
        try? JSONEncoder().encode(rows).write(to: file, options: .atomic)
    }

    /// The last `days` days added up under `name`, dearest first; every day when `days` is nil.
    func totals(days: Int?, now: Date = .now, by name: (Row) -> String) -> [(name: String, spend: Spend)] {
        let from = days.flatMap { Calendar.current.date(byAdding: .day, value: 1 - $0, to: Calendar.current.startOfDay(for: now)) }
        let recent = rows.filter { r in from.map { r.day >= $0 } ?? true }
        return Dictionary(grouping: recent, by: name)
            .map { (name: $0.key, spend: $0.value.map(\.spend).reduce(Spend(), +)) }
            .sorted { ($0.spend.cost, $0.spend.sent + $0.spend.received, $1.name) > ($1.spend.cost, $1.spend.sent + $1.spend.received, $0.name) }
    }

    /// What a request was for, in the names the rest of Disce uses.
    static func job(_ form: String) -> String {
        switch form {
        case Gateway.askForm.name: "Ask"
        case Gateway.holeForm.name: "What you saved for later"
        case Gateway.labelForm.name: "Reading your answers"
        case Gateway.turnForm.name, Gateway.bridgeForm.name, Gateway.connectForm.name: "Tutor"
        case Gateway.conceptForm.name, Gateway.openingForm.name: "Practice questions"
        case Gateway.planForm.name: "Planning Show Me"
        case Gateway.figureForm.name, Gateway.lookForm.name: "Show Me figures"
        case Gateway.checkForm.name: "Checking your key"
        default: "Other"
        }
    }
}

/// Settings' Usage page: what the models have cost, and which jobs and models it went on, dearest first.
struct UsageSettings: View {
    private enum Span: String, CaseIterable {
        case today = "Today", week = "7 Days", month = "30 Days", all = "All"
        var days: Int? { switch self { case .today: 1; case .week: 7; case .month: 30; case .all: nil } }
    }

    @State private var span = Span.month
    private let log = UsageLog.shared

    var body: some View {
        let jobs = log.totals(days: span.days) { UsageLog.job($0.form) }
        let models = log.totals(days: span.days) { $0.model }
        let total = jobs.map(\.spend).reduce(Spend(), +)
        Form {
            Section {
                Picker("Show", selection: $span) {
                    ForEach(Span.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                row("Total", total).fontWeight(.semibold)
            } footer: {
                Text("Counted on this Mac since this page was added. With Anthropic, cost is an estimate from its list prices; OpenRouter says what it charged.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !jobs.isEmpty {
                Section("What It Went On") { ForEach(jobs, id: \.name) { row($0.name, $0.spend) } }
                Section("Models") { ForEach(models, id: \.name) { row($0.name, $0.spend) } }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ name: String, _ s: Spend) -> some View {
        LabeledContent {
            Text(Self.cost(s)).monospacedDigit()
        } label: {
            Text(name)
            Text(s.requests == 0 ? "No requests" : "\(s.requests.formatted()) request\(s.requests == 1 ? "" : "s") \u{00B7} \(Self.tokens(s.sent)) tokens sent \u{00B7} \(Self.tokens(s.received)) received")
                .fontWeight(.regular)
        }
    }

    private static func tokens(_ n: Int) -> String { n.formatted(.number.notation(.compactName)) }

    private static func cost(_ s: Spend) -> String {
        if s.requests > 0, s.priced == 0 { return "No price" }
        if s.cost > 0, s.cost < 0.01 { return "Under $0.01" }
        return (s.priced < s.requests ? "At least " : "") + s.cost.formatted(.currency(code: "USD"))
    }
}
