import Foundation
import Testing
@testable import Disce

struct ReportsTests {
    @Test func `a report keeps what he did and where, never the words he read or wrote`() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let events = (0..<25).map { i in
            EventLog.Event(at: at.addingTimeInterval(Double(i)), kind: i == 24 ? "noted" : "read", spine: i, place: 10 * i,
                           ref: "3F2A-highlight", seconds: 30, data: #"{"note":"my private note","text":"the book's words"}"#)
        }
        let steps = Reports.steps(events)
        #expect(steps.count == 20)
        #expect(steps.first?.spine == 5 && steps.last?.kind == "noted")
        let p = Reports.Problem(kind: "highlight not found", detail: "pdf", build: "0.3 (140)", macOS: "26.1", at: at,
                                book: "pdf", page: 24, recent: steps)
        let json = String(decoding: try Reports.coder.encode(p), as: UTF8.self)
        for secret in ["my private note", "the book's words", "3F2A-highlight"] { #expect(!json.contains(secret)) }
    }

    @Test func `a flag says his reason first, then the words he flagged, on one line`() {
        #expect(Reports.detail(Flagged(reason: "Not a question", why: "It's a\ncaption"), words: "\u{201C}Figure 0.1\u{201D}", how: "key highlight, opening question")
            == "Not a question \u{00B7} Why: It's a caption \u{00B7} It said: \u{201C}\u{201C}Figure 0.1\u{201D}\u{201D} \u{00B7} Made as: key highlight, opening question")
        #expect(Reports.detail(Flagged(reason: "Unclear"), words: nil, how: "box") == "Unclear \u{00B7} Made as: box")
    }

    @Test func `a flag goes only on its own yes, and a problem report only on its own`() {
        func p(_ kind: String) -> Reports.Problem { .init(kind: kind, detail: "", build: "", macOS: "", at: .now) }
        for kind in ["question flagged", "new case flagged", "tutor\u{2019}s message flagged"] {
            #expect(!Reports.allowed(p(kind), reports: "send", flags: nil) && Reports.allowed(p(kind), reports: "dont", flags: "send"))
        }
        #expect(!Reports.allowed(p("crash"), reports: nil, flags: "send") && Reports.allowed(p("crash"), reports: "send", flags: "dont"))
    }

    @Test func `reports go beside the tester's feed, and nowhere without one`() {
        #expect(Reports.endpoint(feed: "https://updates.example/t/k3y/appcast.xml")?.absoluteString == "https://updates.example/t/k3y/report")
        #expect(Reports.endpoint(feed: nil) == nil)
        #expect(Reports.endpoint(feed: "https://updates.example/t/k3y") == nil)
    }

    @Test func `a batch stays under the server's megabyte, oldest first, and always moves`() {
        let crash = { (n: Int) in
            Reports.Problem(kind: "crash", detail: "\(n)", build: "", macOS: "", at: .now, stack: String(repeating: "x", count: 200_000))
        }
        let all = (0..<10).map(crash)
        let sent = Reports.batch(all)
        #expect(sent.count == 4 && sent.first?.detail == "0")
        // One report past the limit still goes alone, rather than holding up every report behind it.
        #expect(Reports.batch(all, under: 1_000).count == 1)
    }
}
