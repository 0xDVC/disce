import Foundation
import BookKit
import PDFKit

/// A PDF passage as one run of prose: printed line breaks become spaces, and a word hyphenated at a line end is
/// joined again.
nonisolated func pdfProse(_ raw: String) -> String {
    raw.replacing(/(\p{L})-\s*\n\s*(\p{Ll})/, with: { "\($0.1)\($0.2)" })
        .replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
}

/// A PDF selection's words as the book means them: code line for line, each line indented as far as it sits on the
/// page (a PDF rarely keeps the spaces that indent a line, and Python's meaning is in them); anything else as prose.
/// Code is told by its typewriter face, from the page itself: every word is as wide per letter as every other,
/// where prose's “ill” and “mom” differ by a third or more. PDFKit's own font names can't say, since it reports
/// most books' text as Helvetica.
nonisolated func pdfText(_ sel: PDFSelection) -> String {
    let kept = pdfLines(sel)
    var styled: [PDFPage: NSAttributedString?] = [:]
    var raw = "", formula = false
    let pieces = pdfPieces(sel)
    for piece in pieces {
        var words = piece.words
        if !piece.formula, let r = piece.range {
            if styled[piece.page] == nil { styled[piece.page] = .some(piece.page.attributedString) }
            if let a = styled[piece.page] ?? nil, a.length == (piece.page.string as NSString?)?.length { words = pdfScripts(r, in: a) }
        }
        // A formula takes the comma after it as a word does.
        let tight = formula && words.first.map { ".,:;!?)]".contains($0) } == true || piece.formula && raw.last.map { "([".contains($0) } == true
        if !raw.isEmpty, !tight { raw += "\n" }
        raw += words
        formula = piece.formula
    }
    let prose = pdfProse(raw)
    // The gap a formula leaves makes two lines of one, which can look like code's.
    if pieces.contains(where: \.formula) { return prose }
    var lines: [(x: CGFloat, text: String, lead: Int, widths: [CGFloat])] = []
    for line in kept {
        guard let page = line.pages.first else { continue }
        let raw = (line.string ?? "").trimmingCharacters(in: .newlines)
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { continue }
        lines.append((line.bounds(for: page).minX, text, raw.prefix { $0 == " " }.count, letterWidths(line, on: page)))
    }
    let even = lines.filter { l in
        guard let lo = l.widths.min(), let hi = l.widths.max(), hi > 0 else { return false }
        return (hi - lo) / hi < 0.05
    }
    let code = even.flatMap(\.widths).count, all = lines.flatMap(\.widths).count
    guard lines.count > 1, code >= 3, Double(code) >= Double(all) * 0.6, let left = lines.map(\.x).min() else { return prose }
    let pitch = even.flatMap(\.widths).sorted()[code / 2]
    return lines.map { l in
        let measured = Int(((l.x - left) / pitch).rounded())
        return String(repeating: " ", count: measured > 0 ? measured : l.lead) + l.text
    }.joined(separator: "\n")
}

