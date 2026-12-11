import CoreGraphics
import PDFKit

/// A figure on a PDF page: the area it covers and its caption's, in the page's own coordinates, and the caption as
/// the PDF has it.
nonisolated struct PDFFigure: Equatable {
    let area: CGRect
    let captionArea: CGRect
    let caption: String
}

/// Finds a page's figures from their captions, as PDFFigures 2.0 does (Clark and Divvala, 2016). A PDF draws a
/// figure as lines, shapes and words like any others, so nothing marks one; its caption does. So: the captions
/// first, by how they start ("Figure 1.2", "Fig. 3"); then the page's running text, told from the short, scattered
/// words inside figures by its full lines in paragraphs; then, beside each caption, whatever is drawn between it and
/// the running text. What is drawn is read off the page rendered as a picture, as PDFigCapX does, so lines, shapes
/// and embedded pictures count alike and no drawing commands need reading. Tables are words, readable where they
/// are, so their captions only mark where a figure can't reach.
nonisolated enum PDFFigures {
    /// The start of a caption, and the figure's name in it: "Figure 1.2", "Fig. 3a", "Table 4", not "Figure 1.19(b)".
    static let caption = /^(Figure|FIGURE|Fig\.?|FIG\.?|Exhibit|EXHIBIT|Chart|Table|TABLE)\s*([A-Z]?\d+(?:[.\-–]\d+)*[a-z]?)(?=[\s:|—–♦•)-]|\.(?!\d)|$)/

    /// A line of the page's text, in points from the crop box's top-left corner.
    private struct Line {
        var text: String
        var r: CGRect
    }

    static func find(on page: PDFPage) -> [PDFFigure] {
        let box = page.bounds(for: .cropBox)
        guard page.rotation == 0, box.width > 72, box.height > 72, box.width * box.height < 4_000_000,
              let text = page.string, text.range(of: #"(?i)\bfig"#, options: .regularExpression) != nil,
              let ref = page.pageRef, let all = page.selection(for: box) else { return [] }
        func down(_ r: CGRect) -> CGRect { CGRect(x: r.minX - box.minX, y: box.maxY - r.maxY, width: r.width, height: r.height) }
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
        guard captions.contains(where: \.figure) else { return [] }
        let captionAreas = captions.map { $0.lines.map(\.r).reduce(CGRect.null) { $0.union($1) } }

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
        // What is drawn: a pixel a point, inked where it differs from the paper.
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
        var ink = pixels.map { abs(Int($0) - paper) > 28 }
        // What is drawn other than words: lines, shapes, pictures.
        var shapes = ink
        for l in lines {
            let e = l.r.insetBy(dx: -1.5, dy: -1.5)
            for y in max(0, Int(e.minY))..<min(h, Int(e.maxY.rounded(.up))) {
                for x in max(0, Int(e.minX))..<min(w, Int(e.maxX.rounded(.up))) { shapes[y * w + x] = false }
            }
        }
        /// Whether lines stand on bare paper, with nothing drawn close around them but their words: text, not the
        /// labels of a figure or the words on a screenshot.
        func bare(_ b: [Line]) -> Bool {
            let words = b.map { $0.r.insetBy(dx: -1.5, dy: -1.5) }
            let e = words.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -6, dy: -4)
            var n = 0
            for y in max(0, Int(e.minY))..<min(h, Int(e.maxY.rounded(.up))) {
                for x in max(0, Int(e.minX))..<min(w, Int(e.maxX.rounded(.up))) where ink[y * w + x] {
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
        let textAreas = prose.map { $0.map(\.r).reduce(CGRect.null) { $0.union($1) } }

        // Taken out of what is drawn: the running text and the captions.
        for r in body + captionAreas {
            let e = r.insetBy(dx: -1.5, dy: -1.5)
            for y in max(0, Int(e.minY))..<min(h, Int(e.maxY.rounded(.up))) {
                for x in max(0, Int(e.minX))..<min(w, Int(e.maxX.rounded(.up))) { ink[y * w + x] = false }
            }
        }

        var found: [(figure: PDFFigure, gap: CGFloat)] = []
        for (c, cap) in zip(captionAreas, captions) where cap.figure {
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
            for up in [true, false] {
                guard let (rows, gap) = walk(up: up), rows.count >= 18 else { continue }
                var minX = x1, maxX = x0
                for y in rows { for x in x0..<x1 where ink[y * w + x] { minX = min(minX, x); maxX = max(maxX, x) } }
                guard maxX - minX >= 30 else { continue }
                func onPage(_ r: CGRect) -> CGRect { CGRect(x: box.minX + r.minX, y: box.maxY - r.maxY, width: r.width, height: r.height) }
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
        return found.filter { f in
            !found.contains { o in
                o.figure != f.figure && o.gap < f.gap
                    && o.figure.area.intersection(f.figure.area).width * o.figure.area.intersection(f.figure.area).height
                        > min(o.figure.area.width * o.figure.area.height, f.figure.area.width * f.figure.area.height) * 0.5
            }
        }.map(\.figure)
    }

    private static func median(_ v: [CGFloat]) -> CGFloat { percentile(v, 0.5) }

    private static func percentile(_ v: [CGFloat], _ p: Double) -> CGFloat {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
    }
}
