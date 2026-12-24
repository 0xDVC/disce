import Foundation

/// One idea the book teaches, found by a model a chapter ahead of Neil's reading and checked by code: its name, the
/// book's own words that state it (found in the text, so it has a place), and the first question asked about it cold.
nonisolated struct Concept: Codable, Hashable, Sendable {
    let name: String
    /// The book's words, exactly as the book has them.
    let quote: String
    /// Asked before any hint, analogy or Ask: its answer places the concept on its rung.
    let question: String
    let spine: Int
    /// Where the quote starts, counted the way the reader script counts.
    let offset: Int
    /// The sentences around the quote: what's shown after he answers, and what his answer is read against.
    let passage: String
    let section: String
    let page: String?
    /// The idea is cause and effect: changing one thing in it changes another. Nil, for ideas saved without it, counts
    /// as true.
    var mechanism: Bool? = nil

    func card(book: String) -> Card {
        Card(id: "\(book)/concept:\(spine):\(offset)", book: book, source: .concept,
             context: [section, page.map { "page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} "),
             cue: question, prompt: mechanism ?? true ? "What happens, and why" : "In your own words",
             answer: passage, lead: nil, note: nil, spine: spine, offset: offset, concept: name, mechanism: mechanism ?? true)
    }
}

/// A stretch of one section, small enough for one request: the unit concepts are written and saved by.
nonisolated struct Chunk: Sendable {
    /// \u{201C}spine:start\u{201D} of its first passage: the same text always has the same key.
    let key: String
    let section: String
    let passages: [Passage]

    var text: String { passages.map { squash($0.text) }.joined(separator: "\n\n") }

    func holds(spine: Int, offset: Int) -> Bool {
        passages.contains { $0.spine == spine && offset >= $0.start && offset < $0.start + ($0.text as NSString).length }
    }

    /// A chapter's passages cut into chunks: one per section, a long section split between paragraphs.
    /// Lists that only point into the book (contents, index, notes) have no ideas to ask about.
    static func cut(_ passages: [Passage], most: Int = 11_000) -> [Chunk] {
        var out: [Chunk] = []
        var run: [Passage] = []
        var size = 0
        func flush() {
            // A heading alone, or a line or two, teaches nothing to ask about.
            if let first = run.first, run.reduce(0, { $0 + $1.text.count }) >= 200 {
                out.append(Chunk(key: "\(first.spine):\(first.start)", section: first.chapter, passages: run))
            }
            run = []
            size = 0
        }
        for p in passages where !SearchIndex.isApparatus(p.chapter) {
            let n = squash(p.text).count + 2
            if let last = run.last, last.chapterKey != p.chapterKey || size + n > most { flush() }
            // A single paragraph longer than a request (a PDF page can be) is cut to fit.
            run.append(n > most ? Passage(spine: p.spine, start: p.start, text: String(p.text.prefix(most - 2)),
                                          chapter: p.chapter, chapterKey: p.chapterKey, page: p.page) : p)
            size += min(n, most)
        }
        flush()
        return out
    }
}

/// Writes concepts and cold questions ahead of Neil's reading with the careful model, once per chunk, and keeps them
/// beside the book. A chunk is written once: what's saved is never asked for again, so a concept's card, and the
/// answers logged against it, keep the same id for good.
actor ConceptWriter {
    @MainActor static let shared = ConceptWriter(gateway: .shared, folder: Library.shared.root.appending(path: "Concepts"))

    /// Off until he turns it on in Settings: each section is a request to the careful model, sent while he only reads.
    /// What's already written stays, and practice keeps using it.
    nonisolated static let key = "writeConcepts"
    nonisolated static var on: Bool { UserDefaults.standard.bool(forKey: key) }

    private let gateway: Gateway
    let folder: URL
    /// Books being written now, so reading on doesn't start a second job beside the first.
    private var running: Set<String> = []

    init(gateway: Gateway, folder: URL) {
        self.gateway = gateway
        self.folder = folder
    }

    /// What a saved chunk holds: its concepts, and which model wrote them under which retention.
    nonisolated struct Saved: Codable, Sendable {
        let concepts: [Concept]
        let model: String
        let retention: String
    }

    nonisolated static func file(_ folder: URL, book: String) -> URL { folder.appending(path: "\(book).json") }

    nonisolated static func load(_ folder: URL, book: String) -> [String: Saved] {
        (try? Data(contentsOf: file(folder, book: book))).flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }

    /// Every concept saved for a book, in reading order.
    nonisolated static func concepts(_ folder: URL, book: String) -> [Concept] {
        load(folder, book: book).values.flatMap(\.concepts).sorted { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
    }

    /// Writes the chunks that aren't saved yet, in the order given. Stops at the first refusal or failed request,
    /// since the next would fail the same way; a reply whose concepts all fail the checks is saved empty.
    /// Returns the error it stopped at, when a request failed. `waiting` when he is waiting for these: a run already going for
    /// the book finishes first, where otherwise it stands in for this one.
    @discardableResult func prepare(book: String, waiting: Bool = false, chunks: @Sendable () -> [Chunk]) async -> (any Error)? {
        while waiting, running.contains(book), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        guard !running.contains(book) else { return nil }
        running.insert(book)
        defer { running.remove(book) }
        // Text another cut of the book already has concepts in (older PDF sections were cut at page breaks) isn't
        // written again, so no idea is asked about twice.
        let saved = Self.load(folder, book: book), have = saved.values.flatMap(\.concepts)
        let todo = chunks().filter { c in saved[c.key] == nil && !have.contains { c.holds(spine: $0.spine, offset: $0.offset) } }
        for chunk in todo {
            // Ideas already found earlier in the same section, so a long section isn't asked about the same idea twice.
            let known = Self.load(folder, book: book).filter { $0.value.concepts.first?.section == chunk.section }
                .values.flatMap(\.concepts).map(\.name)
            let concepts: [Concept]
            do { concepts = try await write(chunk, known: known) } catch { return error }
            var saved = Self.load(folder, book: book)
            saved[chunk.key] = Saved(concepts: concepts, model: await gateway.config.careful, retention: await gateway.config.retention)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(saved).write(to: Self.file(folder, book: book), options: .atomic)
        }
        return nil
    }

    private func write(_ chunk: Chunk, known: [String]) async throws -> [Concept] {
        let earlier = known.isEmpty ? "" : "Already found earlier in this section, so leave these out: \(known.joined(separator: "; "))\n\n"
        let text = "Section: \(chunk.section)\n\n\(earlier)\(chunk.text)"
        let data = try await gateway.fill(Gateway.conceptForm, tier: .ahead, system: Gateway.conceptRules, text: text)
        return Grounding.concepts(data, in: chunk)
    }
}

extension Gateway {
    nonisolated static let conceptForm = Form(name: "concepts", description: "The section's main ideas, each with a cold question.",
                                              schema: Data("""
        {"type": "object", "required": ["concepts"], "additionalProperties": false,
         "properties": {"concepts": {"type": "array", "items": {
           "type": "object", "required": ["name", "quote", "mechanism", "question"], "additionalProperties": false,
           "properties": {
             "name": {"type": "string", "description": "The idea's name in the book's own term, at most six words."},
             "mechanism": {"type": "boolean", "description": "Whether the idea is cause and effect: changing one thing in it changes another."},
             "quote": {"type": "string", "description": "One sentence or clause copied exactly from the text that states the idea."},
             "question": {"type": "string", "description": "One open question, asked before the learner has the book's words."}}}}}}
        """.utf8))

    /// The question rules come from the socratic-tutor skill: one question, open, asked cold, never giving the answer.
    /// A mechanism's question sits on the middle rung of Pearl's ladder of causation, doing: what happens when
    /// something changes takes a working model of it, where what goes with what (seeing) can be passed from memory.
    /// Imagining, whether it would have happened had one thing been different, waits for the what-ifs of rung 3.
    nonisolated static let conceptRules = """
        You read one section of a book a learner is about to study, and pick the ideas in it worth understanding: \
        the two to four ideas the author is teaching here, not passing details, examples or asides. If the section \
        teaches nothing (front matter, a list, a summary of other chapters), return no concepts.
        For each idea:
        - "name": the author's own term for it, at most six words.
        - "quote": the one sentence from the text that best states the idea, copied character for character: \
        running prose that states the idea itself, short where the text allows. Never a caption, figure label, table, \
        equation, or a sentence that only announces or introduces the idea. It must appear in the text exactly as written, \
        including any hyphen where a word breaks across lines; do not fix, shorten inside, or join sentences.
        - "mechanism": true when the idea is cause and effect, so that changing one thing in it changes another (a \
        cause, a loop, a process, a trade-off); false for a definition, a classification, a convention or a fact.
        - "question": one open question a person could answer from understanding the idea, before reading the \
        section, in plain words. For a mechanism, ask what happens when one thing in it changes: a prediction a learner \
        can make only by running the idea in his head (if this changes, what happens to that?), never why something \
        already happened or what goes with what. For any other idea, ask how it works or what it is for. Do not \
        put the author's term, the answer or a hint in the question, do not ask two things, and do not ask for a \
        definition or a phrase to recall. Plain and short: at most 20 words, one clause where you can, ending with a \
        question mark.
        Stay with what the author says. Do not add facts from outside the text.
        """
}

nonisolated extension Grounding {
    /// A filled-in concepts form, keeping only the concepts code can stand behind: a name, a quote found in one
    /// passage of the chunk (which gives it its place), and a single open question that doesn't hand over the quote.
    static func concepts(_ data: Data, in chunk: Chunk) -> [Concept] {
        struct Filled: Decodable {
            struct Item: Decodable { let name: String; let quote: String; let question: String; let mechanism: Bool? }
            let concepts: [Item]
        }
        guard let filled = try? JSONDecoder().decode(Filled.self, from: data) else { return [] }
        var out: [Concept] = []
        let words = vocabulary(chunk.passages.map(\.text).joined(separator: "\n"))
        for c in filled.concepts.prefix(4) {
            let name = squash(c.name), question = squash(c.question)
            let length = question.split(separator: " ").count
            guard !name.isEmpty, name.split(separator: " ").count <= 8, question.hasSuffix("?"),
                  question.filter({ $0 == "?" }).count == 1, (4...24).contains(length), clean(c.quote), c.quote.count <= 280,
                  !echoes(question, c.quote), c.mechanism == false || doing(question) else { continue }
            for p in chunk.passages {
                guard let r = locate(c.quote, in: p.text) else { continue }
                let offset = p.start + r.location
                guard !out.contains(where: { $0.spine == p.spine && $0.offset == offset }) else { break }
                out.append(Concept(name: name, quote: mend((p.text as NSString).substring(with: r), words: words), question: question,
                                   spine: p.spine, offset: offset, passage: sentence(around: r, in: p.text, words: words),
                                   section: chunk.section, page: p.page, mechanism: c.mechanism))
                break
            }
        }
        return out
    }

    /// A question about a mechanism that asks what happens when something changes: it sets the change, and doesn't ask
    /// why something already happened or when it does.
    static func doing(_ question: String) -> Bool {
        question.firstMatch(of: /(?i)\b(if|when|after|once|suppose|without)\b/) != nil
            && question.firstMatch(of: /(?i)^(why|when (do|does|did|is|are|was|were|will|can|could|should|has|have))\b/) == nil
    }

    /// Running prose, not a figure's labels or an equation caught in a PDF's text: mostly letters, no figure or
    /// table numbers, no layout symbols.
    static func clean(_ quote: String) -> Bool {
        let chars = quote.filter { !$0.isWhitespace }
        guard !chars.isEmpty, quote.firstMatch(of: /(?i)\b(figure|fig\.|table)\s+\d/) == nil,
              !quote.contains(where: { "\u{2666}#=\u{00B1}\u{00D7}".contains($0) }) else { return false }
        return Double(chars.filter(\.isLetter).count) / Double(chars.count) >= 0.85
    }

    /// A question that repeats four words running from its quote is handing over the answer.
    static func echoes(_ question: String, _ quote: String, run: Int = 4) -> Bool {
        func words(_ s: String) -> [String] { normalize(s).split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let q = " " + words(question).joined(separator: " ") + " ", w = words(quote)
        guard w.count >= run else { return false }
        return (0...(w.count - run)).contains { q.contains(" " + w[$0..<$0 + run].joined(separator: " ") + " ") }
    }

    /// Where `quote` is in `text`, word for word, in `text`'s UTF-16 units. Spaces and hyphens don't count, since a
    /// PDF's text has its own: it breaks ligatures apart (\u{201C}fi rst\u{201D}, \u{201C}specifi c\u{201D}), runs words on
    /// tight lines together, and keeps the hyphen of a word broken at a line's end, which a model copying the sentence
    /// writes as one word.
    static func locate(_ quote: String, in text: String) -> NSRange? {
        func letters(_ s: String) -> String {
            normalize(s.decomposedStringWithCompatibilityMapping).filter { !$0.isWhitespace && $0 != "-" && $0 != "\u{00AD}" }
        }
        let trimmed = normalize(quote).trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,;: "))
        let q = letters(trimmed)
        // A model copying a PDF's run-together line can send several words as one, so a long enough run counts too.
        guard trimmed.split(separator: " ").count >= fewestWords || q.count >= 20 else { return nil }
        // The text's letters, remembering where each came from.
        var flat = ""
        var from: [Int] = []
        var at = 0
        for ch in text {
            for c in letters(String(ch)) { flat.append(c); from.append(at) }
            at += ch.utf16.count
        }
        guard !q.isEmpty, let r = flat.range(of: q) else { return nil }
        let a = flat.distance(from: flat.startIndex, to: r.lowerBound)
        let b = flat.distance(from: flat.startIndex, to: r.upperBound) - 1
        let end = from[b] + (text as NSString).rangeOfComposedCharacterSequence(at: from[b]).length
        return NSRange(location: from[a], length: end - from[a])
    }

    /// The one sentence holding `r`: all of the book a card shows. A sentence too long to read at a glance gives
    /// way to the quote itself.
    static func sentence(around r: NSRange, in text: String, words: Set<String> = [], most: Int = 320) -> String {
        let s = text as NSString
        var start = r.location
        while start > 0, r.location - start < most, !Self.ends(s, start - 1) { start -= 1 }
        var end = r.location + r.length
        while end < s.length, end - start < most, !Self.ends(s, end) { end += 1 }
        // Cut short of its end, or by the limit going back, it isn't one sentence: the quote stands alone.
        guard end >= s.length || Self.ends(s, end), start == 0 || Self.ends(s, start - 1) else { return mend(s.substring(with: r), words: words) }
        // The previous sentence's closing bracket stays with it; this one's closing quote comes along.
        while start < r.location, Self.closer(s, start) { start += 1 }
        end = min(end + 1, s.length)
        while end < s.length, Self.closer(s, end) { end += 1 }
        return mend(s.substring(with: NSRange(location: start, length: end - start)), words: words)
    }

    private static func closer(_ s: NSString, _ i: Int) -> Bool {
        Unicode.Scalar(s.character(at: i)).map { ")]\"'\u{201D}\u{2019}".unicodeScalars.contains($0) } ?? false
    }

    /// Text for showing: one line, with a PDF's line-end hyphens mended. The book's own words decide each one: the
    /// halves join when the joined word is used elsewhere in it (\u{201C}traf- fic\u{201D} \u{2192} \u{201C}traffic\u{201D}),
    /// and keep their hyphen when both stand alone in it and the joined word doesn't (\u{201C}multiplicative-
    /// decrease\u{201D}). With nothing to go on, they join: most line-end hyphens only split a word.
    static func mend(_ s: String, words: Set<String> = []) -> String {
        squash(s).replacing(/(\p{L}+)- (\p{Ll}+)/) { m in
            let a = String(m.1), b = String(m.2), joined = (a + b).lowercased()
            let keep = !words.contains(joined) && words.contains(a.lowercased()) && words.contains(b.lowercased())
            return keep ? "\(a)-\(b)" : a + b
        }
    }

    /// The words a stretch of the book uses, lowercased, leaving out the halves of words broken across lines, so a
    /// half like \u{201C}fic\u{201D} never counts as a word of its own.
    static func vocabulary(_ text: String) -> Set<String> {
        let whole = text.replacing(/\p{L}+-\s+\p{L}+/, with: " ")
        return Set(whole.lowercased().split { !$0.isLetter }.map(String.init))
    }

    /// A sentence ends here: a full stop, question or exclamation mark followed by white space (or the end).
    private static func ends(_ s: NSString, _ i: Int) -> Bool {
        guard i >= 0, i < s.length, let u = Unicode.Scalar(s.character(at: i)), ".?!".unicodeScalars.contains(u) else { return false }
        // A closing bracket or quote can follow the mark: \u{201C}activity.)\u{201D} still ends the sentence.
        var j = i + 1
        while j < s.length, closer(s, j) { j += 1 }
        guard j < s.length else { return true }
        return Unicode.Scalar(s.character(at: j)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }
}