/// A PDF line's words with what's printed raised or lowered written out as TeX writes it, as a book's formulas are:
/// `10^{−5}`, `β_1`. PDFKit read the page's “10⁻⁵” out as “10−5”, and Ask's tutor took it for ten minus five. Only
/// smaller type off the line counts, so small capitals, set smaller on the line, stay as they are.
nonisolated func pdfScripts(_ range: NSRange, in a: NSAttributedString) -> String {
    let lift = NSAttributedString.Key("CTBaselineOffset")
    func size(_ at: [NSAttributedString.Key: Any]) -> CGFloat { (at[.font] as? NSFont)?.pointSize ?? 0 }
    var runs: [(text: String, mark: String?)] = [], body: CGFloat = 0
    a.enumerateAttributes(in: range) { at, _, _ in body = max(body, size(at)) }
    a.enumerateAttributes(in: range) { at, r, _ in
        let text = a.attributedSubstring(from: r).string, off = (at[lift] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        let mark: String? = size(at) < body * 0.9 && abs(off) >= body * 0.1 ? (off > 0 ? "^" : "_") : nil
        // Its spaces stay on the line: “β1 =” sets the space after the 1 in the 1's own small type.
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mark, !word.isEmpty, let lead = text.range(of: word) else { return runs.append((text, nil)) }
        runs += [(String(text[..<lead.lowerBound]), nil), (word, mark), (String(text[lead.upperBound...]), nil)]
    }
    // A minus and its digit can come as two runs: one raised `{−5}`, not `^−^5`.
    runs = runs.filter { !$0.text.isEmpty }.reduce(into: []) { out, r in
        if let m = r.mark, out.last?.mark == m { out[out.count - 1].text += r.text } else { out.append(r) }
    }
    return runs.map { r in r.mark.map { $0 + (r.text.count > 1 ? "{\(r.text)}" : r.text) } ?? r.text }.joined()
}

/// A PDF selection's lines, less the page number printed where its words run on over a page's end: going on to the
/// next page takes the rest of the page, its number at the foot or head included, and that number was highlighted
/// and quoted along with the words.
nonisolated func pdfLines(_ sel: PDFSelection) -> [PDFSelection] {
    let lines = sel.selectionsByLine()
    guard let first = sel.pages.first, let last = sel.pages.last, first != last else { return lines }
    return lines.indices.filter { i in
        guard let page = lines[i].pages.first,
              case let t = (lines[i].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
              t.count <= 4, t.allSatisfy(\.isNumber) || t == page.label else { return true }
        let opens = page != first && (i == 0 || lines[i - 1].pages.first != page)
        let closes = page != last && (i == lines.count - 1 || lines[i + 1].pages.first != page)
        return !opens && !closes
    }.map { lines[$0] }
}

/// Part of a printed line of a PDF selection, or a formula in it. `ink` is where its letters are printed, inside `box`.
nonisolated struct PDFPiece {
    let page: PDFPage, box: CGRect, ink: CGRect, words: String, range: NSRange?, formula: Bool
}

/// A PDF selection's lines in the order they're read, each cut where a formula is printed that the page's own text
/// leaves till its end (`pdfStrays`), and the formula put in there.
nonisolated func pdfPieces(_ sel: PDFSelection) -> [PDFPiece] {
    var out: [PDFPiece] = []
    let lines = pdfLines(sel)
    for page in sel.pages {
        let n = sel.numberOfTextRanges(on: page)
        guard n > 0, let text = page.string as NSString? else { continue }
        let from = sel.range(at: 0, on: page).location, to = NSMaxRange(sel.range(at: n - 1, on: page))
        var strays = pdfStrays(page).inside(NSRange(location: from, length: to - from))[...]
        // Selected to the page's end, a formula's own letters are in the selection too.
        let moved = strays.reduce(into: IndexSet()) { $0.formUnion($1.letters) }
        let printed = PDFInk(page)
        func add(_ r: NSRange, _ box: CGRect) {
            let ink = printed(r).values.reduce(CGRect.null) { $0.union($1) }
            out.append(PDFPiece(page: page, box: box, ink: ink.isNull ? box : ink, words: text.substring(with: r), range: r, formula: false))
        }
        func put(before at: Int) {
            while let s = strays.first, s.at <= at {
                out.append(PDFPiece(page: page, box: s.box, ink: s.box, words: s.text, range: nil, formula: true))
                strays.removeFirst()
            }
        }
        for line in lines where line.pages.contains(page) {
            guard line.numberOfTextRanges(on: page) > 0, case let r = line.range(at: 0, on: page), NSMaxRange(r) <= text.length else {
                let box = line.bounds(for: page)
                out.append(PDFPiece(page: page, box: box, ink: box, words: line.string ?? "", range: nil, formula: false))
                continue
            }
            if !moved.isEmpty, (r.location..<NSMaxRange(r)).allSatisfy({ i in
                moved.contains(i) || UnicodeScalar(text.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) == true
            }) { continue }
            put(before: r.location)
            var at = r.location
            while let s = strays.first, s.at < NSMaxRange(r) {
                let part = NSRange(location: at, length: s.at - at)
                add(part, pdfBox(part, on: page))
                put(before: s.at)
                at = s.at
            }
            let rest = NSRange(location: at, length: NSMaxRange(r) - at)
            // Cut at its end, all that's left is the line break.
            guard at == r.location || text.substring(with: rest).contains(where: { !$0.isWhitespace }) else { continue }
            add(rest, at == r.location ? line.bounds(for: page) : pdfBox(rest, on: page))
        }
        put(before: to)
    }
    return out
}

/// The bands a PDF highlight is drawn as, from the boxes of its pieces in reading order, each with its page.
/// PDFKit gives an equation as several "lines", a fraction's top and bottom each its own, so pieces printed level
/// with each other, going by their ink, are covered as one. It also makes a line's box taller than the lines are
/// apart, so one line's band reached into the next, doubling the colour where they met, and the first line's reached up
/// over the words above, which weren't highlighted. Lines one above the other on a page now meet halfway, and the first
/// and last give up as much at their outer edge. Where one is taller, as with a root in it, the extra is taken off that
/// one first.
nonisolated func pdfBands<Page: Equatable>(_ pieces: [(page: Page, box: CGRect, ink: CGRect)]) -> [(page: Page, box: CGRect)] {
    var lines: [(page: Page, box: CGRect, ink: CGRect)] = []
    for var p in pieces {
        // A maths font's box can be four lines tall: no more of it than a line has round its letters.
        let low = max(p.box.minY, p.ink.minY - 4), high = min(p.box.maxY, p.ink.maxY + 4)
        p.box = CGRect(x: p.box.minX, y: low, width: p.box.width, height: max(1, high - low))
        // Joined to the piece before, it can reach the one before that, as a matrix's right bracket does.
        while let l = lines.last, l.page == p.page, case let (a, b) = (l.ink, p.ink),
              min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) * 0.25,
              max(l.box.minX, p.box.minX) - min(l.box.maxX, p.box.maxX) < max(l.box.height, p.box.height) {
            p = (l.page, l.box.union(p.box), a.union(b))
            lines.removeLast()
        }
        lines.append(p)
    }
    // How much each line gave up to the line above it and to the one below (PDF space: y grows up the page), and how
    // much of that was the box's usual extra height rather than something tall in the line.
    var top = [CGFloat](repeating: 0, count: lines.count), bottom = top, usual = top
    for i in lines.indices.dropFirst() where lines[i].page == lines[i - 1].page {
        let a = lines[i - 1].box, b = lines[i].box
        let over = b.maxY - a.minY
        guard over > 0, b.midY < a.midY, a.minX < b.maxX, b.minX < a.maxX else { continue }
        let extra = min(over, abs(a.height - b.height)), half = (over - extra) / 2
        bottom[i - 1] = half + (a.height > b.height ? extra : 0)
        top[i] = half + (b.height > a.height ? extra : 0)
        usual[i - 1] = max(usual[i - 1], half)
        usual[i] = max(usual[i], half)
    }
    for i in lines.indices {
        // A line with no neighbour on one side gives up there what it gave up on the other.
        let t = top[i] > 0 || bottom[i] == 0 ? top[i] : usual[i]
        let b = bottom[i] > 0 || top[i] == 0 ? bottom[i] : usual[i]
        let box = lines[i].box
        lines[i].box = CGRect(x: box.minX, y: box.minY + b, width: box.width, height: max(1, box.height - t - b))
    }
    return lines.map { ($0.page, $0.box) }
}

/// The words selected in a PDF grown or shrunk from their far end by an arrow key (123 to 126), a word or a line at a
/// time and on over the page's end, or nil when the key can't move it: at the book's last line, say. `x` is where up
/// and down keep to across the page, so lines too short to reach it don't pull the ones after them in; pass back the
/// one returned while the keys stay up and down.
nonisolated func pdfGrown(_ sel: PDFSelection, by key: UInt16, x: CGFloat? = nil) -> (words: PDFSelection, x: CGFloat?)? {
    guard let first = sel.pages.first, var page = sel.pages.last, let pdf = page.document,
          sel.numberOfTextRanges(on: first) > 0, case let n = sel.numberOfTextRanges(on: page), n > 0,
          var text = page.string as NSString?, text.length > 0 else { return nil }
    let start = sel.range(at: 0, on: first).location
    // PDFKit's ranges and its page's text don't always agree on length; past the text, nothing can be looked at.
    var end = min(text.length, NSMaxRange(sel.range(at: n - 1, on: page)))
    guard start != NSNotFound, end > 0 else { return nil }
    func space(_ i: Int) -> Bool { UnicodeScalar(text.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) == true }
    // At a line's end PDFKit counts the line break in, and ⇧← would only take that off, for whole words to put back.
    while end > 1, space(end - 1) { end -= 1 }
    let step = key == 124 || key == 125 ? 1 : -1
    /// On to the next page that way with words on it, no further back than the first selected.
    func turn() -> Bool {
        var i = pdf.index(for: page) + step
        while i >= pdf.index(for: first), i < pdf.pageCount {
            if let p = pdf.page(at: i), let s = p.string, s.contains(where: { !$0.isWhitespace }) {
                page = p
                text = s as NSString
                return true
            }
            i += step
        }
        return false
    }
    var keep: CGFloat?
    switch key {
    case 124:
        // On to the end of the next word: a step of one character lands on a space, which whole words drop again.
        while end < text.length, space(end) { end += 1 }
        if end == text.length {
            guard turn() else { return nil }
            end = 0
            while space(end) { end += 1 }
        }
        while end < text.length, !space(end) { end += 1 }
    case 123:
        // Back past the last word to the end of the one before it, never past the first.
        var i = end - 1
        while i > 0, !space(i) { i -= 1 }
        while i > 0, space(i - 1) { i -= 1 }
        if first == page {
            guard i > start else { return nil }
        } else if i == 0 {
            guard turn() else { return nil }
            i = text.length
            while space(i - 1) { i -= 1 }
        }
        end = i
    case 125, 126:
        // The nearest letter on the line below or above, which is its last when the line is short.
        let at = x ?? pdfBox(NSRange(location: end - 1, length: 1), on: page).midX
        keep = at
        var line = pdfLine(on: page, past: end - 1, by: step)
        if line.isEmpty, turn() { line = pdfLine(on: page, past: nil, by: step) }
        func away(_ b: CGRect) -> CGFloat { max(b.minX - at, at - b.maxX, 0) }
        let i = line.min { away($0.box) < away($1.box) }?.index
        // Up from the line it starts on leaves the first word.
        guard let to = i ?? (key == 126 && first == page ? start : nil) else { return nil }
        end = (first == page ? max(start, to) : to) + 1
    default: return nil
    }
    return pdf.selection(from: first, atCharacterIndex: start, to: page, atCharacterIndex: end - 1).map { ($0, keep) }
}

/// Where letters of a page's text are printed. PDFKit's own `characterBounds` leaves the line breaks out of its count,
/// so it answers for a letter further on with every line down the page.
nonisolated func pdfBox(_ r: NSRange, on page: PDFPage) -> CGRect {
    page.selection(for: r)?.bounds(for: page) ?? .null
}

/// The letters of the line below (`step` 1) or above (-1) the one a letter is on, or of the page's first or last line
/// for none. Read in the text's order, so a column's foot leads to the next column's head. Text PDFKit breaks where
/// a gap falls, as between a table's cells, is one line when it stands level.
private nonisolated func pdfLine(on page: PDFPage, past letter: Int?, by step: Int) -> [(index: Int, box: CGRect)] {
    guard let text = page.string as NSString? else { return [] }
    func level(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.midY - b.midY) < max(a.height, b.height) / 2 }
    func blank(_ r: NSRange) -> Bool { text.substring(with: r).allSatisfy(\.isWhitespace) }
    var at = step > 0 ? 0 : text.length - 1, from = CGRect.null
    if let letter {
        let r = text.lineRange(for: NSRange(location: letter, length: 0))
        from = pdfBox(r, on: page)
        at = step > 0 ? NSMaxRange(r) : r.location - 1
    }
    var line: [NSRange] = [], box = CGRect.null
    while at >= 0, at < text.length {
        let r = text.lineRange(for: NSRange(location: at, length: 0))
        at = step > 0 ? NSMaxRange(r) : r.location - 1
        if blank(r) { continue }
        let b = pdfBox(r, on: page)
        if !from.isNull, level(b, from) { continue }
        if !line.isEmpty, !level(b, box) { break }
        line.append(r)
        box = box.union(b)
    }
    return line.flatMap { $0.location..<NSMaxRange($0) }.map { NSRange(location: $0, length: 1) }.filter { !blank($0) }
        .map { ($0.location, pdfBox($0, on: page)) }
}

