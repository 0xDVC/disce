import BookKit
import Foundation
import MetricKit
import SwiftUI

/// Problem reports: when something goes wrong, including what the reader never sees, such as a highlight saved but
/// drawn nowhere, Disce writes it down and sends it to the update server under the tester's own key, so it can be
/// fixed without anyone filing anything. Nothing is sent until he says yes once, and a report never holds a book's
/// words, his highlights, notes or answers: only what went wrong, where by page number, the build, and the kinds of
/// the last things he did. What he flags in practice is apart from these and has its own yes: it carries the
/// words he flagged, his reason and how the question was made. See docs/PRIVACY.md.
final class Reports: NSObject, MXMetricManagerSubscriber {
    static let shared = Reports()
    /// His answer to whether reports may be sent, as it's saved: unset until he gives one.
    nonisolated enum Consent: String { case send, dont }
    /// Asked in a card in the library on first launch.
    static let consentKey = "ProblemReports"
    static var sending: Bool { UserDefaults.standard.string(forKey: consentKey) == Consent.send.rawValue }

    /// The same for flags, asked at his first one: a yes to reports that hold no words is no yes to ones that do.
    static let flagsKey = "FlagReports"
    /// An invite says where reports go; without one they stay on the Mac.
    static var invited: Bool { endpoint(feed: Updates.feed) != nil }

    /// One problem, as it leaves the Mac.
    nonisolated struct Problem: Codable, Equatable {
        var kind: String
        /// Written by Disce's code, never taken from a book or from what he wrote, except in a flag he sends.
        var detail: String
        var build: String
        var macOS: String
        var at: Date
        var book: String?
        var page: Int?
        var layout: String?
        var theme: String?
        var recent: [Step] = []
        /// A crash's or a hang's call stack, as MetricKit gives it.
        var stack: String?

        nonisolated var flag: Bool { kind.hasSuffix(Reports.flagged) }
    }

    nonisolated static let flagged = " flagged"
    /// Each kind goes on its own yes, and neither on the other's.
    nonisolated static func allowed(_ p: Problem, reports: String?, flags: String?) -> Bool {
        (p.flag ? flags : reports) == Consent.send.rawValue
    }
    private static func allowed(_ p: Problem) -> Bool {
        let d = UserDefaults.standard
        return allowed(p, reports: d.string(forKey: consentKey), flags: d.string(forKey: flagsKey))
    }

    /// One thing he did before it went wrong: its kind and place, without the words.
    nonisolated struct Step: Codable, Equatable {
        var kind: String
        var spine: Int?
        var place: Int?
        var seconds: Double?
        var at: Date
    }

    /// The last things he did in a book, with each event's text, notes and references left out.
    nonisolated static func steps(_ events: [EventLog.Event], last n: Int = 20) -> [Step] {
        events.suffix(n).map { Step(kind: $0.kind, spine: $0.spine, place: $0.place, seconds: $0.seconds, at: $0.at) }
    }

    /// Where a tester's reports go: beside the feed their invite gave, `…/t/<key>/report`.
    nonisolated static func endpoint(feed: String?) -> URL? {
        guard let feed, var url = URL(string: feed), url.lastPathComponent == "appcast.xml" else { return nil }
        url.deleteLastPathComponent()
        return url.appending(path: "report")
    }

    /// Reports not yet delivered, kept across launches: offline, or before the server takes them.
    private let pending = Library.shared.root.appending(path: "Reports.json")
    /// Each kind of problem is reported once a launch, however often it recurs.
    private var seen: Set<String> = []
    private var flushing = false

    private override init() {
        super.init()
        MXMetricManager.shared.add(self)
    }

    /// A problem met now, in this build on this Mac.
    private static func problem(_ kind: String, _ detail: String) -> Problem {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
        return Problem(kind: kind, detail: detail, build: "v\(info("CFBundleShortVersionString"))+\(info("CFBundleVersion"))",
                       macOS: ProcessInfo.processInfo.operatingSystemVersionString, at: .now)
    }

