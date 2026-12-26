import BookKit
import Foundation

/// How far Ask goes, and he chooses: a simple case, a hint, the whole explanation, or an answer to his own question.
/// From the core doc's rule: hints before answers, and nothing skips ahead on its own.
nonisolated enum Depth: String, Codable, Sendable {
    case question, simpler, hint, explain
    /// One level under the last answer: why it is so, what it rests on, what follows from it.
    case deeper
    /// His own words about the passage rather than a question: told what they have right and what they miss.
    case check

    /// What he asked, as it stands in the exchange.
    var asked: String {
        switch self {
        case .question, .check: ""
        case .simpler: "Give me a simpler case"
        case .hint: "Just a hint"
        case .explain: "Explain it"
        case .deeper: "Go deeper"
        }
    }
}

/// Words of the book an answer rests on, found word for word in the text it was given, with their place.
nonisolated struct Cite: Codable, Sendable, Hashable {
    let quote: String
    let spine: Int
    let offset: Int
    let page: String?
    /// The chapter, when the words come from an earlier one rather than from around his passage.
    var chapter: String? = nil
}

/// Where a later chapter takes up what he asked about. Ask points there and never reads it to him: having the
/// answer handed over before he reaches it takes away the work that makes it stick.
nonisolated struct Signpost: Codable, Sendable, Hashable {
    let chapter: String
    let spine: Int
    let offset: Int
    let page: String?
}

/// One question about a passage and the book's answer to it.
nonisolated struct AskTurn: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    let depth: Depth
    let question: String
    var answer = ""
    var cites: [Cite] = []
    /// General knowledge that makes the book's point clearer, always kept apart from the book's own answer.
    var beyond = ""
    /// Where the book comes back to it later, if it does.
    var ahead: Signpost?
    /// An idea in the answer that is easier to see at work than to read, in words that finish \u{201C}Show me\u{201D}. It is only
    /// offered: nothing is drawn, or paid for, until he takes it up.
    var show: String?
    /// The model couldn't be used or its reply failed the checks.
    var failed = false
    /// Why it couldn't be asked, when it's the key or account and Settings can put it right; nil for a passing failure.
    var why: String?
    /// Why it couldn't be asked when the connection failed, such as \u{201C}This Mac is offline.\u{201D}: nothing to do with the book.
    var trouble: String?
}

