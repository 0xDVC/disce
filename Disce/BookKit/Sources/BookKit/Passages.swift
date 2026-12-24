import Foundation

/// A paragraph of a book, the unit the index finds and ranks.
public struct Passage: Sendable {
    public let spine: Int
    /// Where it starts in its file's text, in UTF-16 units.
    public let start: Int
    public let text: String
    public let chapter: String
    /// Passages with the same key are grouped under one chapter heading.
    public let chapterKey: Int
    public let page: String?

    public init(spine: Int, start: Int, text: String, chapter: String, chapterKey: Int, page: String?) {
        self.spine = spine
        self.start = start
        self.text = text
        self.chapter = chapter
        self.chapterKey = chapterKey
        self.page = page
    }
}

/// A spine file's text exactly as the reader script sees it (body text nodes, no style, script or an object's fallback text),
/// with where each block (paragraph, heading, list item) starts and the print-page markers.
public struct BookText {
    public let text: NSString
    public let blocks: [Int]
    public let pages: [PageAt]
    /// Where each element with an id starts in `text`.
    public var ids: [String: Int] = [:]

    public struct PageAt {
        public let offset: Int
        public let label: String
    }
}

extension EPUBBook {
    private static let blockNames: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote",
                                                  "dt", "dd", "td", "th", "pre", "figcaption", "section", "aside"]

    public func plainText(_ s: Int) -> BookText {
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
                    // An <object>'s own text is what shows only when the drawing can't, such as SICP's \u{201C}SVG\u{201D}.
                    if c.name == "style" || c.name == "script" || c.name == "object" { continue }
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
    public func passages(_ files: Range<Int>? = nil) -> [Passage] {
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
    public func chapters(_ s: Int, _ t: BookText) -> (Int) -> ContentsEntry? {
        let opening = contents.first { !$0.detected && $0.spine == s }
        let starts = contents.compactMap { e -> (at: Int, entry: ContentsEntry)? in
            guard !e.detected, e.spine == s, let opening, e.depth <= opening.depth, case .id(let id) = e.target,
                  let at = t.ids[id] else { return nil }
            return (at, e)
        }
        let before = contents.last { !$0.detected && $0.spine < s }
        return { a in starts.last { $0.at <= a }?.entry ?? opening ?? before }
    }
}