    /// Notes a problem, with the book's context when one is open. Dropped without his yes.
    func note(_ kind: String, _ detail: String, page: Int? = nil, in reader: ReaderModel? = nil) {
        var p = Self.problem(kind, detail)
        p.page = page
        guard Self.allowed(p), seen.insert("\(kind)|\(detail)").inserted else { return }
        if let reader {
            p.book = reader.pdf != nil ? "pdf" : "epub"
            p.layout = reader.settings.layout.rawValue
            p.theme = reader.settings.theme.rawValue + (reader.dark ? " dark" : "")
            // What he did before says nothing about a badly put question.
            if !p.flag { p.recent = Self.steps(EventLog.shared.events(book: reader.record.id)) }
        }
        file(p)
    }

    /// Something he flagged in practice, with its words, since nobody can tell what's wrong with a question unseen.
    /// `words` is nil when they are only the book's.
    func flag(_ f: Flagged, _ what: String, words: String?, how: String, page: Int, in reader: ReaderModel) {
        Task {
            let model = await Gateway.shared.config.quick
            note(what + Self.flagged, Self.detail(f, words: words, how: "\(how), quick model \(model)"), page: page, in: reader)
        }
    }

    /// On one line, his reason first: the start of it is the issue's title. No more of the words than a tutor's longest
    /// message runs to.
    nonisolated static func detail(_ f: Flagged, words: String?, how: String) -> String {
        [f.reason, f.why.isEmpty ? nil : "Why: \(squash(f.why).prefix(1_000))",
         words.map { "It said: \u{201C}\(squash($0).prefix(600))\u{201D}" }, "Made as: \(how)"]
            .compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    private func file(_ p: Problem) {
        var all = load()
        all.append(p)
        save(Array(all.suffix(50)))
        flush()
    }

    /// Sends what's waiting, and keeps it when the server can't be reached or doesn't take it yet.
    func flush() {
        guard !flushing, let url = Self.endpoint(feed: Updates.feed) else { return }
        let all = Self.batch(load().filter(Self.allowed))
        guard !all.isEmpty else { return }
        flushing = true
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? Self.coder.encode(all)
        Task {
            let ok = ((try? await URLSession.shared.data(for: request))?.1 as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            // Only what was sent goes: a report filed while this one was out waits for the next.
            if ok { save(load().filter { !all.contains($0) }) }
            flushing = false
        }
    }

    /// The server takes a megabyte at most: the oldest reports that fit, and the rest next time.
    nonisolated static func batch(_ all: [Problem], under limit: Int = 900_000) -> [Problem] {
        var size = 2, out: [Problem] = []
        for p in all {
            size += ((try? coder.encode(p).count) ?? 0) + 1
            guard size <= limit || out.isEmpty else { break }
            out.append(p)
        }
        return out
    }

    nonisolated static let coder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private func load() -> [Problem] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: pending)).flatMap { try? d.decode([Problem].self, from: $0) } ?? []
    }

    private func save(_ all: [Problem]) {
        if all.isEmpty { try? FileManager.default.removeItem(at: pending) } else { try? Self.coder.encode(all).write(to: pending) }
    }

    /// macOS hands an app its own crashes and hangs on its next launch.
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let found: [(String, String, String)] = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).map { c in
                ("crash", [c.exceptionType.map { "exception \($0)" }, c.signal.map { "signal \($0)" }, c.terminationReason]
                    .compactMap { $0 }.joined(separator: ", "), String(String(decoding: c.callStackTree.jsonRepresentation(), as: UTF8.self).prefix(200_000)))
            } + (payload.hangDiagnostics ?? []).map { h in
                ("hang", "\(Int(h.hangDuration.converted(to: .milliseconds).value)) ms",
                 String(String(decoding: h.callStackTree.jsonRepresentation(), as: UTF8.self).prefix(200_000)))
            }
        }
        guard !found.isEmpty else { return }
        Task { @MainActor in
            for (kind, detail, stack) in found where Self.sending {
                var p = Self.problem(kind, detail)
                p.stack = stack
                file(p)
            }
        }
    }
}