nonisolated extension Grounding {
    /// How much of the book Ask sends, well inside one request: the selected words' surroundings, and as much again
    /// from earlier in the book.
    static let askText = 5_000
    static let askEarlier = 5_000
    /// The book's chapter names, so the model knows where each passage sits and what the book's shape is.
    static let askOutline = 1_200

    /// A reply's last field on one line, without the stray mark it sometimes ends in: a tag, or a closing quote or
    /// bracket nothing opened.
    static func tidy(_ s: String) -> String {
        var s = squash(s).replacing(/\s*<\/?br\s*\/?>$/, with: "")
        for (open, close) in [("\u{201C}", "\u{201D}"), ("[", "]")] where s.hasSuffix(close) && !s.contains(open) { s.removeLast() }
        return s
    }

    /// The passages around `i`, nearest first in both directions, kept in reading order, until `most` characters.
    static func around(_ passages: [Passage], at i: Int, most: Int = askText) -> [Passage] {
        guard passages.indices.contains(i) else { return [] }
        var lo = i, hi = i, size = passages[i].text.count
        while true {
            let grew = size
            if hi + 1 < passages.count, size + passages[hi + 1].text.count <= most { hi += 1; size += passages[hi].text.count }
            if lo > 0, size + passages[lo - 1].text.count <= most { lo -= 1; size += passages[lo].text.count }
            if size == grew { break }
        }
        return Array(passages[lo...hi])
    }

    /// The model's answer, kept only when it rests on the book: every quote is found word for word in a passage it was
    /// given (and the ones that aren't are dropped), at least one is left, and the answer is the length asked for.
    static func ask(_ data: Data, depth: Depth, passages: [(text: String, at: Passage, earlier: Bool)]) -> (answer: String, cites: [Cite], beyond: String, check: Bool, show: String?)? {
        struct Filled: Decodable { let check: Bool?; let answer: String; let quotes: [String]; let beyond: String; let show: String? }
        guard let f = try? JSONDecoder().decode(Filled.self, from: data) else { return nil }
        let answer = squash(f.answer)
        let most = switch depth { case .hint: 40; case .explain, .deeper: 140; default: 110 }
        guard (3...most).contains(words(answer)) else { return nil }
        var cites: [Cite] = []
        for q in f.quotes.prefix(3) {
            guard let p = passages.first(where: { quoted(q, in: $0.text) }) else { continue }
            let r = locate(q, in: p.at.text)
            let cite = Cite(quote: squash(q).trimmingCharacters(in: CharacterSet(charactersIn: "\"\u{201C}\u{201D} ")),
                            spine: p.at.spine, offset: p.at.start + (r?.location ?? 0), page: p.at.page,
                            chapter: p.earlier ? p.at.chapter : nil)
            if !cites.contains(where: { $0.quote == cite.quote }) { cites.append(cite) }
        }
        guard !cites.isEmpty else { return nil }
        let beyond = tidy(f.beyond)
        let room = depth == .deeper ? 130 : 70
        return (answer, cites, words(beyond) <= room ? beyond : "", depth == .question && f.check == true,
                // A hint leaves the seeing to him, so it never offers to show what it points at.
                depth == .hint ? nil : showable(f.show ?? ""))
    }

    /// The model's offer as it follows \u{201C}Show me\u{201D}, or nil when it made none or one too long for its line.
    static func showable(_ s: String) -> String? {
        let s = tidy(s).replacing(/^show me\s+/.ignoresCase(), with: "").trimmingCharacters(in: CharacterSet(charactersIn: " .?!"))
        let words = s.split(separator: " ")
        guard (3...12).contains(words.count) else { return nil }
        // \u{201C}How the queue grows\u{201D} follows \u{201C}Show me\u{201D} in lower case; \u{201C}TCP\u{2019}s window\u{201D} and \u{201C}iPhone\u{201D} keep theirs.
        return words[0].dropFirst().contains(where: \.isUppercase) ? s : s.prefix(1).lowercased() + s.dropFirst()
    }
}

extension Gateway {
    nonisolated static let askForm = Form(name: "ask_answer", description: "An answer from the book.", schema: Data("""
        {"type": "object", "required": ["check", "answer", "quotes", "beyond", "show"], "additionalProperties": false,
         "properties": {
           "check": {"type": "boolean", "description": "True when he says what he understood in his own words, false when he asks something."},
           "answer": {"type": "string", "description": "The answer, from the book's text given only."},
           "quotes": {"type": "array", "items": {"type": "string"},
                      "description": "One to three stretches copied exactly from the book's text given that the answer rests on."},
           "beyond": {"type": "string", "description": "General knowledge beyond the book, tied to its point; usually empty."},
           "show": {"type": "string", "description": "What a small working model would show him, finishing the words \u{201C}Show me\u{201D}; empty unless seeing it beats reading it."}}}
        """.utf8))

