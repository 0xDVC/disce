import Foundation
import PDFKit
import SQLite3

/// One passage a search found: where its first matched word is, and how to show it in the sidebar.
nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    let id: Int
    /// Spine file (EPUB) or page index (PDF).
    let spine: Int
    /// The first matched words in the file's text, in UTF-16 units.
    let range: NSRange
    let match: String
    /// Which match of `match` in the file this is, counted the way the page script counts.
    let occurrence: Int
    let chapter: String
    let snippet: [Run]
    let page: String?

    struct Run: Hashable, Sendable {
        let text: String
        let bold: Bool
    }
}

nonisolated struct SearchResults: Sendable {
    var hits: [SearchHit] = []
    /// The words searched instead, when what was typed isn't in the book.
    var correction: String?
}

/// Typing a print page number offers to go straight there.
nonisolated struct PageJump: Hashable, Sendable {
    let label: String
    let spine: Int
    let target: Target
}

/// A paragraph of a book, the unit the index finds and ranks.
nonisolated struct Passage: Sendable {
    let spine: Int
    /// Where it starts in its file's text, in UTF-16 units.
    let start: Int
    let text: String
    let chapter: String
    /// Passages with the same key are grouped under one chapter heading.
    let chapterKey: Int
    let page: String?
}

/// A spine file's text exactly as the reader script sees it (body text nodes, no style or script),
/// with where each block (paragraph, heading, list item) starts and the print-page markers.
nonisolated struct BookText {
    let text: NSString
    let blocks: [Int]
    let pages: [PageAt]
    /// Where each element with an id starts in `text`.
    var ids: [String: Int] = [:]

    struct PageAt {
        let offset: Int
        let label: String
    }
}

nonisolated extension EPUBBook {
    private static let blockNames: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote",
                                                  "dt", "dd", "td", "th", "pre", "figcaption", "section", "aside"]

    func plainText(_ s: Int) -> BookText {
        guard let data = data(spine[s]), let doc = XNode.parse(data), let body = doc.first("body") else {
            return BookText(text: "", blocks: [], pages: [])
        }
        var text = ""
        var count = 0
        var blocks: [Int] = []
        var pages: [BookText.PageAt] = []
        var ids: [String: Int] = [:]
        func walk(_ n: XNode) {
            for p in n.parts {
                switch p {
                case .text(let t):
                    text += t
                    count += t.utf16.count
                case .node(let c):
                    if c.name == "style" || c.name == "script" { continue }
                    if Self.blockNames.contains(c.name) { blocks.append(count) }
                    let id = c.attr("id") ?? ""
                    if !id.isEmpty, ids[id] == nil { ids[id] = count }
                    if (c.attr("role") ?? "").contains("doc-pagebreak") || id.hasPrefix("pg_") {
                        pages.append(.init(offset: count, label: c.attr("aria-label") ?? c.attr("title") ?? String(id.dropFirst(3))))
                    }
                    walk(c)
                }
            }
        }
        walk(body)
        return BookText(text: text as NSString, blocks: blocks, pages: pages, ids: ids)
    }

    /// Every non-empty block of the book (or of the spine files in `files`), in reading order, under the chapter it
    /// belongs to.
    func passages(_ files: Range<Int>? = nil) -> [Passage] {
        var out: [Passage] = []
        var lastPage: String?
        for s in files?.clamped(to: spine.indices) ?? spine.indices {
            let t = plainText(s)
            let chapter = chapters(s, t)
            let cuts = [0] + t.blocks + [t.text.length]
            for (a, b) in zip(cuts, cuts.dropFirst()) where b > a {
                let piece = t.text.substring(with: NSRange(location: a, length: b - a))
                guard piece.contains(where: { !$0.isWhitespace }) else { continue }
                let head = chapter(a)
                out.append(Passage(spine: s, start: a, text: piece, chapter: head?.title ?? title, chapterKey: head?.id ?? -1,
                                   page: t.pages.last { $0.offset <= a }?.label ?? lastPage))
            }
            lastPage = t.pages.last?.label ?? lastPage
        }
        return out
    }

    /// The chapter each place in spine file `s` (whose text is `t`) belongs to. The entry that opens the file names it;
    /// a file with none belongs to the one before. A book that keeps several chapters in one file (Project
    /// Gutenberg's do) points its contents at their places in it, so a chapter as high in the contents as the file's
    /// first starts where its id is. A section deeper than that stays in its chapter.
    func chapters(_ s: Int, _ t: BookText) -> (Int) -> ContentsEntry? {
        let opening = contents.first { !$0.detected && $0.spine == s }
        let starts = contents.compactMap { e -> (at: Int, entry: ContentsEntry)? in
            guard !e.detected, e.spine == s, let opening, e.depth <= opening.depth, case .id(let id) = e.target,
                  let at = t.ids[id] else { return nil }
            return (at, e)
        }
        let before = contents.last { !$0.detected && $0.spine < s }
        return { a in starts.last { $0.at <= a }?.entry ?? opening ?? before }
    }

    /// A print page number typed into search ("24", "xi").
    func pageJump(_ query: String) -> PageJump? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty, q.count <= 6 else { return nil }
        for (s, list) in pageMarkers.enumerated() {
            if let m = list.first(where: { $0.label.lowercased() == q }) { return PageJump(label: m.label, spine: s, target: .id(m.id)) }
        }
        return nil
    }

    /// Words in order, any run of white space between them; the same pattern runs in the page script.
    static func searchPattern(_ query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        return words.isEmpty ? nil : words.joined(separator: "\\s+")
    }
}

