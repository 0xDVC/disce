import CoreGraphics
import PDFKit

/// A figure on a PDF page: the area it covers and its caption's (null when it has none), in the page's own
/// coordinates, and the caption as the PDF has it.
public struct PDFFigure: Equatable {
    public let area: CGRect
    public let captionArea: CGRect
    public let caption: String
}

/// Finds a page's figures from their captions, as PDFFigures 2.0 does (Clark and Divvala, 2016). A PDF draws a
/// figure as lines, shapes and words like any others, so nothing marks one; its caption does. So: the captions
/// first, by how they start ("Figure 1.2", "Fig. 3"); then the page's running text, told from the short, scattered
/// words inside figures by its full lines in paragraphs; then, beside each caption, whatever is drawn between it and
/// the running text. What is drawn is read off the page rendered as a picture, as PDFigCapX does, so lines, shapes
/// and embedded pictures count alike and no drawing commands need reading. Tables are words, readable where they
/// are, so their captions only mark where a figure can't reach. A drawing with no caption is found from what is
/// drawn alone (as PyMuPDF's cluster_drawings finds one): strokes and pictures close together, with the words on them.
public enum PDFFigures {
    /// The start of a caption, and the figure's name in it: "Figure 1.2", "Fig. 3a", "Table 4", not "Figure 1.19(b)";
    /// or "Table . Truth table…", where the book's font left the number out of the text.
    /// Regex isn't Sendable, but this one is never changed after it is made, so any thread may read it.
    nonisolated(unsafe) static let caption = /^(Figure|FIGURE|Fig\.?|FIG\.?|Exhibit|EXHIBIT|Chart|Table|TABLE)(?:\s*([A-Z]?\d+(?:[.\-–]\d+)*[a-z]?)(?=[\s:|—–♦•)-]|\.(?!\d)|$)|\s+(?=\.\s))/

    /// A line of the page's text, in points from the crop box's top-left corner.
    private struct Line {
        var text: String
        var r: CGRect
    }

    public static func find(on page: PDFPage) -> [PDFFigure] {
        let box = page.bounds(for: .cropBox)
        guard page.rotation == 0, box.width > 72, box.height > 72, box.width * box.height < 4_000_000,
              let ref = page.pageRef, let all = page.selection(for: box) else { return [] }
        func down(_ r: CGRect) -> CGRect { CGRect(x: r.minX - box.minX, y: box.maxY - r.maxY, width: r.width, height: r.height) }
        func onPage(_ r: CGRect) -> CGRect { CGRect(x: box.minX + r.minX, y: box.maxY - r.maxY, width: r.width, height: r.height) }
        // PDFKit can break one line into pieces where the words are spaced wide; pieces on one baseline that nearly
        // touch are put back together.
        var lines: [Line] = []
        for piece in all.selectionsByLine().compactMap({ s -> Line? in
            let t = (s.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let r = s.bounds(for: page)
            return t.isEmpty || r.isEmpty ? nil : Line(text: t, r: down(r))
        }).sorted(by: { $0.r.minX < $1.r.minX }) {
            let h = piece.r.height
            if let i = lines.lastIndex(where: { l in
                abs(l.r.minY - piece.r.minY) < h * 0.3 && abs(l.r.height - h) < h * 0.3
                    && piece.r.minX - l.r.maxX > -h * 0.5 && piece.r.minX - l.r.maxX < h * 0.6
            }) {
                lines[i].text += " " + piece.text
                lines[i].r = lines[i].r.union(piece.r)
            } else { lines.append(piece) }
        }
        lines.sort { $0.r.minY < $1.r.minY }
        guard !lines.isEmpty else { return [] }

        // The running text's size and measure: its lines are the long ones.
        let long = lines.filter { $0.text.count >= 30 }
        let bodyH = median((long.isEmpty ? lines : long).map(\.r.height))
        func bodySized(_ l: Line) -> Bool { abs(l.r.height - bodyH) <= bodyH * 0.3 }
        let measure = percentile(lines.filter(bodySized).map(\.r.width), 0.9)
        /// A full line of running text: of its size, most of the measure, and as many letters as that width holds
        /// (not two labels far apart, "Client      10 Clients").
        func full(_ l: Line) -> Bool { bodySized(l) && l.r.width >= measure * 0.6 && CGFloat(l.text.count) * bodyH * 0.8 >= l.r.width }
        func overlapX(_ a: CGRect, _ b: CGRect) -> CGFloat { max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX)) }
        /// The line just above or below one, if it follows on as the next line of the same text would.
        func next(to l: Line, above: Bool, within gap: CGFloat) -> Line? {
            func g(_ o: Line) -> CGFloat { above ? l.r.minY - o.r.maxY : o.r.minY - l.r.maxY }
            return lines.filter { o in
                g(o) > -l.r.height * 0.4 && g(o) <= gap && overlapX(o.r, l.r) > min(o.r.width, l.r.width) * 0.3 && o.r != l.r
            }.min { abs(g($0)) < abs(g($1)) }
        }

        // Captions: a line that starts as one and goes on as one ("Figure 3: The…", not "Figure 3 shows…" or
        // "Fig. 3), when…"), unless it carries on a paragraph's line above it; with the lines that follow it closely,
        // up to a gap or a short line ending a sentence.
        var captions: [(figure: Bool, lines: [Line])] = []
        var used = Set<Int>()
        for (i, l) in lines.enumerated() where !used.contains(i) {
            guard let m = l.text.prefixMatch(of: caption) else { continue }
            let rest = l.text[m.range.upperBound...].drop { $0.isWhitespace }
            if let c = rest.first, c.isLowercase || ",;)".contains(c) { continue }
            if let above = next(to: l, above: true, within: bodyH * 0.5), full(above),
               abs(above.r.minX - l.r.minX) <= 3 || abs(above.r.maxX - l.r.maxX) <= 3 { continue }
            var block = [l]
            used.insert(i)
            let pitchGap = max(bodyH, l.r.height) * 0.6
            while block.count < 10, let last = block.last, !(last.text.hasSuffix(".") && last.r.width < block[0].r.width * 0.85 && block.count > 1),
                  let n = next(to: last, above: false, within: pitchGap), n.text.prefixMatch(of: caption) == nil,
                  abs(n.r.height - l.r.height) <= l.r.height * 0.3,
                  let j = lines.firstIndex(where: { $0.r == n.r && $0.text == n.text }), !used.contains(j) {
                block.append(n)
                used.insert(j)
            }
            captions.append((!m.1.uppercased().hasPrefix("TABLE"), block))
        }
        let captionAreas = captions.map { $0.lines.map(\.r).united }

        // Running text: paragraphs of two or more lines, at least half of them full; a lone line as wide as the
        // text ("…as follows:"); four or more lines of text's size set close from the text's margin (code, a list).
        // And the running head and foot.
        var blocks: [[Line]] = []
        for (i, l) in lines.enumerated() where !used.contains(i) {
            if let k = blocks.lastIndex(where: { b in
                let last = b.last!
                let g = l.r.minY - last.r.maxY
                return g > -bodyH * 0.4 && g <= bodyH * 0.8 && overlapX(l.r, last.r) > min(l.r.width, last.r.width) * 0.5
            }) { blocks[k].append(l) } else { blocks.append([l]) }
        }
        // What is drawn: a pixel a point, inked where it differs from the paper by more than a code listing's pale
        // ground, so a diagram's pale fills count.
        let h = Int(box.height.rounded(.up)), w = Int(box.width.rounded(.up))
        var pixels = [UInt8](repeating: 255, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(ref)
            return true
        }
        guard drawn else { return [] }
        var counts = [Int](repeating: 0, count: 256)
        for p in pixels { counts[Int(p)] += 1 }
        let paper = counts.indices.max { counts[$0] < counts[$1] }!
        var ink = pixels.map { abs(Int($0) - paper) > 20 }
        /// The rows and columns of pixels an area covers.
        func rows(_ r: CGRect) -> Range<Int> { max(0, Int(r.minY))..<min(h, Int(r.maxY.rounded(.up))) }
        func columns(_ r: CGRect) -> Range<Int> { max(0, Int(r.minX))..<min(w, Int(r.maxX.rounded(.up))) }
        // What is drawn other than words: lines, shapes, pictures.
        var shapes = ink
        for l in lines {
            let e = l.r.insetBy(dx: -1.5, dy: -1.5)
            for y in rows(e) {
                for x in columns(e) { shapes[y * w + x] = false }
            }
        }
        /// Whether lines stand on bare paper, with nothing drawn close around them but their words: text, not the
        /// labels of a figure or the words on a screenshot.
        func bare(_ b: [Line]) -> Bool {
            let words = b.map { $0.r.insetBy(dx: -1.5, dy: -1.5) }
            let e = words.united.insetBy(dx: -6, dy: -4)
            var n = 0
            for y in rows(e) {
                for x in columns(e) where ink[y * w + x] {
                    if !words.contains(where: { $0.contains(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)) }) { n += 1 }
                }
            }
            return n < 12
        }

        let paragraphs = blocks.filter { b in b.count >= 2 && b.filter(full).count * 2 >= b.count }
        let margins = paragraphs.joined().filter(full).map(\.r.minX)
        let prose = paragraphs + blocks.filter { b in
            (b.count == 1 && full(b[0]) && b[0].r.width >= measure * 0.85
                || b.count >= 4 && b.allSatisfy(bodySized) && margins.contains { m in b.contains { abs($0.r.minX - m) <= 4 } })
                && bare(b)
        }
        let heads = lines.filter { $0.r.midY < box.height * 0.08 || $0.r.midY > box.height * 0.92 }.map(\.r)
        let body = prose.joined().map(\.r) + heads
        let textAreas = prose.map { $0.map(\.r).united }

        // Taken out of what is drawn: the running text and the captions.
        for r in body + captionAreas {
            let e = r.insetBy(dx: -1.5, dy: -1.5)
            for y in rows(e) {
                for x in columns(e) { ink[y * w + x] = false }
            }
        }

        var found: [(figure: PDFFigure, gap: CGFloat)] = []
        /// What is drawn on either side of each table's caption: its rules and cells, kept clear of the drawings below.
        var tables: [CGRect] = []
        for (c, cap) in zip(captionAreas, captions) {
            // Its column: the page, less any paragraphs wholly to either side of the caption. The figure stops at
            // text across the column, not at words beside it, such as a screenshot's callouts.
            var lo: CGFloat = 0, hi = CGFloat(w)
            for r in paragraphs.joined().map(\.r) {
                if r.maxX <= c.minX { lo = max(lo, r.maxX) }
                if r.minX >= c.maxX { hi = min(hi, r.minX) }
            }
            let column = CGRect(x: lo, y: 0, width: hi - lo, height: 1)
            let stops = textAreas.filter { overlapX($0, column) >= column.width * 0.4 }
                + (heads + captionAreas.filter { $0 != c }).filter { overlapX($0, column) > 2 }
            let x0 = max(0, Int(lo.rounded(.up))), x1 = min(w, Int(hi))
            func inked(_ y: Int) -> Bool { (x0..<x1).contains { ink[y * w + $0] } }
            func stopped(_ y: Int) -> Bool { stops.contains { CGFloat(y) + 0.5 >= $0.minY && CGFloat(y) + 0.5 <= $0.maxY } }
            func shaped(_ y: Int) -> Bool { (x0..<x1).contains { shapes[y * w + $0] } }
            /// Rows drawn on, walking away from the caption: what starts near it and doesn't break for long. Past a
            /// wider break it goes on only into enough drawing to be another part of the same figure (the other
            /// half of a pair of plots), not into words such as a paper's authors or a rule under the running head.
            func walk(up: Bool) -> (ClosedRange<Int>, CGFloat)? {
                var y = up ? Int(c.minY) - 2 : Int(c.maxY.rounded(.up)) + 2
                var first: Int?, last = 0, gap = 0
                var far = false, farShaped = 0
                while y >= 0 && y < h && !stopped(y) {
                    if inked(y) {
                        if first == nil { first = y; last = y } else if far {
                            if shaped(y) { farShaped += 1 }
                            if farShaped >= 18 { last = y; far = false }
                        } else if gap > 24 { far = true; farShaped = shaped(y) ? 1 : 0 } else { last = y }
                        gap = 0
                    } else {
                        gap += 1
                        if first == nil ? gap > 40 : gap > (far ? 24 : 72) { break }
                    }
                    y += up ? -1 : 1
                }
                guard let first else { return nil }
                let start = up ? Int(c.minY) - first : first - Int(c.maxY)
                return (min(first, last)...max(first, last), CGFloat(start))
            }
            guard cap.figure else {
                for up in [true, false] {
                    if let (rows, _) = walk(up: up) { tables.append(CGRect(x: lo, y: CGFloat(rows.lowerBound), width: hi - lo, height: CGFloat(rows.count))) }
                }
                continue
            }
            for up in [true, false] {
                guard let (rows, gap) = walk(up: up), rows.count >= 18 else { continue }
                var minX = x1, maxX = x0
                for y in rows { for x in x0..<x1 where ink[y * w + x] { minX = min(minX, x); maxX = max(maxX, x) } }
                guard maxX - minX >= 30 else { continue }
                // A little paper round it, short of the words above and below.
                let across = CGRect(x: CGFloat(minX), y: 0, width: CGFloat(maxX - minX + 1), height: 1)
                var top = CGFloat(rows.lowerBound) - 4, bottom = CGFloat(rows.upperBound + 1) + 4
                for s in stops where overlapX(s, across) > 0 {
                    if s.maxY <= CGFloat(rows.lowerBound) { top = max(top, s.maxY + 1) }
                    if s.minY >= CGFloat(rows.upperBound + 1) { bottom = min(bottom, s.minY - 1) }
                }
                let r = CGRect(x: CGFloat(minX) - 4, y: top, width: CGFloat(maxX - minX + 9), height: bottom - top)
                found.append((PDFFigure(area: onPage(r).intersection(box), captionArea: onPage(c),
                                        caption: cap.lines.map(\.text).joined(separator: "\n")), gap))
                break
            }
        }
        // Two captions can't claim one figure: the nearer keeps it.
        let captioned = found.filter { f in
            !found.contains { o in
                o.figure != f.figure && o.gap < f.gap
                    && o.figure.area.intersection(f.figure.area).width * o.figure.area.intersection(f.figure.area).height
                        > min(o.figure.area.width * o.figure.area.height, f.figure.area.width * f.figure.area.height) * 0.5
            }
        }.map(\.figure)

        // Drawings with no caption: strokes and pictures in clusters, each part within a few points of the next (on a
        // grid of 3-point cells, two cells apart), with the words on them and right beside them (a diagram's
        // labels). Not one too small to be more than an icon or so big it is the page (a scan, a backdrop), nor one
        // that runs off the page's edge (a band, a chapter's banner) or sits in its running head or foot, nor one in
        // a table (its rules), nor one round running text (a sidebar's box).
        let cell = 3, gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
        var on = [Bool](repeating: false, count: gw * gh)
        for y in 0..<h { for x in 0..<w where shapes[y * w + x] { on[y / cell * gw + x / cell] = true } }
        var seen = on.map { !$0 }
        var clusters: [CGRect] = []
        for start in on.indices where !seen[start] {
            seen[start] = true
            var stack = [start], x0 = gw, y0 = gh, x1 = 0, y1 = 0
            while let i = stack.popLast() {
                let cx = i % gw, cy = i / gw
                x0 = min(x0, cx); y0 = min(y0, cy); x1 = max(x1, cx); y1 = max(y1, cy)
                for ny in max(0, cy - 2)...min(gh - 1, cy + 2) {
                    for nx in max(0, cx - 2)...min(gw - 1, cx + 2) where !seen[ny * gw + nx] {
                        seen[ny * gw + nx] = true
                        stack.append(ny * gw + nx)
                    }
                }
            }
            // To the pixel: the cells round it are three points wide.
            var px0 = w, py0 = h, px1 = 0, py1 = 0
            for y in y0 * cell..<min(h, (y1 + 1) * cell) {
                for x in x0 * cell..<min(w, (x1 + 1) * cell) where shapes[y * w + x] {
                    px0 = min(px0, x); py0 = min(py0, y); px1 = max(px1, x); py1 = max(py1, y)
                }
            }
            clusters.append(CGRect(x: px0, y: py0, width: px1 - px0 + 1, height: py1 - py0 + 1))
        }
        let proseLines = prose.joined().map(\.r)
        let taken = captioned.map { down($0.area) } + captionAreas + tables
        func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        var drawings: [CGRect] = []
        for c in clusters where c.width >= 24 && c.height >= 24 && area(c) >= 2500 && area(c) <= CGFloat(w * h) * 0.6
            && c.minX > 1 && c.minY > 1 && c.maxX < CGFloat(w - 1) && c.maxY < CGFloat(h - 1)
            && c.midY > box.height * 0.08 && c.midY < box.height * 0.92 {
            guard !taken.contains(where: { $0.intersects(c) }),
                  proseLines.filter({ area($0.intersection(c)) >= area($0) * 0.5 }).count < 2 else { continue }
            var r = c
            for (i, l) in lines.enumerated() where !used.contains(i) && !body.contains(l.r) && l.r.height <= bodyH * 2
                && c.insetBy(dx: -6, dy: -6).intersects(l.r) { r = r.union(l.r) }
            if let k = drawings.firstIndex(where: { $0.intersects(r) }) { drawings[k] = drawings[k].union(r) } else { drawings.append(r) }
        }
        // A little paper round each, short of any words not its own.
        let uncaptioned = drawings.map { r in
            var p = r.insetBy(dx: -4, dy: -4)
            for l in lines.map(\.r) where p.intersects(l) && !r.intersects(l) {
                if l.maxX <= r.minX { p = CGRect(x: l.maxX + 1, y: p.minY, width: p.maxX - l.maxX - 1, height: p.height) }
                else if l.minX >= r.maxX { p.size.width = l.minX - 1 - p.minX }
                else if l.maxY <= r.minY { p = CGRect(x: p.minX, y: l.maxY + 1, width: p.width, height: p.maxY - l.maxY - 1) }
                else if l.minY >= r.maxY { p.size.height = l.minY - 1 - p.minY }
            }
            return PDFFigure(area: onPage(p).intersection(box), captionArea: .null, caption: "")
        }
        return captioned + uncaptioned
    }

    /// Where the page's pictures are printed, in its own coordinates: the photos and screenshots set into it, which
    /// blur drawn much past that size, unlike its lines and words. Read from the page's drawing, where each picture
    /// fills the square from 0 to 1 as placed by then, inside the forms that hold it too.
    public static func pictures(on page: PDFPage) -> [CGRect] {
        guard let ref = page.pageRef else { return [] }
        let scan = PictureScan()
        let content = CGPDFContentStreamCreateWithPage(ref)
        scan.scan(content)
        CGPDFContentStreamRelease(content)
        return scan.found
    }

    private static func median(_ v: [CGFloat]) -> CGFloat { percentile(v, 0.5) }

    private static func percentile(_ v: [CGFloat], _ p: Double) -> CGFloat {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
    }
}