    /// The book leads: the answer comes from the text around his passage, as its author means it. Anything from
    /// outside the book is kept apart and labelled.
    nonisolated static let askRules = """
        You help one learner understand a passage he selected in the book he is reading. The book leads: answer from \
        the book's text given (BOOK TEXT, around his passage, and EARLIER IN THE BOOK, which he has already read), \
        the way its author means it, not from what you know of the subject.
        - When an earlier passage answers part of his question, or the passage builds on it, use it and say where in \
        a few words, such as \u{201C}as chapter 2 put it\u{201D}. Use it only when it bears on his question.
        - The BOOK OUTLINE only shows where things sit. Never answer from chapter names, and never tell him what a \
        chapter he hasn't reached says.
        - "quotes": one to three short stretches, each at most 30 words, copied exactly from BOOK TEXT or EARLIER IN \
        THE BOOK, that your answer rests on. Where the answer uses them, put the same words inside \u{201C}curly quotes\u{201D}.
        - "beyond": only when something outside the book makes the book's point clearer (a term the book assumes, \
        a real case), one or two sentences of general knowledge, tied to what the book says. If the world disagrees \
        with the book or has moved past it, say so here. Otherwise leave it empty. Never put outside knowledge in "answer".
        - "show": Disce can draw a small working model that he runs and changes. Offer one only when the idea your \
        answer turns on is a mechanism BOOK TEXT itself explains, whose parts move, fill, pass something on or take \
        turns, or whose result shifts as one value changes, so that watching it tells him more than your words did. \
        Then "show" is what he would see, at most 9 plain words that finish the sentence \u{201C}Show me\u{201D}, such as \
        \u{201C}how the queue grows when requests outpace the server\u{201D}. Leave it empty for a definition, a name, a reason, \
        an opinion, a history, advice or a list, for "hint", and for anything already offered under EARLIER, ABOUT \
        THIS PASSAGE. Most answers need none. Never mention the offer in "answer".
        Depth:
        - "question": answer his question directly, at most 90 words. When he isn't asking but saying what he \
        understood, "check" is true and he wants to know how close he is: say which part of his words the book bears \
        out, then the most important thing they get wrong or leave out, with the book's words for it, at most 90 \
        words. Judge his meaning, not his wording. He is saying what HIS PASSAGE says, so only something in HIS \
        PASSAGE itself can be left out: the text around it is there to correct him with, never something he missed. \
        If his words hold all of it, say they are right and why in one or two sentences, and stop. If they get it \
        wrong, say so first, plainly.
        - "simpler": walk him through the passage's idea in one simple, concrete case from everyday life, at most 90 \
        words. Do not restate the passage.
        - "hint": ONE sentence pointing at what to notice in the passage, without explaining it, at most 30 words. \
        Its quote is the words to notice.
        - "explain": explain the passage plainly, as the author means it, at most 120 words.
        - "deeper": he has read the passage and your answers under EARLIER, ABOUT THIS PASSAGE, and wants what lies \
        under them. Never say again what the passage or those answers say, in other words or with a new example. Take \
        the claim that matters most in the last answer and go one level down: why it is so, how it works inside, or \
        what it makes easy and what it makes hard. Give the cause and then what follows from it, in plain words, with \
        one small example worked through when it helps. Asked again, start from the last thing you told \
        him, beyond the book or not, and go a level below that: never ask or answer the same question twice. First see whether \
        the book's text holds that step. If it does, "answer" is the step, at most 120 words. If it doesn't, "answer" is \
        at most 30 words: the one thing in the passage this turns on, then the question it leaves open, asked plainly \
        (\u{201C}Why does that suit text and not pictures?\u{201D}). The whole step then goes in "beyond", which for this depth \
        is at most 110 words and answers that question. Never fill "answer" with what the book does say when it isn't \
        the step, and never open with what the book doesn't say.
        When a picture comes with the request, he is asking about that figure of the book, and his passage is its \
        caption, if it has one. Read the figure as drawn: its parts, labels and arrows. Name what in it you mean (\u{201C}the arrow \
        from the cache to memory\u{201D}); a figure's own words can't be quoted, so the quotes still come from the text.
        Never praise and never say \u{201C}great question\u{201D}. Plain text, no markdown.
        These rules call him "he", but your answer speaks to him: "you", never "he" or "the reader". Never remark that \
        he asked before or is asking again; when his question repeats one under EARLIER, ABOUT THIS PASSAGE, just \
        answer it from another side.
        """

    /// Connection failures worth one more try at once.
    nonisolated static let passing: Set<URLError.Code> = [.networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                                                           .dnsLookupFailed, .secureConnectionFailed]

