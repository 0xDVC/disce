import Foundation

/// Where a contents entry, link or saved place points inside one spine file (EPUB) or page (PDF).
public enum Target: Hashable, Sendable, Codable {
    case start
    case end
    case id(String)
    /// A heading found by its text, for sections the book's own contents leaves out.
    case text(String)
    /// A character offset into the file's text, as the reader script counts it.
    case offset(Int)
    /// A saved highlight or bookmark: where the page found its words, or its saved offset if it hasn't.
    case anchor(String, Int)
}

/// One row of the Contents sidebar: the book's own table of contents, plus sections found under chapters.
public struct ContentsEntry: Identifiable, Hashable, Sendable {
    public let id: Int
    public let depth: Int
    /// "1" for "One: The Basics", so the sidebar can set the number in its own column.
    public let number: String?
    public let title: String
    public let spine: Int
    public let target: Target
    public var page: String?
    public var hasChildren = false
    /// True for sections found from headings rather than listed by the book.
    public var detected = false
}

public struct PageMarker: Hashable, Sendable {
    public let id: String
    public let label: String
}

/// An unpacked EPUB: metadata, reading order, contents and print-page markers, with its files kept in memory.
public struct EPUBBook: Sendable {
    public enum Failure: Error, Equatable {
        case locked
        case notEPUB(String)
    }

    private let archive: ZipArchive
    public let title: String
    public let author: String
    /// The book's language, such as "en-US", when its package names one.
    public let language: String?
    /// Paths of the files in reading order.
    public let spine: [String]
    /// The spine file the book's own text ends in. Project Gutenberg puts its license after the story, in a last file
    /// of its own, which a reader who stops at "THE END" never turns through.
    public let storyEnd: Int
    public let contents: [ContentsEntry]
    public let coverPath: String?
    /// Print-page markers per spine file, in file order (from the EPUB page list).
    public let pageMarkers: [[PageMarker]]