/// The code listing a point on a PDF page falls in: the line there, when it is set in a typewriter face, and the
/// lines above and below it at the same letter width, across at most one blank line. A line with no word of two
/// letters, such as a closing brace, joins the listing round it. Nil anywhere else, and for a lone line of one word,
/// which a heading in an even face could be.
nonisolated func codeListing(on page: PDFPage, at point: CGPoint) -> PDFSelection? {
    guard let all = page.selection(for: page.bounds(for: .cropBox)) else { return nil }
    let lines = all.selectionsByLine().filter { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    let boxes = lines.map { $0.bounds(for: page) }
    guard let i = boxes.firstIndex(where: { $0.minY - 2 <= point.y && point.y <= $0.maxY + 2 && point.x >= $0.minX - 24 }) else { return nil }
    let widths = lines.map { letterWidths($0, on: page) }
    func pitch(_ w: [CGFloat]) -> CGFloat? {
        guard let lo = w.min(), let hi = w.max(), hi > 0, (hi - lo) / hi < 0.05 else { return nil }
        return w.sorted()[w.count / 2]
    }
    guard let p = pitch(widths[i]) else { return nil }
    func joins(_ k: Int, _ near: Int) -> Bool {
        guard lines.indices.contains(k),
              abs(boxes[k].midY - boxes[near].midY) <= max(boxes[k].height, boxes[near].height) * 3 else { return false }
        if widths[k].isEmpty { return true }
        guard let q = pitch(widths[k]) else { return false }
        return abs(q - p) / p < 0.05
    }
    var lo = i, hi = i
    while joins(lo - 1, lo) { lo -= 1 }
    while joins(hi + 1, hi) { hi += 1 }
    guard widths[lo...hi].joined().count >= 2 else { return nil }
    guard let sel = lines[lo].copy() as? PDFSelection else { return nil }
    for k in lo...hi where k > lo { sel.add(lines[k]) }
    return sel
}

/// The width per letter of each word of two letters or more on one line of a PDF page.
private nonisolated func letterWidths(_ line: PDFSelection, on page: PDFPage) -> [CGFloat] {
    guard line.numberOfTextRanges(on: page) > 0, let s = page.string as NSString? else { return [] }
    let r = line.range(at: 0, on: page), end = min(NSMaxRange(r), s.length)
    var out: [CGFloat] = [], start = -1
    for i in r.location...end {
        if i < end, !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(s.character(at: i)) ?? " ") {
            if start < 0 { start = i }
            continue
        }
        if start >= 0, i - start >= 2, let w = page.selection(for: NSRange(location: start, length: i - start)) {
            out.append(w.bounds(for: page).width / CGFloat(i - start))
        }
        start = -1
    }
    return out
}

