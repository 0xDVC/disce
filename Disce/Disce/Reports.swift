import Foundation
import MetricKit
import SwiftUI

/// Problem reports: when something goes wrong, including what the reader never sees, such as a highlight saved but
/// drawn nowhere, Disce writes it down and sends it to the update server under the tester's own key, so it can be
/// fixed without anyone filing anything. Nothing is sent until he says yes once, and a report never holds a book's
/// words, his highlights, notes or answers: only what went wrong, where by page number, the build, and the kinds of
/// the last things he did. See PRIVACY.md.
final class Reports: NSObject, MXMetricManagerSubscriber {
    static let shared = Reports()
    /// "send" or "dont"; unset until he answers the first-launch sheet.
    static let consentKey = "ProblemReports"
    static var sending: Bool { UserDefaults.standard.string(forKey: consentKey) == "send" }

    /// One problem, as it leaves the Mac.
    nonisolated struct Problem: Codable, Equatable {
        var kind: String
        /// Written by Disce's code, never taken from a book or from what he wrote.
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

    /// Notes a problem, with the book's context when one is open. Dropped without his yes.
    func note(_ kind: String, _ detail: String, page: Int? = nil, in reader: ReaderModel? = nil) {
        guard Self.sending, seen.insert("\(kind)|\(detail)").inserted else { return }
        let info = Bundle.main.infoDictionary ?? [:]
        var p = Problem(kind: kind, detail: detail,
                        build: "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))",
                        macOS: ProcessInfo.processInfo.operatingSystemVersionString, at: .now, page: page)
        if let reader {
            p.book = reader.pdf != nil ? "pdf" : "epub"
            p.layout = reader.settings.layout.rawValue
            p.theme = reader.settings.theme.rawValue + (reader.dark ? " dark" : "")
            p.recent = Self.steps(EventLog.shared.events(book: reader.record.id))
        }
        file(p)
    }

    private func file(_ p: Problem) {
        var all = load()
        all.append(p)
        save(Array(all.suffix(50)))
        flush()
    }

    /// Sends what's waiting, and keeps it when the server can't be reached or doesn't take it yet.
    func flush() {
        guard Self.sending, !flushing, let url = Self.endpoint(feed: UserDefaults.standard.string(forKey: "UpdateFeed")) else { return }
        let all = Self.batch(load())
        guard !all.isEmpty else { return }
        flushing = true
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? Self.coder.encode(all)
        Task {
            let ok = ((try? await URLSession.shared.data(for: request))?.1 as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            // Only what was sent goes: a report filed while this one was out waits for the next.
            if ok { save(Array(load().dropFirst(all.count))) }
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
                let info = Bundle.main.infoDictionary ?? [:]
                file(Problem(kind: kind, detail: detail,
                             build: "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))",
                             macOS: ProcessInfo.processInfo.operatingSystemVersionString, at: .now, stack: stack))
            }
        }
    }
}