    /// The book's answer to a question about his passage, or nil when the model can't be used or its reply fails
    /// the checks twice.
    func ask(_ depth: Depth, question: String, selected: String, around: [Passage], earlier read: [Passage] = [],
             outline: String = "", before: [AskTurn], figure: Data? = nil) async -> AskTurn? {
        let book = around.map { (text: Self.shown($0, in: around), at: $0, earlier: false) }
        var back = read.map { (text: Self.shown($0, in: read), at: $0, earlier: true) }
        var said = before.filter { !$0.failed }.map { "\($0.depth == .check ? "He said" : "He asked"): \($0.question)\nYou answered: \($0.answer)"
            + ($0.beyond.isEmpty ? "" : "\nAnd, from beyond the book: \($0.beyond)")
            + ($0.show.map { "\nYou offered to show him \($0)" } ?? "") }
        func request() -> String {
            """
            Depth: \(depth.rawValue)
            \(outline.isEmpty ? "" : "\nBOOK OUTLINE (he is reading the chapter marked >):\n\(outline)\n")\
            \(back.isEmpty ? "" : "\nEARLIER IN THE BOOK (he has read these):\n" + back.map { "[\(Self.place($0.at))]\n\($0.text)" }.joined(separator: "\n\n") + "\n")
            BOOK TEXT (\(around.first?.chapter ?? "the book")):
            \(book.map(\.text).joined(separator: "\n\n"))

            \(figure == nil ? "HIS PASSAGE:" : selected.isEmpty ? "HIS FIGURE is the picture above. The book gives it no caption."
                : "HIS FIGURE'S CAPTION (the figure is the picture above):")
            \(Self.passage(selected))
            \(said.isEmpty ? "" : "\nEARLIER, ABOUT THIS PASSAGE:\n\(said.joined(separator: "\n\n"))\n")
            HIS QUESTION: \(question)
            """
        }
        // A long conversation about the passage leaves less room: earlier passages go, furthest back first, then its
        // own oldest turns, so there is always room for one more question.
        var text = request()
        while text.count > Self.mostText, !(back.isEmpty && said.isEmpty) {
            if back.isEmpty { said.removeFirst() } else { back.removeFirst() }
            text = request()
        }
        for attempt in 0..<2 {
            let data: Data
            do {
                // A plain question is answered as well at medium effort, in under half the time. Going deeper isn't: it needs
                // the thinking to find the level below.
                data = try await fill(Self.askForm, tier: .live, system: Self.askRules, text: text, effort: depth == .question ? "medium" : nil,
                                      images: figure.map { [$0] } ?? [])
            } catch {
                // A key that's refused or out of credit fails every time, so it says so rather than \u{201C}just now\u{201D}.
                if let why = Self.inSettings(error) { return AskTurn(depth: depth, question: question, failed: true, why: why) }
                guard let lost = error as? URLError, lost.code != .cancelled else { return nil }
                // A connection that drops or won't open is often back a moment later: a Mac waking or changing networks, or
                // one the server closed while it sat idle. Not one that timed out: he would wait as long again.
                if attempt == 0, Self.passing.contains(lost.code) {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                // A connection that failed says so: the book had nothing to do with it.
                return AskTurn(depth: depth, question: question, failed: true, trouble: Self.reason(lost))
            }
            if let a = Grounding.ask(data, depth: depth, passages: book + back) {
                return AskTurn(depth: a.check ? .check : depth, question: question, answer: a.answer, cites: a.cites, beyond: a.beyond,
                               show: before.contains { $0.show == a.show } ? nil : a.show)
            }
        }
        return nil
    }

    /// His passage as the model reads it, with its line breaks and indents kept: in code they are part of what it
    /// says. Only runs of spaces inside a line, and spaces at a line's end, go.
    nonisolated static func passage(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                let indent = line.prefix { $0 == " " || $0 == "\t" }
                return indent + squash(String(line.dropFirst(indent.count)))
            }
            .joined(separator: "\n")
    }

    /// Where an earlier passage is, as its label says it: "Chapter 2: Caches · page 40".
    nonisolated static func place(_ p: Passage) -> String {
        placeName(p.chapter, page: p.page)
    }

    /// A passage as the model reads it: one line, and a PDF page's line-end hyphens mended by the words around it.
    nonisolated static func shown(_ p: Passage, in all: [Passage]) -> String {
        guard p.text.contains("-\n") || p.text.contains("- ") else { return squash(p.text) }
        return Grounding.mend(p.text, words: Grounding.vocabulary(all.map(\.text).joined(separator: " ")))
    }
}