    public init(data: Data) throws {
        let zip: ZipArchive
        do { zip = try ZipArchive(data: data) } catch { throw Failure.notEPUB("not a ZIP file") }
        archive = zip

        if zip.contains("META-INF/rights.xml") { throw Failure.locked }
        if zip.contains("META-INF/encryption.xml"), let enc = XNode.parse(try zip.data("META-INF/encryption.xml")) {
            // Font obfuscation is allowed; anything else means the text itself is encrypted (store DRM).
            let fontOnly: Set<String> = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
            let algorithms = enc.all("EncryptionMethod").compactMap { $0.attr("Algorithm") }
            if algorithms.contains(where: { !fontOnly.contains($0) }) { throw Failure.locked }
        }

        guard let container = XNode.parse(try zip.data("META-INF/container.xml")),
              let opfPath = container.first("rootfile")?.attr("full-path"),
              let opf = XNode.parse(try zip.data(opfPath)) else { throw Failure.notEPUB("no package file") }

        let metadata = opf.kid("metadata")
        title = metadata?.first("title")?.text ?? "Untitled"
        author = metadata?.first("creator")?.text ?? ""
        language = metadata?.first("language")?.text.split(separator: " ").first.map(String.init)

        struct Item { let path: String; let type: String; let properties: [String] }
        var items: [String: Item] = [:]
        for i in opf.kid("manifest")?.kids("item") ?? [] {
            guard let id = i.attr("id"), let href = i.attr("href") else { continue }
            items[id] = Item(path: Self.resolve(href, from: opfPath).path, type: i.attr("media-type") ?? "",
                             properties: (i.attr("properties") ?? "").split(separator: " ").map(String.init))
        }
        let spineNode = opf.kid("spine")
        let refs = (spineNode?.kids("itemref") ?? []).compactMap { r in r.attr("idref").flatMap { id in items[id].map { (id, $0.path) } } }
        let spine = refs.map(\.1)
        guard !spine.isEmpty else { throw Failure.notEPUB("empty spine") }
        self.spine = spine
        storyEnd = refs.lastIndex { $0.0 != "pg-footer" } ?? spine.count - 1
        let spineIndex = Dictionary(spine.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

        if let cover = items.values.first(where: { $0.properties.contains("cover-image") }) {
            coverPath = cover.path
        } else if let id = metadata?.all("meta").first(where: { $0.attr("name") == "cover" })?.attr("content") {
            coverPath = items[id]?.path
        } else {
            coverPath = nil
        }

        // The table of contents: EPUB 3 nav document, else the EPUB 2 NCX, else the spine itself.
        struct Raw { let depth: Int; let label: String; let path: String; let fragment: String? }
        var raw: [Raw] = []
        var pageList: [(path: String, id: String, label: String)] = []
        if let nav = items.values.first(where: { $0.properties.contains("nav") }),
           let doc = XNode.parse(try zip.data(nav.path)) {
            let navs = doc.all("nav")
            func types(_ n: XNode) -> String { (n.attr("type") ?? "") + " " + (n.attr("role") ?? "") }
            func walk(_ ol: XNode, _ depth: Int) {
                for li in ol.kids("li") {
                    let link = li.kid("a") ?? li.kid("span")
                    if let link, let href = link.attr("href") {
                        let r = Self.resolve(href, from: nav.path)
                        raw.append(Raw(depth: depth, label: link.text, path: r.path, fragment: r.fragment))
                    }
                    if let sub = li.kid("ol") { walk(sub, depth + 1) }
                }
            }
            if let toc = navs.first(where: { types($0).contains("toc") }) ?? navs.first, let ol = toc.first("ol") { walk(ol, 0) }
            if let pages = navs.first(where: { types($0).contains("page-list") || types($0).contains("pagelist") }) {
                for a in pages.all("a") {
                    guard let href = a.attr("href") else { continue }
                    let r = Self.resolve(href, from: nav.path)
                    if let f = r.fragment { pageList.append((r.path, f, a.text)) }
                }
            }
        }
        if raw.isEmpty, let ncxID = spineNode?.attr("toc"), let ncx = items[ncxID],
           let doc = XNode.parse(try zip.data(ncx.path)), let map = doc.first("navMap") {
            func walk(_ n: XNode, _ depth: Int) {
                for p in n.kids("navPoint") {
                    if let src = p.kid("content")?.attr("src") {
                        let r = Self.resolve(src, from: ncx.path)
                        raw.append(Raw(depth: depth, label: p.kid("navLabel")?.text ?? "", path: r.path, fragment: r.fragment))
                    }
                    walk(p, depth + 1)
                }
            }
            walk(map, 0)
        }
        if raw.isEmpty {
            raw = spine.enumerated().map { Raw(depth: 0, label: "Section \($0.offset + 1)", path: $0.element, fragment: nil) }
        }

        // Print pages: positions of each page marker in its file, so contents rows can show "p. 24".
        var markers = Array(repeating: [PageMarker](), count: spine.count)
        for p in pageList { if let s = spineIndex[p.path] { markers[s].append(PageMarker(id: p.id, label: p.label)) } }
        pageMarkers = markers
        var sources: [Int: String] = [:]
        func source(_ s: Int) -> String {
            if let v = sources[s] { return v }
            let v = (try? zip.data(spine[s])).map { String(decoding: $0, as: UTF8.self) } ?? ""
            sources[s] = v
            return v
        }
        func position(_ s: Int, id: String) -> Int? {
            // By bytes: SICP lists 140 sections, and a String search for each took most of the time to open it.
            var src = source(s)
            return src.withUTF8 { text in
                for want in ["id=\"\(id)\"", "id='\(id)'"] {
                    if let at = memmem(text.baseAddress, text.count, want, want.utf8.count) { return UnsafeRawPointer(at) - UnsafeRawPointer(text.baseAddress!) }
                }
                return nil
            }
        }
        var allMarkers: [(s: Int, pos: Int, label: String)] = []
        for (s, list) in markers.enumerated() {
            for m in list { if let p = position(s, id: m.id) { allMarkers.append((s, p, m.label)) } }
        }
        func page(_ s: Int, _ pos: Int?) -> String? {
            let inFile = allMarkers.filter { $0.s == s }
            guard let pos else { return inFile.first?.label ?? allMarkers.last(where: { $0.s < s })?.label }
            return allMarkers.last(where: { $0.s < s || ($0.s == s && $0.pos <= pos) })?.label ?? inFile.first?.label
        }

        // Build entries; under a chapter the book lists no sections for, add the headings found in its file.
        var entries: [ContentsEntry] = []
        for (k, r) in raw.enumerated() {
            guard let s = spineIndex[r.path] else { continue }
            let (number, title) = Self.splitNumber(r.label)
            let pos = r.fragment.flatMap { position(s, id: $0) }
            entries.append(ContentsEntry(id: entries.count, depth: r.depth, number: number, title: title, spine: s,
                                         target: r.fragment.map(Target.id) ?? .start, page: page(s, r.fragment == nil ? nil : pos)))
            let listsChildren = k + 1 < raw.count && raw[k + 1].depth > r.depth
            let nextSameFile = k + 1 < raw.count && raw[k + 1].path == r.path
            if !listsChildren, !nextSameFile, r.fragment == nil {
                let src = source(s)
                var searchFrom = src.startIndex
                for h in Self.headings(in: (try? zip.data(r.path)) ?? Data(), excluding: title) {
                    var pos: Int?
                    // Match the heading's plain-ASCII start, since the file may spell dashes and quotes as entities.
                    let key = String(h.text.prefix { $0.isASCII && !"&<>\"'".contains($0) }.prefix(24))
                    if key.count >= 4, let found = src.range(of: key, range: searchFrom..<src.endIndex) {
                        searchFrom = found.upperBound
                        pos = src.utf8.distance(from: src.startIndex, to: found.lowerBound)
                    }
                    entries.append(ContentsEntry(id: entries.count, depth: r.depth + h.level, number: nil, title: h.text, spine: s,
                                                 target: .text(h.text), page: page(s, pos ?? 0), detected: true))
                }
            }
        }
        for i in entries.indices where i + 1 < entries.count { entries[i].hasChildren = entries[i + 1].depth > entries[i].depth }
        contents = entries
    }

    /// One of its files, by its path in the book.
    public func data(_ path: String) -> Data? { try? archive.data(path) }
    /// How many bytes one of its files holds, without unpacking it.
    public func size(_ path: String) -> Int { archive.entries[path]?.size ?? 0 }

    // MARK: - Helpers

    static let numberWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                              "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]

    // Made once: a book's every contents entry is matched against each.
    private nonisolated(unsafe) static let captioned =
        /^.+[.!?\u{201D}"]\s+((?:chapter|book|part|volume)\s+(?:[ivxlc]+|[0-9]{1,3})\.?)$/.ignoresCase()
    private nonisolated(unsafe) static let numbered =
        /^(?:chapter\s+)?([0-9]{1,3}|[a-z]+)\s*[:.\u{2013}\u{2014}-](?!\d)\s*(.+)$/.ignoresCase()
    private nonisolated(unsafe) static let spaced = /^(?i:chapter\s+)?([0-9]{1,3})\s+(\p{Lu}.*)$/

    /// "One: The Basics" → ("1", "The Basics"); "Chapter 3. Delays" → ("3", "Delays"); others unchanged.
    static func splitNumber(_ label: String) -> (String?, String) {
        // Project Gutenberg's illustrated books head a chapter with its picture, whose caption goes into the contents
        // before the heading: "He rode a black horse. CHAPTER III." The heading is the label.
        if let m = label.wholeMatch(of: captioned) { return (nil, String(m.1)) }
        // SICP's "1 Building Abstractions with Procedures" sets its number off with a space alone: unnumbered, no
        // chapter of it was ever checked.
        if let m = label.wholeMatch(of: spaced) { return (String(m.1), String(m.2)) }
        // "1.1 What Is the Internet?" is a section number, not chapter 1, so a digit can't follow the separator.
        guard let m = label.wholeMatch(of: numbered) else { return (nil, label) }
        let token = String(m.1).lowercased()
        if token.allSatisfy(\.isNumber) { return (token, String(m.2)) }
        if let i = numberWords.firstIndex(of: token) { return (String(i + 1), String(m.2)) }
        return (nil, label)
    }

    /// Resolves an href against the file it appears in: ("xhtml/ch1.xhtml", "sec2") from "../xhtml/ch1.xhtml#sec2".
    static func resolve(_ href: String, from base: String) -> (path: String, fragment: String?) {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let file = String(parts[0]).removingPercentEncoding ?? String(parts[0])
        let fragment = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
        if file.isEmpty { return (base, fragment) }
        var components = base.split(separator: "/").map(String.init).dropLast()
        for c in file.split(separator: "/").map(String.init) {
            switch c {
            case ".", "": continue
            case "..": if !components.isEmpty { components.removeLast() }
            default: components.append(c)
            }
        }
        return (components.joined(separator: "/"), fragment)
    }

    /// Section headings inside one chapter file: real h2–h6 tags, or paragraphs whose style name reads as a heading
    /// ("H1", "B-head"). The chapter's own title is dropped. Levels start at 1 under the chapter.
    static func headings(in data: Data, excluding chapterTitle: String) -> [(text: String, level: Int)] {
        guard let doc = XNode.parse(data), let body = doc.first("body") else { return [] }
        let styleName = /^(?:h([1-6])l?|([a-c])-?head.*|.*-head)$/.ignoresCase()
        var found: [(text: String, level: Int)] = []
        func walk(_ n: XNode) {
            for c in n.children {
                var level: Int?
                if c.name.count == 2, c.name.first == "h", let d = Int(String(c.name.last!)), (1...6).contains(d) {
                    level = d
                } else if c.name == "p" || c.name == "div", let cls = c.attr("class") {
                    for token in cls.split(separator: " ") {
                        if let m = String(token).wholeMatch(of: styleName) {
                            if let d = m.1 { level = Int(d) } else if let l = m.2 { level = Int(l.lowercased().unicodeScalars.first!.value) - 96 } else { level = 2 }
                            break
                        }
                    }
                }
                if let level {
                    let t = c.text
                    let isTitle = t.caseInsensitiveCompare(chapterTitle) == .orderedSame || chapterTitle.localizedCaseInsensitiveContains(t)
                    if !t.isEmpty, t.count <= 100, !isTitle { found.append((t, level)) }
                } else {
                    walk(c)
                }
            }
        }
        walk(body)
        guard let base = found.map(\.level).min() else { return [] }
        return found.map { ($0.text, $0.level - base + 1) }
    }
}
