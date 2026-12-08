import Foundation

/// A small read-only XML tree, enough for EPUB's container, package, nav and NCX files.
/// Element names are local names (namespaces are processed); attribute lookup ignores prefixes.
nonisolated final class XNode {
    enum Part { case text(String), node(XNode) }

    let name: String
    let attributes: [String: String]
    private(set) var parts: [Part] = []

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    var children: [XNode] { parts.compactMap { if case .node(let n) = $0 { n } else { nil } } }

    func attr(_ name: String) -> String? {
        if let v = attributes[name] { return v }
        return attributes.first { $0.key.hasSuffix(":" + name) }?.value
    }

    func kids(_ name: String) -> [XNode] { children.filter { $0.name == name } }
    func kid(_ name: String) -> XNode? { children.first { $0.name == name } }

    /// Every descendant with this name, in document order.
    func all(_ name: String) -> [XNode] {
        var out: [XNode] = []
        func walk(_ n: XNode) { for c in n.children { if c.name == name { out.append(c) }; walk(c) } }
        walk(self)
        return out
    }

    func first(_ name: String) -> XNode? { all(name).first }

    /// All text inside, in order, with runs of whitespace collapsed.
    var text: String {
        var s = ""
        func walk(_ n: XNode) { for p in n.parts { switch p { case .text(let t): s += t; case .node(let c): walk(c) } } }
        walk(self)
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    fileprivate func append(_ p: Part) { parts.append(p) }

    static func parse(_ data: Data) -> XNode? {
        // XHTML files often use HTML named entities that a plain XML parser rejects.
        var source = String(decoding: data, as: UTF8.self)
        for (name, code) in entities where source.contains("&\(name);") {
            source = source.replacingOccurrences(of: "&\(name);", with: "&#\(code);")
        }
        let builder = Builder()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldProcessNamespaces = true
        parser.delegate = builder
        guard parser.parse() else { return nil }
        return builder.root
    }

    private static let entities: [(String, Int)] = [
        ("nbsp", 160), ("mdash", 8212), ("ndash", 8211), ("rsquo", 8217), ("lsquo", 8216),
        ("ldquo", 8220), ("rdquo", 8221), ("hellip", 8230), ("copy", 169), ("eacute", 233), ("shy", 173),
    ]

    nonisolated private final class Builder: NSObject, XMLParserDelegate {
        var root: XNode?
        var stack: [XNode] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let n = XNode(name: elementName, attributes: attributeDict)
            if let top = stack.last { top.append(.node(n)) } else { root = n }
            stack.append(n)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.append(.text(string))
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.append(.text(String(decoding: CDATABlock, as: UTF8.self)))
        }
    }
}
