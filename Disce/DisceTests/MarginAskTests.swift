import AppKit
import Foundation
import Testing
@testable import Disce

/// The margin ask in a real book's window: what selecting, asking and putting the glass away keep.
@MainActor
struct MarginAskTests {
    static let page = """
        <html xmlns="http://www.w3.org/1999/xhtml"><body><p>one two three four five six seven eight</p></body></html>
        """

    @Test func onlyLettersStartAQuestion() {
        #expect(startsQuestion("w", []))
        #expect(startsQuestion("W", .shift))
        #expect(startsQuestion("é", .option))
        #expect(startsQuestion("日", []))
        #expect(!startsQuestion("c", .command))
        #expect(!startsQuestion("h", [.control, .command]))
        #expect(!startsQuestion(" ", []))
        #expect(!startsQuestion("\u{F702}", []))   // ←
        #expect(!startsQuestion("\u{1B}", []))
        #expect(!startsQuestion(nil, []))
    }

    /// Holds an answer back until it's let go, as a slow model would.
    final class Gate {
        var open = false
        var asked: [(Depth, String)] = []
        /// The passage's words when the question reached the model.
        var words: [String] = []
    }

    /// Answers with `answer`, once the gate is open.
    static func answering(_ model: ReaderModel, _ gate: Gate, _ answer: String = "An answer.") {
        model.reply = { [weak model] depth, q in
            gate.asked.append((depth, q))
            if let id = model?.thinking, let h = model?.mark(id) { gate.words.append(h.text) }
            while !gate.open { try? await Task.sleep(for: .milliseconds(20)) }
            return AskTurn(depth: depth, question: q, answer: answer)
        }
    }

    /// Words of the page selected, as the page script reports them.
    static func select(_ model: ReaderModel, _ start: Int, _ end: Int) {
        let text = "one two three four five six seven eight"
        let a = text.index(text.startIndex, offsetBy: start), b = text.index(text.startIndex, offsetBy: end)
        model.receive(["type": "select", "text": String(text[a..<b]), "start": start, "end": end, "rect": [40.0, 60, 120, 20]])
    }

