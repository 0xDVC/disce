import AppKit
import PDFKit

/// A formula printed among a page's prose whose letters come after all of it in the page's text, as in a web page
/// saved as a PDF: the browser draws formulas last, so "the weights w that" reads "the weights that", and the w
/// turns up in pieces at the page's end.
public struct PDFStray: Sendable {
    /// The offset in the page's text of the letter it's printed before.
    public let at: Int
    /// Where its own letters are in the page's text.
    public let letters: IndexSet
    /// It as TeX would write it: `w_{t+1} = w_t`.
    public let text: String
    public let box: CGRect
}

/// Where the letters of a PDF page are printed, to the ink. A selection's boxes are as tall as the font says, which for
/// a maths font can be four lines.
public final class PDFInk {
    private let page: PDFPage
    /// Each letter's place in PDFKit's own count, which leaves the text's line breaks out.
    private let places: [Int]
    /// How far that count was out where it was last lined up.
    private var slipped = 0

    public init(_ page: PDFPage) {
        self.page = page
        var n = 0
        places = (page.string ?? "").utf16.map { c in
            defer { if c != 10, c != 13 { n += 1 } }
            return n
        }
    }

    /// The ink of each letter of a line, by its offset in the page's text, spaces left out. PDFKit's count also skips
    /// a letter it can't read, such as a wide hat, so it's lined up afresh with the line's first and last letters, and
    /// between them where they differ. Empty when it can't be.
    public func callAsFunction(_ line: NSRange) -> [Int: CGRect] {
        guard let text = page.string as NSString?, NSMaxRange(line) <= places.count else { return [:] }
        let letters = (line.location..<NSMaxRange(line)).filter {
            UnicodeScalar(text.character(at: $0)).map(CharacterSet.whitespacesAndNewlines.contains) != true
        }
        func ink(_ i: Int, _ off: Int) -> CGRect {
            let k = places[i] + off
            return k >= 0 && k < places.count ? page.characterBounds(at: k) : .null
        }
        /// How far the count is out at a letter: where its ink starts level with the box a selection of it has.
        func slip(_ i: Int) -> Int? {
            guard let box = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page) else { return nil }
            // A page of formulas can lose dozens, a few at a time.
            for k in 0..<100 {
                let off = slipped + (k % 2 == 0 ? -k / 2 : (k + 1) / 2), at = ink(i, off)
                guard !at.isEmpty, abs(at.minX - box.minX) < 2, at.minY < box.maxY, box.minY < at.maxY else { continue }
                slipped = off
                return off
            }
            return nil
        }
        guard let first = letters.first, let last = letters.last, let from = slip(first) else { return [:] }
        var out: [Int: CGRect] = [:]
        func fill(_ a: Int, _ b: Int, _ from: Int, _ to: Int) {
            if from == to || b - a < 2 {
                for k in a...b { out[letters[k]] = ink(letters[k], k == b ? to : from) }
            } else {
                let mid = (a + b) / 2, off = slip(letters[mid]) ?? from
                fill(a, mid, from, off)
                fill(mid, b, off, to)
            }
        }
        fill(0, letters.count - 1, from, slip(last) ?? from)
        return out.filter { !$0.value.isEmpty }
    }
}

struct Glyph { let at: Int, char: String, size: CGFloat, ink: CGRect }

private func isProse(_ line: String) -> Bool {
    line.split(whereSeparator: { !$0.isLetter }).filter { $0.count > 1 }.count >= 4
}

/// A page's formulas that its text leaves till the end, in the order they're printed. Worked out once for each page,
/// since every highlight on it asks.
public func pdfStrays(_ page: PDFPage) -> [PDFStray] {
    if let known = objc_getAssociatedObject(page, strayKey) as? [PDFStray] { return known }
    let found = findStrays(page)
    objc_setAssociatedObject(page, strayKey, found, .OBJC_ASSOCIATION_RETAIN)
    return found
}

