import Foundation
import PDFKit

/// A PDF's pages as passages, under the outline entry each part falls in. A page where a section starts is cut at
/// the section's heading: the words above it end the section before, which otherwise runs on under the next one's page
/// and is left a sentence long. Without the heading on the page, the section starts at the page's top.
/// Running heads (\u{201C}3.7 \u{2022} TCP CONGESTION CONTROL 263\u{201D}) are left out: a first line whose letters repeat atop
/// three or more pages is the book's furniture, not its text. A passage still starts at its offset in the page's text
/// as it's read (`PDFReading`).
public func pdfPassages(_ pdf: PDFDocument, title: String, pages range: Range<Int>? = nil) -> [Passage] {
    let labels = printedPageLabels(pdf)
    let contents = pdfContents(pdf, labels: labels)
    let indices = range?.clamped(to: 0..<pdf.pageCount) ?? 0..<pdf.pageCount
    let pages = indices.map { pdf.page(at: $0).map { PDFReading($0).text } ?? "" }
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

/// A PDF's own outline as a contents list, each row with the page number `labels` gives its page. A title broken
/// over lines reads as one line, and an entry with no title is left out, as a blank row would be.
public func pdfContents(_ doc: PDFDocument, labels: [String?]) -> [ContentsEntry] {
    var out: [ContentsEntry] = []
    func walk(_ o: PDFOutline, _ depth: Int) {
        for i in 0..<o.numberOfChildren {
            guard let c = o.child(at: i) else { continue }
            let label = (c.label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let page = c.destination?.page, !label.isEmpty else { walk(c, depth); continue }
            let (number, title) = EPUBBook.splitNumber(label)
            out.append(ContentsEntry(id: out.count, depth: depth, number: number, title: title,
                                     spine: doc.index(for: page), target: .start, page: labels[doc.index(for: page)]))
            walk(c, depth + 1)
        }
    }
    if let root = doc.outlineRoot { walk(root, 0) }
    for i in out.indices where i + 1 < out.count { out[i].hasChildren = out[i + 1].depth > out[i].depth }
    return out
}

/// Where a section's heading starts in its page's text: the last run of up to three whole lines whose letters and
/// digits are one of its titles (\u{201C}1 Introduction\u{201D}, \u{201C}Introduction\u{201D}), so a running head that also carries a page
/// number (\u{201C}1.4.2 End-to-End Metrics 37\u{201D}) never counts. Broken ligatures (\u{201C}fi rst\u{201D}) and a title wrapped over two
/// lines still match. Nil when it isn't there.
func headingOffset(_ titles: [String], in text: String, after skip: Int = 0) -> Int? {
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
public func printedPageLabels(_ pdf: PDFDocument) -> [String?] {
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
func printedPageOffset(_ edges: [Int: String]) -> Int? {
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