private extension Sequence<CGRect> {
    /// The smallest area holding them all: null when there are none.
    var united: CGRect { reduce(.null) { $0.union($1) } }
}

/// A walk through a page's drawing for its pictures (`PDFFigures.pictures`), following how each is placed.
private final class PictureScan {
    var ctm = CGAffineTransform.identity
    var saved: [CGAffineTransform] = []
    var found: [CGRect] = []
    var depth = 0
    let table = CGPDFOperatorTableCreate()!

    init() {
        CGPDFOperatorTableSetCallback(table, "q") { _, info in let s = PictureScan.of(info); s.saved.append(s.ctm) }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in let s = PictureScan.of(info); s.ctm = s.saved.popLast() ?? s.ctm }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            var m = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() { guard CGPDFScannerPopNumber(scanner, &m[i]) else { return } }
            let s = PictureScan.of(info)
            s.ctm = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]).concatenating(s.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            var name: UnsafePointer<CChar>?, stream: CGPDFStreamRef?, subtype: UnsafePointer<CChar>?
            let content = CGPDFScannerGetContentStream(scanner)
            guard CGPDFScannerPopName(scanner, &name), let name,
                  let object = CGPDFContentStreamGetResource(content, "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return }
            let s = PictureScan.of(info)
            switch String(cString: subtype) {
            case "Image": s.found.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(s.ctm))
            case "Form" where s.depth < 8:
                // A form draws its own content where it is placed, through its own matrix, with its own resources.
                var matrix = CGAffineTransform.identity, array: CGPDFArrayRef?, resources: CGPDFDictionaryRef?
                if CGPDFDictionaryGetArray(dict, "Matrix", &array), let array, CGPDFArrayGetCount(array) == 6 {
                    var m = [CGPDFReal](repeating: 0, count: 6)
                    for i in 0..<6 { _ = CGPDFArrayGetNumber(array, i, &m[i]) }
                    matrix = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5])
                }
                _ = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                let form = CGPDFContentStreamCreateWithStream(stream, resources ?? dict, content)
                let outer = s.ctm, depth = s.saved.count
                s.ctm = matrix.concatenating(s.ctm)
                s.depth += 1
                s.scan(form)
                s.depth -= 1
                s.ctm = outer
                s.saved.removeLast(max(0, s.saved.count - depth))
                CGPDFContentStreamRelease(form)
            default: break
            }
        }
    }

    deinit { CGPDFOperatorTableRelease(table) }

    static func of(_ info: UnsafeMutableRawPointer?) -> PictureScan { Unmanaged<PictureScan>.fromOpaque(info!).takeUnretainedValue() }

    func scan(_ content: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
    }
}
