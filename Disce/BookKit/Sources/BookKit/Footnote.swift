import Foundation

/// A note a link in the text points at, shown in place instead of jumping to the notes.
public struct Footnote: Hashable, Sendable {
    /// The marker as printed in the text: "2", "*".
    public let marker: String
    public let text: String
    /// The notes file's place in the reading order; nil when the book keeps its notes outside it.
    public let spine: Int?
    public let id: String
}

extension EPUBBook {
    private static let noteBlocks: Set<String> = ["p", "li", "aside", "div", "dd", "section", "blockquote", "td"]

    /// The note at `path#id`, if that spot is one: marked as a footnote or endnote, or a short paragraph that links
    /// back to `source`, the file the link was in. Many books mark nothing and rely on that back link.
    public func footnote(_ path: String, _ id: String, from source: String, marker: String) -> Footnote? {
        guard let data = data(path), let doc = XNode.parse(data) else { return nil }
        var chain: [XNode]?
        func walk(_ n: XNode, _ up: [XNode]) {
            guard chain == nil else { return }
            if n.attr("id") == id { chain = [n] + up.reversed(); return }
            for c in n.children { walk(c, up + [n]) }
        }
        walk(doc, [])
        guard let chain else { return nil }
        let isNote = { (n: XNode) in
            ["type", "role"].contains { (n.attr($0) ?? "").split(separator: " ").contains { $0.hasSuffix("footnote") || $0.hasSuffix("endnote") || $0.hasSuffix("rearnote") } }
        }
        let tagged = chain.first(where: isNote)
        guard let block = tagged ?? chain.first(where: { Self.noteBlocks.contains($0.name) }) else { return nil }
        let linksBack = block.all("a").contains { a in a.attr("href").map { Self.resolve($0, from: path).path == source } ?? false }
        guard tagged != nil || linksBack else { return nil }

        var text = Substring(block.text)
        if !marker.isEmpty, text.hasPrefix(marker) { text = text.dropFirst(marker.count).drop { ".):] ".contains($0) } }
        while let last = text.last, "\u{21A9}\u{FE0E} ".contains(last) { text = text.dropLast() }
        guard !text.isEmpty, text.count <= 3000 else { return nil }
        // A note in an aside beside its marker is hidden on the page (the reader's sheet), so there's nowhere to go.
        let inPlace = path == source && chain.contains { $0.name == "aside" && isNote($0) }
        return Footnote(marker: marker, text: String(text), spine: inPlace ? nil : spine.firstIndex(of: path), id: id)
    }
}