nonisolated(unsafe) private let strayKey = UnsafeRawPointer(UnsafeMutablePointer<UInt8>.allocate(capacity: 1))

private func findStrays(_ page: PDFPage) -> [PDFStray] {
    // Only a browser's: a paper's own tail is as likely the words in a figure.
    let made = [PDFDocumentAttribute.creatorAttribute, .producerAttribute]
        .compactMap { page.document?.documentAttributes?[$0] as? String }.joined(separator: " ")
    guard made.contains(/Skia\/PDF|Mozilla|Firefox|Safari|Chrome/), let text = page.string as NSString?, text.length > 0 else { return [] }
    var lines: [(range: NSRange, prose: Bool)] = []
    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { s, r, _, _ in
        if let s, s.contains(where: { !$0.isWhitespace }) { lines.append((r, isProse(s))) }
    }
    func box(_ r: NSRange) -> CGRect { page.selection(for: r)?.bounds(for: page) ?? .null }
    // What's left after the last two lines of prose one under the other. A browser's own header and footer come
    // after the formulas too, and can be as long as prose, but stand at either end of the page.
    guard var last = lines.indices.dropFirst().last(where: { i in
        guard lines[i].prose, lines[i - 1].prose, case let (a, b) = (box(lines[i - 1].range), box(lines[i].range)) else { return false }
        return a.minY - b.maxY < a.height * 3 && b.midY < a.midY
    }), last + 1 < lines.count else { return [] }
    // The paragraph's own last line can be too short to tell by its words.
    while last + 2 < lines.count, case let (a, b) = (box(lines[last].range), box(lines[last + 1].range)),
          b.midY < a.midY, a.minY - b.maxY < a.height, abs(a.minX - b.minX) < 2 { last += 1 }
    // Not words running up the page, such as a stamp down its side.
    let tail = lines[(last + 1)...].filter { !$0.prose }.map(\.range)
        .filter { r in r.length < 4 || { $0.height < $0.width * 2 }(box(r)) }
    // Most pages end in order, with a short last line or a page number: nothing after the prose is printed above it.
    let foot = box(lines[last].range).midY
    guard tail.contains(where: { box($0).midY > foot }) else { return [] }

    let blank = CharacterSet.whitespacesAndNewlines
    let printed = PDFInk(page)
    let styled = page.attributedString.flatMap { $0.length == text.length ? $0 : nil }
    func glyphs(_ r: NSRange) -> [Glyph] {
        var out: [Glyph] = [], i = r.location
        let inks = printed(r)
        while i < NSMaxRange(r) {
            let c = text.rangeOfComposedCharacterSequence(at: i)
            defer { i = NSMaxRange(c) }
            let s = text.substring(with: c)
            guard s.unicodeScalars.contains(where: { !blank.contains($0) }) else { continue }
            let whole = box(c), ink = inks[i] ?? whole
            let b = abs(ink.midX - whole.midX) < max(3, whole.width) && whole.insetBy(dx: -3, dy: -3).contains(CGPoint(x: ink.midX, y: ink.midY)) ? ink : whole
            let size = (styled?.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? whole.height
            out.append(Glyph(at: i, char: s, size: size, ink: b))
        }
        return out
    }

    let tailStart = lines[last + 1].range.location
    let rows = lines.filter { $0.range.location < tailStart }.map { (range: $0.range, box: box($0.range)) }
        .filter { !$0.box.isNull && !$0.box.isEmpty }
    var letters: [Int: [Glyph]] = [:]
    func row(_ k: Int) -> [Glyph] {
        if letters[k] == nil { letters[k] = glyphs(rows[k].range) }
        return letters[k]!
    }

    var placed: [Int: (axis: CGFloat?, glyphs: [Glyph])] = [:]
    func place(_ g: Glyph, _ at: Int, _ axis: CGFloat?) { placed[at, default: (axis, [])].glyphs.append(g) }
    // In a line: in a space between its letters, or touching either end of it.
    var left = tail.flatMap(glyphs)
    for k in rows.indices {
        let b = rows[k].box, reach = b.insetBy(dx: 0, dy: -b.height * 0.6)
        let near = left.filter { g in
            guard g.ink.midY > reach.minY, g.ink.midY < reach.maxY else { return false }
            // The line it's most level with, where two are close and it could be in either.
            return !rows.indices.contains { o in
                let near = rows[o].box
                return abs(near.midY - g.ink.midY) < abs(b.midY - g.ink.midY) && near.minX < b.maxX && b.minX < near.maxX
                    && !row(o).contains { $0.ink.minX < g.ink.maxX && g.ink.minX < $0.ink.maxX }
            }
        }
        guard !near.isEmpty else { continue }
        let own = row(k)
        var ends = b, took = Set<Int>()
        for g in near where g.ink.midX > b.minX && g.ink.midX < b.maxX {
            guard !own.contains(where: { $0.ink.minX < g.ink.midX && g.ink.midX < $0.ink.maxX }) else { continue }
            place(g, own.first { $0.ink.midX > g.ink.midX }?.at ?? NSMaxRange(rows[k].range), b.midY)
            took.insert(g.at)
        }
        for g in near.sorted(by: { $0.ink.maxX > $1.ink.maxX }) where g.ink.midX <= b.minX && ends.minX - g.ink.maxX < b.height * 0.6 {
            ends = ends.union(g.ink)
            place(g, rows[k].range.location, b.midY)
            took.insert(g.at)
        }
        for g in near.sorted(by: { $0.ink.minX < $1.ink.minX }) where g.ink.midX >= b.maxX && g.ink.minX - ends.maxX < b.height * 0.6 {
            ends = ends.union(g.ink)
            place(g, NSMaxRange(rows[k].range), b.midY)
            took.insert(g.at)
        }
        left.removeAll { took.contains($0.at) }
    }
    // On its own between lines: with the line nearest above or below it in its column.
    for g in left {
        var best: (gap: CGFloat, at: Int)?
        for k in rows.indices {
            let b = rows[k].box
            // A paragraph's short last line is as wide as the column its neighbours fill.
            let wide = [k - 1, k + 1].filter(rows.indices.contains).map { rows[$0].box }
                .filter { $0.minX < b.maxX && b.minX < $0.maxX && abs($0.midY - b.midY) < b.height * 8 }.reduce(b) { $0.union($1) }
            guard g.ink.midX > wide.minX, g.ink.midX < wide.maxX else { continue }
            let above = b.midY > g.ink.midY
            let gap = above ? b.minY - g.ink.midY : g.ink.midY - b.maxY
            // After the line above is before the line below: one place, whichever is nearer.
            let next = k + 1 < rows.count && rows[k + 1].box.midY < b.midY ? rows[k + 1].range.location : NSMaxRange(rows[k].range)
            if gap < best?.gap ?? b.height * 6 { best = (gap, above ? next : rows[k].range.location) }
        }
        if let best { place(g, best.at, nil) }
    }
    return placed.sorted { $0.key < $1.key }.map { at, f in
        PDFStray(at: at, letters: IndexSet(f.glyphs.map(\.at)), text: f.axis.map { formula(f.glyphs, axis: $0) } ?? display(f.glyphs),
                 box: f.glyphs.reduce(CGRect.null) { $0.union($1.ink) })
    }
}

extension [PDFStray] {
    /// Those printed among the words of a stretch of the page's text, not at its edges.
    public func inside(_ r: NSRange) -> [PDFStray] { filter { $0.at > r.location && $0.at < NSMaxRange(r) } }
}

/// A page's text as it's read, its formulas where they're printed, and the way back to the page's own text, which
/// PDFKit's selections count in.
public struct PDFReading {
    public let text: String
    private let page: PDFPage
    private let strays: [PDFStray]
    /// For each letter of `text`, where it is in the page's own text, or for a formula's, which formula it's in,
    /// counted down from -1. Empty when the two are the same.
    private let places: [Int]

    public init(_ page: PDFPage) {
        self.page = page
        strays = pdfStrays(page)
        guard !strays.isEmpty, let own = page.string as NSString? else {
            text = page.string ?? ""
            places = []
            return
        }
        let moved = strays.reduce(into: IndexSet()) { $0.formUnion($1.letters) }
        var out = "", from: [Int] = [], i = 0
        func copy(to end: Int) {
            while i < end {
                let c = own.rangeOfComposedCharacterSequence(at: i)
                if !moved.contains(i) {
                    out += own.substring(with: c)
                    from += Array(c.location..<NSMaxRange(c))
                }
                i = NSMaxRange(c)
            }
        }
        for (k, s) in strays.enumerated() {
            copy(to: s.at)
            let words = " " + s.text + " "
            out += words
            from += Array(repeating: -1 - k, count: words.utf16.count)
        }
        copy(to: own.length)
        text = out
        places = from
    }

    /// The words at a stretch of `text`, on the page: from its first word of prose to its last, or for a stretch
    /// that's all formula, the formula.
    public func selection(for r: NSRange) -> PDFSelection? {
        guard !places.isEmpty else { return page.selection(for: r) }
        guard r.location >= 0, r.length > 0, NSMaxRange(r) <= places.count else { return nil }
        let here = places[r.location..<NSMaxRange(r)], prose = here.filter { $0 >= 0 }
        let words = page.string as NSString?
        let first = prose.first { words?.substring(with: NSRange(location: $0, length: 1)).contains { !$0.isWhitespace } == true }
        if let first, let last = prose.last {
            return page.selection(for: NSRange(location: first, length: last + 1 - first))
        }
        guard let k = here.first(where: { $0 < 0 }) else { return nil }
        let parts = strays[-1 - k].letters.rangeView.compactMap { page.selection(for: NSRange($0)) }
        guard let all = parts.first else { return nil }
        parts.dropFirst().forEach(all.add)
        return all
    }
}

/// A formula printed on its own, whose lines, or a matrix's rows, are written one after another.
private func display(_ glyphs: [Glyph]) -> String {
    var bands: [(glyphs: [Glyph], box: CGRect)] = []
    for g in glyphs.sorted(by: { $0.ink.maxY > $1.ink.maxY }) {
        if let l = bands.last, g.ink.maxY > l.box.minY {
            bands[bands.count - 1] = (l.glyphs + [g], l.box.union(g.ink))
        } else {
            bands.append(([g], g.ink))
        }
    }
    // A sum's limits are part of its line, though they stand clear of it.
    let body = glyphs.map(\.size).max() ?? 0
    bands = bands.filter { $0.glyphs.contains { $0.size > body * 0.9 } }
    for g in glyphs where !bands.contains(where: { $0.glyphs.contains { $0.at == g.at } }) {
        guard let k = bands.indices.min(by: { abs(bands[$0].box.midY - g.ink.midY) < abs(bands[$1].box.midY - g.ink.midY) }) else { break }
        bands[k].glyphs.append(g)
    }
    let lines = bands.count > 2 || bands.allSatisfy { $0.glyphs.contains { relations.contains($0.char) } }
    return lines ? bands.map { formula($0.glyphs) }.joined(separator: "; ") : formula(glyphs)
}

private let relations = Set("=<>\u{2264}\u{2265}\u{2248}\u{223C}\u{2208}\u{2192}\u{2260}".map(String.init))
private let accents = ["^": "\u{302}", "\u{02C6}": "\u{302}", "~": "\u{303}", "\u{02DC}": "\u{303}", "\u{00AF}": "\u{304}",
                       "\u{20D7}": "\u{20D7}"]

/// Whether a letter or sign takes an exponent.
private func holds(_ text: String) -> Bool {
    text.last.map { $0.isLetter || $0.isNumber || ")]}|\u{2223}\u{2032}\u{221E}\u{2211}\u{220F}\u{222B}\u{2A01}".contains($0) } ?? false
}

/// Letters of a formula written out from where they're printed: left to right, small ones off the line as `^` and
/// `_`, one part over another as a fraction. `axis` is the height its line runs at. A root's sign and a fraction's
/// bar are drawn, not letters, so a root can't be told.
func formula(_ glyphs: [Glyph], axis line: CGFloat? = nil) -> String {
    guard glyphs.count > 1, let body = glyphs.map(\.size).max() else { return glyphs.first?.char ?? "" }
    func wrap(_ s: String) -> String { s.count > 1 ? "{\(s)}" : s }
    func over(_ top: [Glyph], _ bottom: [Glyph]) -> String {
        [top, bottom].map { let s = formula($0); return s.count > 1 ? "(\(s))" : s }.joined(separator: "/")
    }
    struct Part { var text: String, box: CGRect, mark = "", mid: CGFloat? = nil }
    var parts: [Part] = [], left = glyphs.sorted { $0.ink.minX < $1.ink.minX }
    let axis = left.first { relations.contains($0.char) && $0.size > body * 0.9 }?.ink.midY ?? line
        // A fraction's top or bottom can hold a fraction of its own, in brackets as tall.
        ?? left.first { "()[]".contains($0.char) && $0.ink.height > body * 1.5 }?.ink.midY

    // Full-size letters above and below the line's height are a fraction's.
    if let axis {
        let level = { (g: Glyph) in min(axis - g.ink.minY, g.ink.maxY - axis) > g.ink.height * 0.12 }
        var spans: [CGRect] = [], reach: CGFloat = 0, before: Glyph?
        for g in left where accents[g.char] == nil {
            guard !level(g) || g.size <= body * 0.9 else { before = g; continue }
            if ",.\u{2032}'".contains(g.char) {
                // A comma carries on a part that carries on after it, and isn't one's end.
                if !spans.isEmpty, g.ink.minX < reach + body * 0.3 { reach = max(reach, g.ink.maxX) }
            } else if g.size > body * 0.9 {
                guard g.ink.minY > axis || g.ink.maxY < axis - body * 0.1 else { continue }
                if let l = spans.last, g.ink.minX < reach + body * 0.6 { spans[spans.count - 1] = l.union(g.ink) } else { spans.append(g.ink) }
                reach = spans[spans.count - 1].maxX
            } else if let l = spans.last, g.ink.minX < reach + body * 0.3 {
                spans[spans.count - 1] = l.union(g.ink)
                reach = spans[spans.count - 1].maxX
            } else if !level(g), before.map({ !holds($0.char) }) ?? true {
                // Small letters after a sign that takes no exponent: a fraction set small, as in a line of prose.
                spans.append(g.ink)
                reach = g.ink.maxX
            }
        }
        for s in spans {
            // A sum's limits stand above and below it, with the sum between.
            let small = !left.contains { $0.size > body * 0.9 && !level($0) && $0.ink.midX > s.minX && $0.ink.midX < s.maxX }
            guard !small || !left.contains(where: { $0.size > body * 0.9 && level($0) && $0.ink.midX > s.minX && $0.ink.midX < s.maxX }) else { continue }
            let own = left.filter { $0.ink.midX > s.minX - 1 && $0.ink.midX < s.maxX + 1 && !($0.size > body * 0.9 && level($0)) }
            let top = own.filter { $0.ink.midY > axis }, bottom = own.filter { $0.ink.midY <= axis }
            guard let a = top.map(\.size).max(), let b = bottom.map(\.size).max(), min(a, b) > max(a, b) * 0.9 else { continue }
            // PDFKit can start a letter's box back in the space before it, past the sign the fraction follows.
            let start = left.last { $0.size > body * 0.9 && level($0) && $0.ink.midX < s.midX }?.ink.maxX ?? s.minX
            parts.append(Part(text: over(top, bottom), box: CGRect(x: max(s.minX, start), y: s.minY, width: s.maxX - max(s.minX, start), height: s.height)))
            let took = Set(own.map(\.at))
            left.removeAll { took.contains($0.at) }
        }
    }
    // A hat goes on the letter under it.
    var hats: [Int: String] = [:]
    for h in left where accents[h.char] != nil {
        guard let g = left.last(where: { $0.at != h.at && $0.size > h.size * 0.9 && $0.ink.minX < h.ink.midX && h.ink.midX < $0.ink.maxX + 1 && $0.ink.midY < h.ink.midY }) else { continue }
        hats[g.at] = accents[h.char]
        left.removeAll { $0.at == h.at }
    }
    let full = left.filter { $0.size > body * 0.9 }
    // A letter with a tail stands lower than its line.
    parts += full.map { g in
        Part(text: g.char + (hats[g.at] ?? ""), box: g.ink,
             mid: "gjpqy\u{3B2}\u{3B3}\u{3B6}\u{3B7}\u{3BC}\u{3BE}\u{3C1}\u{3C6}\u{3C7}\u{3C8}".contains(g.char) ? g.ink.minY + g.size * 0.45 : nil)
    }
    parts.sort { $0.box.minX < $1.box.minX }

    // Small letters, in the runs they're printed in.
    var runs: [(glyphs: [Glyph], box: CGRect)] = []
    for g in left where g.size <= body * 0.9 {
        if let k = runs.lastIndex(where: { r in
            g.ink.minX < r.box.maxX + body * 0.3 && min(r.box.maxY, g.ink.maxY) - max(r.box.minY, g.ink.minY) > min(r.box.height, g.ink.height) * 0.2
        }), !parts.contains(where: { $0.box.midX > runs[k].box.maxX && $0.box.midX < g.ink.minX }) {
            runs[k] = (runs[k].glyphs + [g], runs[k].box.union(g.ink))
        } else {
            runs.append(([g], g.ink))
        }
    }
    var marks: [Int: [Part]] = [:], alone: [Part] = []
    while !runs.isEmpty {
        let r = runs.removeFirst()
        // Under or over the letters of a sum or of "max", it belongs after the last of them; else to the one before.
        let under = parts.lastIndex { p in
            (p.box.midX > r.box.minX && p.box.midX < r.box.maxX || r.box.midX > p.box.minX && r.box.midX < p.box.midX)
                && min(p.box.maxY, r.box.maxY) - max(p.box.minY, r.box.minY) < r.box.height * 0.3
        }
        let before = parts.lastIndex { $0.box.midX < r.box.minX + 1 }
        if let k = under ?? before.flatMap({ holds(parts[$0].text) ? $0 : nil }) {
            marks[k, default: []].append(Part(text: formula(r.glyphs), box: r.box, mark: r.box.midY > parts[k].mid ?? parts[k].box.midY ? "^" : "_"))
        } else if let o = runs.firstIndex(where: { $0.box.minX < r.box.maxX && r.box.minX < $0.box.maxX }) {
            // Two small runs one over the other after a sign that takes no exponent: a small fraction.
            let other = runs.remove(at: o), up = r.box.midY > other.box.midY
            alone.append(Part(text: over(up ? r.glyphs : other.glyphs, up ? other.glyphs : r.glyphs), box: r.box.union(other.box)))
        } else {
            alone.append(Part(text: formula(r.glyphs), box: r.box))
        }
    }
    var written = parts.indices.map { k -> Part in
        var p = parts[k]
        for mark in ["_", "^"] {
            let own = (marks[k] ?? []).filter { $0.mark == mark }
            guard !own.isEmpty else { continue }
            p.text += mark + wrap(own.map(\.text).joined())
            p.box.size.width = max(p.box.maxX, own.map(\.box.maxX).max()!) - p.box.minX
        }
        return p
    }
    written = (written + alone).sorted { $0.box.minX < $1.box.minX }
    var out = "", edge: CGFloat?
    for p in written {
        if let edge, p.box.minX - edge > body * 0.17 { out += " " }
        out += p.text
        edge = p.box.maxX
    }
    return out
}