/// A PDF's pages as passages, under the outline entry each part falls in. A page where a section starts is cut at
/// the section's heading: the words above it end the section before, which otherwise runs on under the next one's page
/// and is left a sentence long. Without the heading on the page, the section starts at the page's top.
/// Running heads (\u{201C}3.7 \u{2022} TCP CONGESTION CONTROL 263\u{201D}) are left out: a first line whose letters repeat atop
/// three or more pages is the book's furniture, not its text. A passage still starts at its offset in the page's text.
nonisolated func pdfPassages(_ pdf: PDFDocument, title: String, pages range: Range<Int>? = nil) -> [Passage] {
    let labels = printedPageLabels(pdf)
    let contents = ReaderModel.outline(of: pdf, labels: labels)
    let indices = range?.clamped(to: 0..<pdf.pageCount) ?? 0..<pdf.pageCount
    let pages = indices.map { pdf.page(at: $0)?.string ?? "" }
    func firstLine(_ s: String) -> Substring { s.prefix { $0 != "\n" && $0 != "\r" } }
    func key(_ line: Substring) -> String { String(line.lowercased().filter(\.isLetter)) }
    var seen: [String: Int] = [:]
    for s in pages { let k = key(firstLine(s)); if !k.isEmpty { seen[k, default: 0] += 1 } }
    return pages.enumerated().flatMap { k, s -> [Passage] in
        let i = indices.lowerBound + k
        let line = firstLine(s)
        let skip = (seen[key(line)] ?? 0) >= 3 ? line.utf16.count : 0
        let ns = s as NSString
        // Where each part of the page starts, in outline order: the section running on from before, then each that
        // starts here. A heading that isn't found starts where the one before it did, so the parts stay in order.
        var cuts: [(at: Int, head: ContentsEntry?)] = [(skip, contents.last { $0.spine < i })]
        for e in contents where e.spine == i {
            let last = cuts[cuts.count - 1].at
            let heading = headingOffset([e.number.map { "\($0) \(e.title)" }, e.title].compactMap { $0 }, in: s, after: skip)
            cuts.append((heading.map { max($0, last) } ?? last, e))
        }
        return cuts.indices.compactMap { j in
            let end = j + 1 < cuts.count ? cuts[j + 1].at : ns.length, (at, head) = cuts[j]
            let text = ns.substring(with: NSRange(location: at, length: end - at))
            guard text.contains(where: { !$0.isWhitespace }) else { return nil }
            return Passage(spine: i, start: at, text: text, chapter: head?.title ?? title, chapterKey: head?.id ?? -1,
                           page: labels[i])
        }
    }
}