/// Text with every space, line break and soft hyphen taken out, so two layouts of the same words compare equal, and
/// the marks a raised or lowered letter is written out with (`pdfScripts`), which the page's own text hasn't got.
nonisolated func bareText(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && !"\u{AD}^_{}".unicodeScalars.contains($0) }))
}

extension String {
    /// The 32 characters (UTF-16, as PDFKit and the page script count them) either side of an offset.
    nonisolated func around(_ i: Int) -> (before: String, after: String) {
        let ns = self as NSString, i = min(max(0, i), ns.length)
        let a = max(0, i - 32), b = min(ns.length, i + 32)
        return (ns.substring(with: NSRange(location: a, length: i - a)), ns.substring(with: NSRange(location: i, length: b - i)))
    }
}

/// Where saved words sit in a page's text now. Every copy of the words counts, whatever spaces, line breaks or
/// line-end hyphens fall between their letters; the copy whose surroundings match the saved context best wins,
/// then the one nearest where they were. Nil when the words aren't there at all.
nonisolated func relocate(_ text: String, prefix: String?, suffix: String?, near: Int, in page: String) -> NSRange? {
    let want = bareText(text)
    guard !want.isEmpty else { return nil }
    let pattern = want.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "(?:-?[\\s\\u00AD^_{}]+)?")
    guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = page as NSString
    let pre = Array(bareText(prefix ?? "").reversed()), suf = Array(bareText(suffix ?? ""))
    func shared(_ x: [Character], _ y: [Character]) -> Int {
        var k = 0
        while k < min(x.count, y.count), x[k] == y[k] { k += 1 }
        return k
    }
    var best: NSRange?, score = -Double.infinity
    for m in re.matches(in: page, range: NSRange(location: 0, length: ns.length)) {
        let r = m.range, from = max(0, r.location - 64), to = min(ns.length, NSMaxRange(r) + 64)
        let before = Array(bareText(ns.substring(with: NSRange(location: from, length: r.location - from))).reversed())
        let after = Array(bareText(ns.substring(with: NSRange(location: NSMaxRange(r), length: to - NSMaxRange(r)))))
        let s = Double(shared(before, pre) + shared(after, suf)) - Double(abs(r.location - near)) / 100_000
        if s > score { score = s; best = r }
    }
    return best
}
