import Foundation

extension EPUBBook {
    /// The author's boxed principles (paragraphs styled \u{201C}Box\u{201D}), each at the offset where the reader script counts
    /// its paragraph starting, under the section heading above it and the print page it sits on.
    public func boxes() -> [BoxedIdea] {
        var out: [BoxedIdea] = []
        for s in spine.indices {
            guard let data = data(spine[s]), let doc = XNode.parse(data), let body = doc.first("body") else { continue }
            let titles = contents.filter { $0.spine == s }
            var section = contents.last { !$0.detected && $0.spine <= s }?.title ?? title
            var page: String?
            var count = 0
            func walk(_ n: XNode) {
                for p in n.parts {
                    switch p {
                    case .text(let t):
                        count += t.utf16.count
                    case .node(let c):
                        if c.name == "style" || c.name == "script" || c.name == "object" { continue }
                        let id = c.attr("id") ?? ""
                        if (c.attr("role") ?? "").contains("doc-pagebreak") || id.hasPrefix("pg_") {
                            page = c.attr("aria-label") ?? c.attr("title") ?? String(id.dropFirst(3))
                        }
                        if Self.paragraphs.contains(c.name) {
                            let words = squash(c.text)
                            if let e = titles.first(where: { squash($0.title) == words }) { section = e.title }
                            let isBox = (c.attr("class") ?? "").split(separator: " ").contains { $0.lowercased() == "box" }
                            if isBox, !words.isEmpty {
                                out.append(BoxedIdea(spine: s, offset: count, text: words, lead: Self.lead(c, of: words),
                                                     section: section, page: page))
                                count += c.text.utf16.count
                                continue
                            }
                        }
                        walk(c)
                    }
                }
            }
            walk(body)
        }
        return out
    }

    private static let paragraphs: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6"]

    /// The bold words a box opens with, when they are only part of it: the idea to recall before the rest.
    private static func lead(_ n: XNode, of words: String) -> String? {
        func find(_ n: XNode) -> XNode? {
            for c in n.children {
                if ["b", "strong"].contains(c.name) || (c.attr("class") ?? "").lowercased().contains("bold") { return c }
                if let f = find(c) { return f }
            }
            return nil
        }
        guard let b = find(n) else { return nil }
        let lead = squash(b.text).trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
        return !lead.isEmpty && words.hasPrefix(lead) && lead.count < words.count - 2 ? lead : nil
    }
}

/// A boxed principle in a book's text, at its offset as the reader script counts it.
public struct BoxedIdea: Equatable, Sendable {
    public let spine: Int
    public let offset: Int
    public let text: String
    public let lead: String?
    public let section: String
    public let page: String?
}