/// Where a section's heading starts in its page's text: the last run of up to three whole lines whose letters and
/// digits are one of its titles (\u{201C}1 Introduction\u{201D}, \u{201C}Introduction\u{201D}), so a running head that also carries a page
/// number (\u{201C}1.4.2 End-to-End Metrics 37\u{201D}) never counts. Broken ligatures (\u{201C}fi rst\u{201D}) and a title wrapped over two
/// lines still match. Nil when it isn't there.
nonisolated func headingOffset(_ titles: [String], in text: String, after skip: Int = 0) -> Int? {
    func bare(_ s: String) -> String { String(s.decomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }) }
    let wants = Set(titles.map(bare).filter { !$0.isEmpty })
    guard !wants.isEmpty else { return nil }
    let ns = text as NSString
    // A PDF whose outline leaves out the numbers still prints them: "2.1 Pretraining Data" is the heading of
    // "Pretraining Data". One section number may lead the line; a page number and a section number may not.
    let number = /^\s*(?:\d+|[A-Z])(?:\.\d+)*\.?\s+/
    var lines: [(at: Int, bare: String, unnumbered: String)] = []
    ns.enumerateSubstrings(in: NSRange(location: skip, length: ns.length - skip), options: .byLines) { line, r, _, _ in
        let l = line ?? ""
        lines.append((r.location, bare(l), bare(l.replacing(number, with: "", maxReplacements: 1))))
    }
    var found: Int?
    for s in lines.indices where !lines[s].bare.isEmpty {
        for first in Set([lines[s].bare, lines[s].unnumbered]) where !first.isEmpty {
            var run = first
            for l in lines[s + 1..<min(lines.count, s + 3)] {
                if wants.contains(run) || !wants.contains(where: { $0.hasPrefix(run) }) { break }
                run += l.bare
            }
            if wants.contains(run) { found = lines[s].at }
        }
    }
    return found
}

/// The page number printed on each page of a PDF. A PDF that numbers its own pages keeps its numbers.
/// One that doesn't (its pages are just 1, 2, 3\u{2026}) gets them from the numbers in its running heads and feet,
/// so \u{201C}p. 396\u{201D} matches the paper book. Pages before page 1, such as the cover, get none. A paper from a
/// conference's proceedings starts past page 1 (Firecracker starts on 419), so its numbers run ahead of its pages.
nonisolated func printedPageLabels(_ pdf: PDFDocument) -> [String?] {
    let n = pdf.pageCount
    // Some PDFs label every page with an empty string, which numbers nothing.
    let own = (0..<n).map { pdf.page(at: $0)?.label.flatMap { $0.isEmpty ? nil : $0 } }
    guard own.indices.allSatisfy({ own[$0] == nil || own[$0] == String($0 + 1) }) else { return own }
    // Reading 40 pages spread through the book is enough to see the offset, and costs a fraction of reading them all.
    var edges: [Int: String] = [:]
    for i in stride(from: 0, to: n, by: max(1, n / 40)) {
        let lines = (pdf.page(at: i)?.string ?? "").split(whereSeparator: \.isNewline).filter { $0.contains { !$0.isWhitespace } }
        if let first = lines.first, let last = lines.last { edges[i] = first + "\n" + last }
    }
    guard let offset = printedPageOffset(edges), offset != 0 else { return own }
    return (0..<n).map { (i: Int) -> String? in
        let printed = i + 1 - offset
        return printed >= 1 ? String(printed) : nil
    }
}

