import BookKit
import Foundation

/// A stretch of one section, small enough for one request: the unit concepts are written and saved by.
nonisolated struct Chunk: Sendable {
    /// \u{201C}spine:start\u{201D} of its first passage: the same text always has the same key.
    let key: String
    let section: String
    let passages: [Passage]

    var text: String { passages.map { squash($0.text) }.joined(separator: "\n\n") }

    func holds(_ place: some Placed) -> Bool {
        passages.contains { $0.spine == place.spine && place.offset >= $0.start && place.offset < $0.start + ($0.text as NSString).length }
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