    static func until(_ done: () -> Bool) async throws {
        for _ in 0..<150 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func selectingSavesNothing() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            let s = try #require(model.selection)
            #expect(model.askStage == .field(.words(PageSelectionKey(s))))
            #expect(model.marks.isEmpty)
        }
    }

    @Test func sendingSavesTheWordsAsAQuestionAndAsks() async throws {
        try await openedBook(Self.page) { model in
            let gate = Gate()
            Self.answering(model, gate, "Because.")
            Self.select(model, 8, 18)
            #expect(model.askSelected(.question, "Why?"))
            #expect(model.marks.count == 1)
            let id = try #require(model.marks.first?.id)
            #expect(model.marks.first?.meaning == .question)
            #expect(model.selection == nil)
            #expect(model.askStage == .thinking(id))
            gate.open = true
            try await Self.until { model.askStage == .answer(id) }
            #expect(model.askStage == .answer(id))
            #expect(model.talks[id]?.last?.answer == "Because.")
            #expect(gate.asked.map(\.1) == ["Why?"])
        }
    }

    @Test func aSecondQuestionWaitsItsTurn() async throws {
        try await openedBook(Self.page) { model in
            let gate = Gate()
            Self.answering(model, gate)
            Self.select(model, 0, 7)
            #expect(model.askSelected(.question, "First?"))
            Self.select(model, 24, 33)
            #expect(!model.askSelected(.question, "Second?"))
            #expect(model.marks.count == 1)
            #expect(model.selection?.start == 24)
            gate.open = true
            try await Self.until { model.thinking == nil }
        }
    }

    @Test func anEmptyQuestionIsNotAsked() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            #expect(!model.askSelected(.question, "  \n"))
            #expect(model.marks.isEmpty)
            #expect(model.selection != nil)
        }
    }

    @Test func overlappingWordsAreAskedAsOne() async throws {
        try await openedBook(Self.page) { model in
            let gate = Gate()
            gate.open = true
            Self.answering(model, gate)
            Self.select(model, 0, 13)
            model.mark(.key)
            try #require(model.marks.count == 1)
            Self.select(model, 8, 23)
            #expect(model.askSelected(.question, "And these?"))
            try await Self.until { !gate.words.isEmpty }
            #expect(model.marks.count == 1)
            #expect(model.marks.first?.text == "one two three four five")
            // Asked about once the joined words were kept, not the words selected alone.
            #expect(gate.words == ["one two three four five"])
            try await Self.until { model.thinking == nil }
        }
    }

    @Test func askingFromTheMenuSavesNothing() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            let before = model.askFocus
            model.focusAsk()
            #expect(model.marks.isEmpty)
            #expect(model.askFocus == before + 1)
            #expect(model.selection != nil)
        }
    }

    @Test func aDotStillMarksWithoutAsking() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            model.mark(.example)
            #expect(model.marks.count == 1)
            #expect(model.marks.first?.meaning == .example)
            #expect(model.askStage == .hidden)
        }
    }

    @Test func aHiddenGlassTakesNoClicks() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            let host = LayerHost(rootView: PageLayer(model: model))
            host.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
            let box = NSView(frame: host.frame)
            box.addSubview(host)
            // The glass where it would stand, from the top as SwiftUI measures it.
            host.rootView.hits.frames[.glass] = CGRect(x: 200, y: 278, width: 300, height: 44)
            let inside = CGPoint(x: 300, y: 300)
            #expect(host.frames[.glass] != nil)
            model.putAwayAsk()
            #expect(model.askStage == .hidden)
            #expect(host.frames[.glass] == nil)
            #expect(host.hitTest(inside) == nil)
        }
    }

    /// The glass beside words selected takes clicks on itself only: a click away on the page reaches the page, which
    /// puts the selection and the glass away. The glass measured the whole layer as its own and took them all.
    @Test func theGlassTakesOnlyItsOwnClicks() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            let host = LayerHost(rootView: PageLayer(model: model))
            let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 800, height: 600), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let box = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            host.frame = box.bounds
            box.addSubview(host)
            window.contentView = box
            window.orderFrontRegardless()
            try await Self.until { (host.frames[.glass]?.width ?? 0) > 1 }
            let glass = try #require(host.frames[.glass])
            #expect(glass.width < 600 && glass.height < 300)
            // The page's far corner, well away from the words and their glass.
            #expect(host.hitTest(CGPoint(x: 790, y: 10)) == nil)
        }
    }

    @Test func closingWhileThinkingKeepsTheAnswer() async throws {
        try await openedBook(Self.page) { model in
            let gate = Gate()
            Self.answering(model, gate, "Kept.")
            Self.select(model, 8, 18)
            #expect(model.askSelected(.question, "Why?"))
            let id = try #require(model.marks.first?.id)
            model.putAwayAsk()
            #expect(model.askStage == .hidden)
            gate.open = true
            try await Self.until { model.thinking == nil }
            #expect(model.talks[id]?.last?.answer == "Kept.")
        }
    }

    @Test func theDotOpensTheConversation() async throws {
        try await openedBook(Self.page) { model in
            let gate = Gate()
            gate.open = true
            Self.answering(model, gate)
            Self.select(model, 8, 18)
            #expect(model.askSelected(.question, "Why?"))
            let id = try #require(model.marks.first?.id)
            try await Self.until { model.askStage == .answer(id) }
            let web = try #require(model.web)
            let dot = "getComputedStyle(document.querySelector('.disce-ask')).visibility"
            // Hidden while the glass is open on it, which folds into it.
            #expect(try await web.evaluateJavaScript(dot) as? String == "hidden")
            model.putAwayAsk()
            try await Task.sleep(for: .milliseconds(100))
            #expect(model.askStage == .hidden)
            #expect(try await web.evaluateJavaScript(dot) as? String == "visible")
            _ = try await web.evaluateJavaScript("document.querySelector('.disce-ask').click(); 1")
            try await Self.until { model.askStage == .answer(id) }
            #expect(model.askStage == .answer(id))
            #expect(model.markRect.width > 0)
        }
    }

    @Test func resizingMovesTheGlassWithItsWords() async throws {
        let words = (0..<60).map { "word\($0)" }.joined(separator: " ")
        let page = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(words)</p></body></html>"
        try await openedBook(page) { model in
            let gate = Gate()
            gate.open = true
            Self.answering(model, gate)
            let start = (words as NSString).range(of: "word40").location
            model.receive(["type": "select", "text": "word40 word41", "start": start, "end": start + 13, "rect": [40.0, 60, 120, 20]])
            #expect(model.askSelected(.question, "Why?"))
            let id = try #require(model.marks.first?.id)
            try await Self.until { model.askStage == .answer(id) }
            let window = try #require(model.web?.window)
            window.setContentSize(CGSize(width: 520, height: 500))
            try await Task.sleep(for: .milliseconds(900))
            let lines = await model.askLines()
            let now = lines.reduce(CGRect.null) { $0.union($1) }
            #expect(!lines.isEmpty)
            #expect(abs(model.markRect.minX - now.minX) < 1 && abs(model.markRect.minY - now.minY) < 1, "\(model.markRect) \(now)")
            #expect(model.askStage == .answer(id))
        }
    }

    @Test func aQuoteOnThePageIsLitWhereItStands() async throws {
        try await openedBook(Self.page) { model in
            let web = try #require(model.web)
            // The words' own boxes, from the page itself rather than from the script under test.
            let own = """
                (() => { const t = document.querySelector('p').firstChild, r = document.createRange();
                r.setStart(t, 8); r.setEnd(t, 23);
                return [...r.getClientRects()].filter(q => q.width > 1).map(q => [q.left, q.top, q.width, q.height]); })()
                """
            let boxes = try #require(try await web.evaluateJavaScript(own) as? [[Double]]).map {
                CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3])
            }
            let lines = await model.quoteLines(Cite(quote: "three four five", spine: model.spine, offset: 8, page: nil))
            #expect(!lines.isEmpty)
            for line in lines {
                #expect(web.bounds.insetBy(dx: -1, dy: -1).contains(line), "\(line)")
                #expect(boxes.contains { abs($0.minX - line.minX) < 2 && abs($0.minY - line.minY) < 2 && abs($0.maxX - line.maxX) < 2 },
                        "\(line) \(boxes)")
            }
            let elsewhere = await model.quoteLines(Cite(quote: "three four five", spine: model.spine + 1, offset: 8, page: nil))
            #expect(elsewhere.isEmpty)
        }
    }

    @Test func whatFollowsAnAnswer() {
        func after(_ d: Depth, beyond: String = "", failed: Bool = false) -> [AskPebble] {
            askPebbles(after: AskTurn(depth: d, question: "q", answer: failed ? "" : "a", beyond: beyond, failed: failed))
        }
        #expect(after(.hint) == [.explain, .deeper, .foldAway])
        #expect(after(.explain) == [.simpler, .deeper, .foldAway])
        #expect(after(.question, beyond: "x") == [.simpler, .deeper, .beyond])
        #expect(after(.deeper, beyond: "x") == [.simpler, .deeper, .foldAway])
        #expect(after(.check, beyond: "x") == [.simpler, .deeper, .beyond, .keep])
        #expect(after(.explain, failed: true) == [.foldAway])
    }

    @Test func puttingAwayTheFieldLeavesNoMark() async throws {
        try await openedBook(Self.page) { model in
            Self.select(model, 8, 18)
            model.putAwayAsk()
            #expect(model.selection == nil)
            #expect(model.marks.isEmpty)
            #expect(model.askStage == .hidden)
        }
    }
}