/// How many pages come before printed page 1, from the first and last lines of sampled pages (keyed by page index):
/// a number at the start or end of either line is a page number when most pages agree on the same offset.
nonisolated func printedPageOffset(_ edges: [Int: String]) -> Int? {
    var votes: [Int: Int] = [:]
    for (i, text) in edges {
        var seen: Set<Int> = []
        for line in text.split(separator: "\n") {
            for m in [line.firstMatch(of: /^\s*(\d{1,4})(?!\d)/)?.1, line.firstMatch(of: /(?:^|\D)(\d{1,4})\s*$/)?.1] {
                if let m, let p = Int(m), seen.insert(i + 1 - p).inserted { votes[i + 1 - p, default: 0] += 1 }
            }
        }
    }
    guard let best = votes.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }), best.value >= max(3, edges.count / 3) else { return nil }
    return best.key
}

/// SQLite full-text search (FTS5) over one book's passages, saved next to the book.
/// Words match in any form ("stocks" finds "stock"), accents are ignored, the last word matches as a prefix
/// while you type, and a word that isn't in the book is searched as the nearest word that is.
actor SearchIndex {
    /// Bump when passages, tokenizing or the tables change; older saved indexes are then rebuilt on open.
    nonisolated static let format: Int32 = 4

    private let db: OpaquePointer?
    private let passages: [Passage]
    /// How often each word appears, for correcting typos.
    private let words: [String: Int]
    /// Where each matched word occurs in a file, so a hit can say which occurrence it is.
    private var places: [String: [Int]] = [:]

    /// Opens the index saved at `url`, building and saving it first when it's missing or from an older format.
    /// With no `url` (tests), the index lives in memory.
    init(at url: URL?, _ passages: sending () -> [Passage]) {
        var db = url.flatMap { Self.open($0.path) }
        if db == nil {
            if let url { Self.save(to: url, passages); db = Self.open(url.path) }
            if db == nil { db = Self.write(passages(), to: ":memory:") }
        }
        var list: [Passage] = []
        var words: [String: Int] = [:]
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT spine, start, text, chapter, chapterKey, page FROM passage ORDER BY id", -1, &stmt, nil)
        while sqlite3_step(stmt) == SQLITE_ROW {
            list.append(Passage(spine: Int(sqlite3_column_int64(stmt, 0)), start: Int(sqlite3_column_int64(stmt, 1)),
                                text: String(cString: sqlite3_column_text(stmt, 2)), chapter: String(cString: sqlite3_column_text(stmt, 3)),
                                chapterKey: Int(sqlite3_column_int64(stmt, 4)),
                                page: sqlite3_column_text(stmt, 5).map { String(cString: $0) }))
        }
        sqlite3_finalize(stmt)
        sqlite3_prepare_v2(db, "SELECT w, n FROM word", -1, &stmt, nil)
        while sqlite3_step(stmt) == SQLITE_ROW { words[String(cString: sqlite3_column_text(stmt, 0))] = Int(sqlite3_column_int64(stmt, 1)) }
        sqlite3_finalize(stmt)
        self.db = db
        self.passages = list
        self.words = words
    }

    init(_ passages: [Passage]) { self.init(at: nil) { passages } }

    isolated deinit { sqlite3_close(db) }

    /// Builds and saves a book's index unless a current one is already there. The file appears whole or not at all.
    nonisolated static func save(to url: URL, _ passages: () -> [Passage]) {
        if let db = open(url.path) { sqlite3_close(db); return }
        let tmp = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).tmp")
        guard let db = write(passages(), to: tmp.path) else { try? FileManager.default.removeItem(at: tmp); return }
        sqlite3_close(db)
        // A book opened as it's added is indexed twice at once, by the import and by its window. The first to finish
        // is kept: SQLite won't read a file replaced while it's open, and every search in that window found nothing.
        if renamex_np(tmp.path, url.path, UInt32(RENAME_EXCL)) == 0 { return }
        if let db = open(url.path) { sqlite3_close(db) } else if rename(tmp.path, url.path) == 0 { return }
        try? FileManager.default.removeItem(at: tmp)
    }

    private nonisolated static func open(_ path: String) -> OpaquePointer? {
        var db: OpaquePointer?
        guard FileManager.default.fileExists(atPath: path),
              sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil)
        let version = sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int(stmt, 0) : 0
        sqlite3_finalize(stmt)
        guard version == format else { sqlite3_close(db); return nil }
        return db
    }

    /// The passages and their words, with an FTS5 index that reads its text from the passage table rather than keeping a copy.
    private nonisolated static func write(_ passages: [Passage], to path: String) -> OpaquePointer? {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK else { sqlite3_close(db); return nil }
        let schema = """
            PRAGMA journal_mode = OFF;
            CREATE TABLE passage(id INTEGER PRIMARY KEY, spine INT, start INT, text TEXT, chapter TEXT, chapterKey INT, page TEXT);
            CREATE VIRTUAL TABLE p USING fts5(text, content = 'passage', content_rowid = 'id',
                                              tokenize = 'porter unicode61 remove_diacritics 2');
            CREATE TABLE word(w TEXT PRIMARY KEY, n INT) WITHOUT ROWID;
            BEGIN;
            """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        var row: OpaquePointer?, fts: OpaquePointer?, word: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO passage VALUES (?, ?, ?, ?, ?, ?, ?)", -1, &row, nil)
        sqlite3_prepare_v2(db, "INSERT INTO p(rowid, text) VALUES (?, ?)", -1, &fts, nil)
        sqlite3_prepare_v2(db, "INSERT INTO word VALUES (?, ?)", -1, &word, nil)
        var words: [String: Int] = [:]
        for (i, p) in passages.enumerated() {
            sqlite3_bind_int64(row, 1, Int64(i))
            sqlite3_bind_int64(row, 2, Int64(p.spine))
            sqlite3_bind_int64(row, 3, Int64(p.start))
            sqlite3_bind_text(row, 4, p.text, -1, transient)
            sqlite3_bind_text(row, 5, p.chapter, -1, transient)
            sqlite3_bind_int64(row, 6, Int64(p.chapterKey))
            if let page = p.page { sqlite3_bind_text(row, 7, page, -1, transient) } else { sqlite3_bind_null(row, 7) }
            sqlite3_step(row); sqlite3_reset(row)
            sqlite3_bind_int64(fts, 1, Int64(i))
            sqlite3_bind_text(fts, 2, p.text, -1, transient)
            sqlite3_step(fts); sqlite3_reset(fts)
            for w in terms(p.text) where w.count >= 3 { words[w, default: 0] += 1 }
        }
        for (w, n) in words {
            sqlite3_bind_text(word, 1, w, -1, transient)
            sqlite3_bind_int64(word, 2, Int64(n))
            sqlite3_step(word); sqlite3_reset(word)
        }
        [row, fts, word].forEach { sqlite3_finalize($0) }
        let ok = sqlite3_exec(db, "COMMIT; INSERT INTO p(p) VALUES ('optimize'); PRAGMA user_version = \(format)", nil, nil, nil) == SQLITE_OK
        guard ok else { sqlite3_close(db); return nil }
        return db
    }

    func search(_ query: String, limit: Int = 200) -> SearchResults {
        let terms = Self.terms(query)
        guard !terms.isEmpty else { return SearchResults() }
        let prefix = !(query.last?.isWhitespace ?? true)
        var rows = match(terms, prefix: prefix)
        var correction: String?
        if rows.isEmpty {
            let fixed = terms.enumerated().map { i, w in known(w, prefix: prefix && i == terms.count - 1) ? w : nearest(w) ?? w }
            if fixed != terms {
                rows = match(fixed, prefix: false)
                if !rows.isEmpty { correction = fixed.joined(separator: " ") }
            }
        }

        // Chapters come in order of how much they're about the words (summed BM25, lower is better),
        // after every chapter of the book itself: an index or reference list names everything and teaches nothing.
        // Inside a chapter, passages stay in reading order.
        var score: [Int: Double] = [:]
        for r in rows { score[passages[r.row].chapterKey, default: 0] += r.score }
        let ordered = rows.sorted { a, b in
            let pa = passages[a.row], pb = passages[b.row]
            if pa.chapterKey != pb.chapterKey {
                let ba = Self.isApparatus(pa.chapter), bb = Self.isApparatus(pb.chapter)
                if ba != bb { return bb }
                return (score[pa.chapterKey]!, pa.spine) < (score[pb.chapterKey]!, pb.spine)
            }
            return (pa.spine, pa.start) < (pb.spine, pb.start)
        }
        var hits: [SearchHit] = []
        for r in ordered.prefix(limit) {
            let p = passages[r.row]
            let (plain, marks) = Self.unmark(r.marked)
            guard var first = marks.first else { continue }
            let text = plain as NSString
            // Matched words with only spaces or a hyphen between them (\u{201C}three-way handshake\u{201D}) are marked as one phrase.
            for m in marks.dropFirst() {
                let gap = NSRange(location: NSMaxRange(first), length: m.location - NSMaxRange(first))
                guard gap.length > 0, gap.length <= 3,
                      text.substring(with: gap).allSatisfy({ $0.isWhitespace || "-\u{2010}\u{2011}\u{2013}".contains($0) }) else { break }
                first = NSUnionRange(first, m)
            }
            let word = text.substring(with: first)
            let at = p.start + first.location
            hits.append(SearchHit(id: hits.count, spine: p.spine, range: NSRange(location: at, length: first.length), match: word,
                                  occurrence: occurrence(of: word, at: at, in: p.spine), chapter: p.chapter,
                                  snippet: Self.snippet(text, marks), page: p.page))
        }
        return SearchResults(hits: hits, correction: correction)
    }

    // MARK: Ask's reading of the rest of the book

    /// The longest stretch of one passage Ask is given from elsewhere in the book: about a page.
    nonisolated static let excerptLength = 1_600

    /// What else in the book bears on a question about a passage, for Ask. `earlier`: up to five passages before
    /// `from`, which he has read, that best match the question's rarest words (BM25), together at most `most`
    /// characters, in reading order. `ahead`: the place after `to` where another chapter takes up the question, which
    /// Ask only points to and never reads to him. Only passages that teach are used (`teaches`).
    ///
    /// Words alone, not Apple's on-device sentence embedding: on a 238-page textbook the words found the passage a
    /// question leaned on every time, and adding meaning only let glossaries and exercises in.
    func related(to question: String, from: Position, to: Position, chapterKey: Int, most: Int)
        -> (earlier: [Passage], ahead: Passage?) {
        // The question's rarest words in this book say what it's about; "the" and "why" say nothing.
        let key = Set(Self.terms(question).filter { $0.count >= 3 && !Self.common.contains($0) && words[$0] != nil })
            .sorted { (words[$0]!, $0) < (words[$1]!, $1) }.prefix(8)
        guard !key.isEmpty else { return ([], nil) }
        let rows = anyOf(Array(key)).map { passages[$0] }.filter(Self.teaches)
        var earlier: [Passage] = [], size = 0
        for p in rows where (p.spine, p.start) < (from.spine, from.offset) {
            let cut = Self.excerpt(p, around: Array(key))
            guard size + cut.text.count <= most else { continue }
            earlier.append(cut)
            size += cut.text.count
            if earlier.count == 5 { break }
        }
        earlier.sort { ($0.spine, $0.start) < ($1.spine, $1.start) }
        // Pointing ahead needs at least half the question's words, and two, so a word that recurs everywhere
        // doesn't send him off.
        let need = min(key.count, max(2, (key.count + 1) / 2))
        let ahead = rows.first { p in
            (p.spine, p.start) > (to.spine, to.offset) && p.chapterKey != chapterKey
                && Set(Self.terms(p.text)).intersection(key).count >= need
        }
        return (earlier, ahead)
    }

    /// Passages that have any of `terms`, best first (BM25).
    private func anyOf(_ terms: [String]) -> [Int] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rowid FROM p WHERE p MATCH ? ORDER BY rank LIMIT 400", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, terms.map { "\"\($0)\"" }.joined(separator: " OR "), -1, Self.transient)
        var out: [Int] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(Int(sqlite3_column_int64(stmt, 0))) }
        return out
    }

    /// A long passage (a PDF page) cut to about a page around the first of `terms` in it, rarest first, at word
    /// boundaries. Its start moves with it, so quotes from it are still found at their place in the book.
    nonisolated static func excerpt(_ p: Passage, around terms: [String]) -> Passage {
        let text = p.text as NSString
        guard text.length > excerptLength else { return p }
        let hit = terms.lazy.map { text.range(of: $0, options: .caseInsensitive).location }.first { $0 != NSNotFound } ?? 0
        var lo = max(0, min(hit - excerptLength / 3, text.length - excerptLength)), hi = min(text.length, lo + excerptLength)
        let space = CharacterSet.whitespacesAndNewlines
        if lo > 0 { let r = text.rangeOfCharacter(from: space, range: NSRange(location: lo, length: hi - lo)); if r.location != NSNotFound { lo = NSMaxRange(r) } }
        if hi < text.length {
            let r = text.rangeOfCharacter(from: space, options: .backwards, range: NSRange(location: lo, length: hi - lo))
            if r.location != NSNotFound { hi = r.location }
        }
        return Passage(spine: p.spine, start: p.start + lo, text: text.substring(with: NSRange(location: lo, length: hi - lo)),
                       chapter: p.chapter, chapterKey: p.chapterKey, page: p.page)
    }

    /// Whether a passage is the book teaching, worth giving Ask: not the cover, title page or anything else before
    /// the first chapter, not a preface's thanks, not the contents, index or references, and not a stray running head.
    nonisolated static func teaches(_ p: Passage) -> Bool {
        let t = p.chapter.lowercased().trimmingCharacters(in: .whitespaces)
        let front = ["preface", "foreword", "acknowledg", "contributor", "about the author", "copyright", "dedication",
                     "praise for", "title page", "cover"].contains { t.hasPrefix($0) }
        return p.chapterKey >= 0 && !front && !isApparatus(p.chapter) && p.text.count >= 80
    }

    /// Words a question is made of but isn't about.
    private nonisolated static let common: Set<String> = [
        "the", "and", "for", "that", "this", "with", "what", "why", "how", "does", "did", "are", "was", "were", "from",
        "have", "has", "had", "its", "not", "but", "can", "you", "your", "about", "into", "than", "then", "when",
        "which", "who", "where", "there", "their", "they", "them", "been", "being", "also", "more", "most", "some",
        "such", "only", "other", "these", "those", "would", "could", "should", "will", "just", "like", "mean",
        "means", "here", "doesn", "don", "isn", "way", "very", "one", "all", "any", "each", "same", "say", "says",
        "said", "get", "use", "used", "make", "made", "it's", "his", "her", "him", "she", "our", "out", "too",
        "again", "help", "understand", "explain", "still", "thing", "things", "work", "works", "different",
        "difference", "better", "worse", "idea", "part", "point", "really", "something", "anything", "know",
    ]

    private func match(_ terms: [String], prefix: Bool) -> [(row: Int, marked: String, score: Double)] {
        let q = terms.enumerated().map { i, t in "\"\(t)\"" + (prefix && i == terms.count - 1 ? "*" : "") }.joined(separator: " ")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rowid, highlight(p, 0, char(1), char(2)), bm25(p) FROM p WHERE p MATCH ? ORDER BY rank LIMIT 1000",
                                 -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, q, -1, Self.transient)
        var out: [(Int, String, Double)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((Int(sqlite3_column_int64(stmt, 0)), String(cString: sqlite3_column_text(stmt, 1)), sqlite3_column_double(stmt, 2)))
        }
        return out
    }

    private func known(_ w: String, prefix: Bool) -> Bool {
        words[w] != nil || w.count < 3 || (prefix && words.keys.contains { $0.hasPrefix(w) })
    }

    /// The most common word in the book within one edit (two for longer words) of `w`.
    private func nearest(_ w: String) -> String? {
        let limit = w.count <= 4 ? 1 : 2
        var best: (word: String, d: Int, n: Int)?
        for (c, n) in words where abs(c.count - w.count) <= limit {
            let d = Self.distance(w, c)
            if d <= limit, best == nil || (d, -n) < (best!.d, -best!.n) { best = (c, d, n) }
        }
        return best?.word
    }

    private func occurrence(of word: String, at offset: Int, in spine: Int) -> Int {
        let key = "\(spine)\u{0}\(word.lowercased())"
        if places[key] == nil, let pattern = EPUBBook.searchPattern(word),
           let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            places[key] = passages.filter { $0.spine == spine }.flatMap { p in
                re.matches(in: p.text, range: NSRange(location: 0, length: (p.text as NSString).length)).map { p.start + $0.range.location }
            }
        }
        return places[key]?.firstIndex { $0 >= offset } ?? 0
    }

    private nonisolated static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Pages that list the book rather than teach it: contents, index, references, notes.
    nonisolated static func isApparatus(_ chapter: String) -> Bool {
        let t = chapter.lowercased().trimmingCharacters(in: .whitespaces)
        return ["contents", "table of contents", "brief contents"].contains(t)
            || ["index", "references", "bibliography", "notes", "endnotes", "glossary", "works cited"].contains { t.hasPrefix($0) }
    }

    /// Lowercased words, split the way the index's tokenizer splits them.
    nonisolated static func terms(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The text without highlight()'s \u{1}…\u{2} markers, and where they were, in UTF-16 units.
    nonisolated static func unmark(_ s: String) -> (String, [NSRange]) {
        var out = String.UnicodeScalarView()
        var n = 0, open = 0
        var ranges: [NSRange] = []
        for c in s.unicodeScalars {
            switch c {
            case "\u{1}": open = n
            case "\u{2}": ranges.append(NSRange(location: open, length: n - open))
            default: out.append(c); n += c.utf16.count
            }
        }
        return (String(out), ranges)
    }

    /// The first match with some words either side, cut at word boundaries, every matched word in bold.
    nonisolated static func snippet(_ text: NSString, _ marks: [NSRange]) -> [SearchHit.Run] {
        let r = marks[0]
        var start = max(0, r.location - 30), end = min(text.length, NSMaxRange(r) + 140)
        if start > 0 {
            let sp = text.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: start, length: r.location - start))
            if sp.location != NSNotFound { start = NSMaxRange(sp) }
        }
        if end < text.length {
            let sp = text.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards,
                                           range: NSRange(location: NSMaxRange(r), length: end - NSMaxRange(r)))
            if sp.location != NSNotFound { end = sp.location }
        }
        var runs: [SearchHit.Run] = []
        var cursor = start
        func add(_ a: Int, _ b: Int, _ bold: Bool) {
            guard b > a else { return }
            let s = text.substring(with: NSRange(location: a, length: b - a))
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            runs.append(.init(text: s, bold: bold))
        }
        for m in marks where m.location >= cursor && NSMaxRange(m) <= end {
            add(cursor, m.location, false)
            add(m.location, NSMaxRange(m), true)
            cursor = NSMaxRange(m)
        }
        add(cursor, end, false)
        if let f = runs.first { runs[0] = .init(text: (start > 0 ? "\u{2026}" : "") + f.text.drop { $0 == " " }, bold: f.bold) }
        if let l = runs.last {
            let t = String(l.text.reversed().drop { $0 == " " }.reversed())
            runs[runs.count - 1] = .init(text: t + (end < text.length ? "\u{2026}" : ""), bold: l.bold)
        }
        return runs.filter { !$0.text.isEmpty }
    }

    /// Edit distance where swapping two neighbouring letters counts as one edit.
    nonisolated static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var d = (0...a.count).map { i in (0...b.count).map { j in i == 0 ? j : j == 0 ? i : 0 } }
        for i in 1...a.count {
            for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }
}
