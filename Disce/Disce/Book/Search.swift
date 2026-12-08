import Foundation

/// One place a search found the words: a spine file (EPUB) or page index (PDF), and which match in it.
nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    let id: Int
    let spine: Int
    /// The nth match of the pattern in that file, counted the same way the page script counts.
    let occurrence: Int
    let chapter: String
    let before: String
    let match: String
    let after: String
    let page: String?
}

/// Typing a print page number offers to go straight there.
nonisolated struct PageJump: Hashable, Sendable {
    let label: String
    let spine: Int
    let target: Target
}

/// A spine file's text exactly as the reader script sees it (body text nodes, no style or script),
/// with the print-page markers at their UTF-16 offsets.
nonisolated struct BookText {
    let text: NSString
    let pages: [PageAt]

    struct PageAt {
        let offset: Int
        let label: String
    }
}

nonisolated extension EPUBBook {
    func plainText(_ s: Int) -> BookText {
        guard let data = data(spine[s]), let doc = XNode.parse(data), let body = doc.first("body") else {
            return BookText(text: "", pages: [])
        }
        var text = ""
        var count = 0
        var pages: [BookText.PageAt] = []
        func walk(_ n: XNode) {
            for p in n.parts {
                switch p {
                case .text(let t):
                    text += t
                    count += t.utf16.count
                case .node(let c):
                    if c.name == "style" || c.name == "script" { continue }
                    let id = c.attr("id") ?? ""
                    if (c.attr("role") ?? "").contains("doc-pagebreak") || id.hasPrefix("pg_") {
                        pages.append(.init(offset: count, label: c.attr("aria-label") ?? c.attr("title") ?? String(id.dropFirst(3))))
                    }
                    walk(c)
                }
            }
        }
        walk(body)
        return BookText(text: text as NSString, pages: pages)
    }

    /// Every match in reading order, at most `limit`. `texts` is the cache of `plainText` for each spine file.
    func search(_ query: String, in texts: [BookText], limit: Int = 300) -> [SearchHit] {
        guard let pattern = Self.searchPattern(query), let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        var hits: [SearchHit] = []
        var lastPage: String?
        for (s, t) in texts.enumerated() {
            // The entry that opens this file names it; a file with none belongs to the one before.
            let chapter = (contents.first { !$0.detected && $0.spine == s } ?? contents.last { !$0.detected && $0.spine < s })?.title ?? title
            let matches = re.matches(in: t.text as String, range: NSRange(location: 0, length: t.text.length))
            for (k, m) in matches.enumerated() {
                let page = t.pages.last { $0.offset <= m.range.location }?.label ?? lastPage
                let (before, match, after) = Self.snippet(t.text, m.range)
                hits.append(SearchHit(id: hits.count, spine: s, occurrence: k, chapter: chapter,
                                      before: before, match: match, after: after, page: page))
                if hits.count >= limit { return hits }
            }
            lastPage = t.pages.last?.label ?? lastPage
        }
        return hits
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

    /// Words of the query in order, any run of white space between them; the same pattern runs in the page script.
    static func searchPattern(_ query: String) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        return words.isEmpty ? nil : words.joined(separator: "\\s+")
    }

    /// The match with some words either side, cut at word boundaries, white space collapsed.
    static func snippet(_ text: NSString, _ r: NSRange) -> (String, String, String) {
        func clean(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let start = max(0, r.location - 30), end = min(text.length, NSMaxRange(r) + 140)
        var before = text.substring(with: NSRange(location: start, length: r.location - start))
        var after = text.substring(with: NSRange(location: NSMaxRange(r), length: end - NSMaxRange(r)))
        if start > 0, let sp = before.firstIndex(where: \.isWhitespace) { before = "\u{2026}" + before[sp...] }
        if end < text.length, let sp = after.lastIndex(where: \.isWhitespace) { after = after[..<sp] + "\u{2026}" }
        let lead = before.last?.isWhitespace == true ? " " : "", trail = after.first?.isWhitespace == true ? " " : ""
        return (clean(before) + lead, clean(text.substring(with: r)), trail + clean(after))
    }
}
