import CoreText
import PDFKit
import Testing
@testable import BookKit
@testable import Disce

/// A 400 by 600 point PDF page drawn by `draw`, which is handed the page and a way to set words in a box.
/// Positions are in points from the page's bottom, as a PDF counts them.
private func pdfPage(_ draw: (CGContext, (String, CGFloat, CGRect) -> Void) -> Void) -> PDFPage {
    let data = NSMutableData()
    var media = CGRect(x: 0, y: 0, width: 400, height: 600)
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
    ctx.beginPDFPage(nil)
    draw(ctx) { s, size, r in
        let font = CTFontCreateWithName("Times-Roman" as CFString, size, nil)
        let words = NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): font])
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(), CGPath(rect: r, transform: nil), nil), ctx)
    }
    ctx.endPDFPage()
    ctx.closePDF()
    return PDFDocument(data: data as Data)!.page(at: 0)!
}

/// A 400 by 600 point PDF page whose drawing is `content`, written out by hand so it can place things in steps, as
/// books' PDFs do and Core Graphics doesn't: with a one-pixel photo named /P, and a form /F that draws it at [5 5].
private func handwrittenPage(_ content: String) -> PDFPage {
    func stream(_ dict: String, _ body: String) -> String { "<< \(dict) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream" }
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 600] /Resources << /XObject << /P 5 0 R /F 6 0 R >> >> /Contents 4 0 R >>",
        stream("", content),
        stream("/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8", "0"),
        stream("/Type /XObject /Subtype /Form /BBox [0 0 1 1] /Matrix [1 0 0 1 5 5] /Resources << /XObject << /P 5 0 R >> >>", "/P Do"),
    ]
    var pdf = "%PDF-1.4\n", offsets: [Int] = []
    for (i, o) in objects.enumerated() {
        offsets.append(pdf.utf8.count)
        pdf += "\(i + 1) 0 obj\n\(o)\nendobj\n"
    }
    let xref = pdf.utf8.count
    pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010ld 00000 n \n", $0) }.joined()
    pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return PDFDocument(data: Data(pdf.utf8))!.page(at: 0)!
}

private let prose = String(repeating: "The stock rises while the inflow is larger than the outflow and falls when it is smaller. ", count: 5)

/// A stock and its flows, drawn as a box with a line through it and labelled "Stock".
private func stockAndFlows(_ ctx: CGContext, _ text: (String, CGFloat, CGRect) -> Void) {
    ctx.setStrokeColor(.black)
    ctx.stroke(CGRect(x: 120, y: 300, width: 160, height: 110), width: 1.5)
    ctx.strokeLineSegments(between: [CGPoint(x: 60, y: 355), CGPoint(x: 120, y: 355), CGPoint(x: 280, y: 355), CGPoint(x: 340, y: 355)])
    text("Stock", 9, CGRect(x: 185, y: 345, width: 60, height: 14))
}

struct PDFFiguresTests {
    @Test func `a figure is what is drawn beside its caption, short of the running text`() throws {
        // A paragraph ending just above the drawing, its caption, and a paragraph that refers to it.
        let page = pdfPage { ctx, text in
            text(prose, 11, CGRect(x: 40, y: 395, width: 320, height: 110))
            stockAndFlows(ctx, text)
            text("Figure 2.1 A stock with an inflow and an outflow.", 9, CGRect(x: 40, y: 270, width: 320, height: 14))
            text("Figure 2.1 shows a bathtub. " + prose, 11, CGRect(x: 40, y: 60, width: 320, height: 190))
        }
        let figures = PDFFigures.find(on: page)
        try #require(figures.count == 1)
        let paragraph = page.selection(for: CGRect(x: 0, y: 380, width: 400, height: 220))!.bounds(for: page)
        let f = figures[0]
        #expect(f.caption.hasPrefix("Figure 2.1 A stock"))
        #expect(f.area.contains(CGRect(x: 60, y: 300, width: 280, height: 110)))
        #expect(f.area.maxY <= paragraph.minY)
        #expect(f.area.minY > f.captionArea.maxY - 1)
    }

    @Test func `a drawing without a caption is a figure, a box round a paragraph or a table is not`() throws {
        let page = pdfPage { ctx, text in
            text(prose, 11, CGRect(x: 40, y: 430, width: 320, height: 110))
            stockAndFlows(ctx, text)
            text("Its flows.", 9, CGRect(x: 300, y: 362, width: 60, height: 14))
            ctx.stroke(CGRect(x: 30, y: 140, width: 340, height: 120), width: 1)
            text(prose, 11, CGRect(x: 40, y: 145, width: 320, height: 110))
            // A table's grid under a caption whose number the book's font left out of the text.
            text("Table . Logical operations for A and B.", 9, CGRect(x: 100, y: 115, width: 260, height: 14))
            for i in 0...4 { ctx.strokeLineSegments(between: [CGPoint(x: 100, y: 50 + i * 15), CGPoint(x: 300, y: 50 + i * 15)]) }
            for i in 0...5 { ctx.strokeLineSegments(between: [CGPoint(x: 100 + i * 40, y: 50), CGPoint(x: 100 + i * 40, y: 110)]) }
        }
        let figures = PDFFigures.find(on: page)
        try #require(figures.count == 1)
        let f = figures[0]
        #expect(f.caption.isEmpty && f.captionArea.isNull)
        #expect(f.area.contains(CGRect(x: 60, y: 300, width: 280, height: 110)))
        // The label beside the drawing is part of it.
        let label = page.selection(for: CGRect(x: 300, y: 362, width: 60, height: 14))!.bounds(for: page)
        #expect(f.area.contains(label))
    }

    @Test func `a photo set into the page is found where it is printed, inside a form too, and a drawing is not`() throws {
        let page = handwrittenPage("""
            10 10 m 100 100 l S
            q 2 0 0 1 200 450 cm q 40 0 0 60 10 20 cm /P Do Q Q
            q 1 0 0 1 100 100 cm 30 0 0 30 0 0 cm /F Do Q
            """)
        let pictures = PDFFigures.pictures(on: page)
        try #require(pictures.count == 2)
        func near(_ a: CGRect, _ b: CGRect) -> Bool { [a.minX - b.minX, a.minY - b.minY, a.width - b.width, a.height - b.height].allSatisfy { abs($0) < 0.5 } }
        #expect(near(pictures[0], CGRect(x: 220, y: 470, width: 80, height: 60)))
        #expect(near(pictures[1], CGRect(x: 250, y: 250, width: 30, height: 30)))
    }
}

/// What a PDF selection reads as: code keeps its lines and the indents its place on the page shows; prose is one run.
struct PDFTextTests {
    /// Lines set at `x` (points from the left) in `font`, one under another from the page's top.
    private func page(_ font: String, _ lines: [(x: CGFloat, text: String)]) -> PDFPage {
        page(lines.map { (font, $0.x, $0.text) })
    }

    /// The documents of the pages made here, kept open as a reader's is: a page holds its document only weakly.
    nonisolated(unsafe) private static var open: [PDFDocument] = []

    /// Lines each in its own font, one under another, 14 points apart from 550 up the page.
    private func page(_ lines: [(font: String, x: CGFloat, text: String)]) -> PDFPage {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 400, height: 600)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        ctx.beginPDFPage(nil)
        for (i, l) in lines.enumerated() {
            let f = CTFontCreateWithName(l.font as CFString, 10, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: l.text, attributes: [.init(kCTFontAttributeName as String): f]))
            ctx.textPosition = CGPoint(x: l.x, y: 550 - CGFloat(i) * 14)
            CTLineDraw(line, ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = PDFDocument(data: data as Data)!
        Self.open.append(doc)
        return doc.page(at: 0)!
    }

    @Test func `code from a PDF keeps its lines and indents`() throws {
        // Courier at 10 points is 6 points a character, so 24 points in is four spaces.
        let p = page("Courier", [(50, "def area(r):"), (74, "if r < 0:"), (98, "return 0"), (74, "return 3.14 * r ** 2")])
        let sel = try #require(p.selection(for: p.bounds(for: .cropBox)))
        #expect(pdfText(sel) == "def area(r):\n    if r < 0:\n        return 0\n    return 3.14 * r ** 2")
    }

    @Test func `raised and lowered type in a PDF is written out, small capitals left alone`() throws {
        // As LaTeX sets them: the exponent and the subscript in 7-point type off the line, and small capitals in
        // 7-point type on it.
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 400, height: 600)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        ctx.beginPDFPage(nil)
        var x: CGFloat = 50
        for (text, size, lift) in [("with eps = 10", 10.0, 0.0), ("\u{2212}5", 7, 3.6), (" and \u{03B2}", 10, 0), ("1", 7, -1.5),
                                   (" in L", 10, 0), ("LAMA", 7, 0), (" 2.", 10, 0)] as [(String, CGFloat, CGFloat)] {
            let f = CTFontCreateWithName("Times-Roman" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): f]))
            ctx.textPosition = CGPoint(x: x, y: 550 + lift)
            CTLineDraw(line, ctx)
            x += CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = PDFDocument(data: data as Data)!
        Self.open.append(doc)
        let p = doc.page(at: 0)!
        let sel = try #require(p.selection(for: p.bounds(for: .cropBox)))
        #expect(pdfText(sel) == "with eps = 10^{\u{2212}5} and \u{03B2}_1 in LLAMA 2.")
        // Saved with its marks, the words are still found on the page, which hasn't got them.
        #expect(relocate(pdfText(sel), prefix: nil, suffix: nil, near: 0, in: p.string ?? "") != nil)
    }

    @Test func `prose from a PDF stays one run, its hyphens mended`() throws {
        let p = page("Times-Roman", [(50, "The cache holds recently used lines of mem-"), (50, "ory near the processor.")])
        let sel = try #require(p.selection(for: p.bounds(for: .cropBox)))
        #expect(pdfText(sel) == "The cache holds recently used lines of memory near the processor.")
    }

    @Test func `words over a PDF's page break leave out the page numbers, not a number in the words`() throws {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 400, height: 600)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        // Page 1 numbered at its foot, page 2 at its head; the year stands on a line of its own in the words.
        let pages: [[(CGFloat, CGFloat, String)]] = [
            [(50, 550, "The census counted heads in"), (50, 536, "1841"), (50, 522, "and again ten years on."), (195, 40, "1")],
            [(195, 570, "2"), (50, 550, "Each count was taken in a night."), (50, 536, "Clerks tallied the forms.")]]
        for lines in pages {
            ctx.beginPDFPage(nil)
            for (x, y, text) in lines {
                let f = CTFontCreateWithName("Times-Roman" as CFString, 10, nil)
                ctx.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): f])), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let doc = try #require(PDFDocument(data: data as Data))
        Self.open.append(doc)
        let a = try #require(doc.page(at: 0)), b = try #require(doc.page(at: 1))
        let from = (try #require(a.string as NSString?)).range(of: "counted").location
        let to = NSMaxRange((try #require(b.string as NSString?)).range(of: "night")) - 1
        let sel = try #require(doc.selection(from: a, atCharacterIndex: from, to: b, atCharacterIndex: to))
        #expect(pdfText(sel) == "counted heads in 1841 and again ten years on. Each count was taken in a night")
        #expect(pdfLines(sel).count == 4)
    }

    @Test func `a PDF's contents leave out a blank entry and read a broken title as one line`() throws {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 400, height: 600)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        for _ in 0..<3 { ctx.beginPDFPage(nil); ctx.endPDFPage() }
        ctx.closePDF()
        let doc = try #require(PDFDocument(data: data as Data))
        Self.open.append(doc)
        func item(_ label: String, _ page: Int?, in parent: PDFOutline) -> PDFOutline {
            let o = PDFOutline()
            o.label = label
            if let page { o.destination = PDFDestination(page: doc.page(at: page)!, at: .zero) }
            parent.insertChild(o, at: parent.numberOfChildren)
            return o
        }
        let root = PDFOutline()
        _ = item("Preface", 0, in: root)
        _ = item("   ", 1, in: root)
        // A heading with no page of its own still holds its sections, which keep their place in the list.
        let part = item("Part Two", nil, in: root)
        _ = item("The Long\nRoad  Home", 2, in: part)
        doc.outlineRoot = root
        let rows = pdfContents(doc, labels: ["i", "1", "2"])
        #expect(rows.map(\.title) == ["Preface", "The Long Road Home"])
        #expect(rows.map(\.depth) == [0, 0])
        #expect(rows.map(\.page) == ["i", "2"])
        #expect(rows.map(\.id) == [0, 1])
    }

    @Test func `a right click in a PDF's code takes the listing and no prose round it`() throws {
        let p = page([("Times-Roman", 50, "For example, here is a function that counts down:"),
                      ("Courier", 50, "def countdown(n):"), ("Courier", 74, "if n <= 0:"), ("Courier", 98, "print('Blastoff!')"),
                      ("Times-Roman", 50, "If n is zero or negative, it prints the word Blastoff.")])
        // The listing's second line, 550 - 2 * 14 up the page, clicked past its words.
        let listing = try #require(codeListing(on: p, at: CGPoint(x: 150, y: 525)))
        #expect(pdfText(listing) == "def countdown(n):\n    if n <= 0:\n        print('Blastoff!')")
        #expect(codeListing(on: p, at: CGPoint(x: 80, y: 553)) == nil)
    }

    @Test func `shift and an arrow grow a PDF selection by a word or a line, and stop at the book's last line`() throws {
        let p = page("Times-Roman", [(50, "The cache holds recently used lines"), (50, "of memory near the processor.")])
        let doc = try #require(p.document), text = try #require(p.string as NSString?)
        func select(_ words: String) throws -> PDFSelection {
            let r = text.range(of: words)
            return try #require(doc.selection(from: p, atCharacterIndex: r.location, to: p, atCharacterIndex: NSMaxRange(r) - 1))
        }
        func grown(_ words: String, _ key: UInt16) throws -> String? {
            try pdfGrown(select(words), by: key)?.words.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // A step of one character would land on the space after "cache", which whole words drop again.
        #expect(try grown("The cache", 124) == "The cache holds")
        #expect(try grown("The cache holds", 123) == "The cache")
        // Just below a line PDFKit finds no character and says NSNotFound, which once overflowed and crashed.
        #expect(try grown("The cache", 125)?.hasPrefix("The cache holds recently used lines\nof m") == true)
        let up = try #require(try grown("The cache holds recently used lines\nof memory", 126))
        #expect(up.hasPrefix("The cache") && !up.contains("\n"))
        #expect(try grown("the processor", 125) == nil)
    }

    @Test func `shift and down go through short lines, over gaps and on to the next page, and shift and up come back`() throws {
        let p = page("Times-Roman", [(50, "A queue in front of a model hides its real"), (50, "cost."), (50, ""), (50, ""), (50, ""), (50, ""),
                                     (50, "Agents make many calls in turn, each of them")])
        let doc = try #require(p.document)
        doc.insert(page("Times-Roman", [(50, "a small delay that the reader feels"), (50, "in the end.")]), at: 1)
        let text = try #require(p.string as NSString?), r = text.range(of: "front of a model")
        var sel = try #require(doc.selection(from: p, atCharacterIndex: r.location, to: p, atCharacterIndex: NSMaxRange(r) - 1))
        var x: CGFloat?
        func press(_ key: UInt16) throws -> String {
            let g = try #require(pdfGrown(sel, by: key, x: x))
            (sel, x) = g
            return try #require(sel.string?.split(whereSeparator: \.isNewline).last.map(String.init))
        }
        // A short line gives its last letter, and the long one after it the place the first line's words ended.
        #expect(try press(125) == "cost.")
        let third = try press(125)
        #expect(third.hasPrefix("Agents make many calls") && !third.hasSuffix("them"))
        let over = try press(125)
        #expect(sel.pages.count == 2 && over.hasPrefix("a small delay that"))
        #expect(try press(125) == "in the end.")
        #expect(pdfGrown(sel, by: 125, x: x) == nil)
        #expect(try press(126) == over)
        #expect(try press(126) == third)
        #expect(try press(126) == "cost.")
        // From a line's end, back a word.
        #expect(try press(123).hasSuffix("its real"))
    }

    @Test func `a highlight's lines meet halfway and keep off the words above and below`() {
        // PDFKit's boxes: 16 points tall, 11 apart, so each reaches 5 points into the next. Then a line at the top
        // of the next column, and one on the next page.
        let line = { (y: CGFloat) in CGRect(x: 100, y: y, width: 200, height: 16) }
        let bands = pdfBands([("a", line(300)), ("a", line(289)), ("a", line(278)),
                              ("a", CGRect(x: 320, y: 700, width: 200, height: 16)), ("b", line(700))]
            .map { ($0.0, $0.1, $0.1.insetBy(dx: 0, dy: 4)) })
        // One after another with no gap or overlap, each as tall as the lines are apart, the first and last trimmed
        // at their outer edge as much as where they meet the next.
        #expect(bands[0].box == CGRect(x: 100, y: 302.5, width: 200, height: 11))
        #expect(bands[1].box == CGRect(x: 100, y: 291.5, width: 200, height: 11))
        #expect(bands[2].box == CGRect(x: 100, y: 280.5, width: 200, height: 11))
        // Lines beside nothing are left as PDFKit drew them.
        #expect(bands[3].box == CGRect(x: 320, y: 700, width: 200, height: 16))
        #expect(bands[4].box == line(700))
    }

    @Test func `an equation PDFKit gives in pieces is covered as one, clear of the lines round it`() {
        // Equation 1 of "Attention Is All You Need" as PDFKit gives it, boxes and ink: the line with the fraction's
        // top, its bottom, and the rest of the line; then the sentence under it.
        let box = { (x: CGFloat, to: CGFloat, y: CGFloat, top: CGFloat) in CGRect(x: x, y: y, width: to - x, height: top - y) }
        let bands = pdfBands([("a", box(220, 377.4, 309.3, 326.4), box(220, 377, 310, 325)),
                              ("a", box(358.1, 375.8, 300.9, 319), box(358, 375, 302, 313)),
                              ("a", box(380.1, 504.7, 309.1, 318.1), box(380, 504, 309, 318)),
                              ("a", box(107.7, 489, 282.8, 291.7), box(108, 489, 283, 291))])
        #expect(bands.map(\.box) == [box(220, 504.7, 300.9, 326.4), box(107.7, 489, 282.8, 291.7)])
        // A line with a root in it is taller than the line above, and it's the root's line that gives way.
        let root = pdfBands([("a", box(30, 299, 406.8, 416.4), box(30, 299, 407, 416)),
                             ("a", box(30, 299, 392, 411.9), box(30, 299, 393, 404))])
        #expect(root.map(\.box) == [box(30, 299, 406.8, 416.4), box(30, 299, 392, 406.8)])
    }

    @Test func `formulas a browser draws after a page's prose are read where they're printed`() throws {
        // A web page Chrome printed, with its header and footer. PDFKit puts a page drawn here in order by itself.
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Fixtures/chrome-formulas.pdf")
        let doc = try #require(PDFDocument(url: file)), page = try #require(doc.page(at: 0))
        Self.open.append(doc)
        #expect(page.string?.hasPrefix("We want the weights that make the loss") == true)
        let words = { (page: PDFPage, from: String, to: String) throws -> PDFSelection in
            let text = try #require(page.string as NSString?)
            let a = text.range(of: from).location
            return try #require(page.selection(for: NSRange(location: a, length: NSMaxRange(text.range(of: to)) - a)))
        }
        #expect(try pdfText(words(page, "We want", "is small,")) == "We want the weights w_t that make the loss as small as it goes, "
            + "so each step moves them down the slope by a set rate: w_{t+1} = w_t \u{2212} r The rate r is small,")
        // One at the words' own edge isn't in them, and a paragraph's short last line isn't one.
        #expect(try pdfText(words(page, "that make", "a set rate:"))
            == "that make the loss as small as it goes, so each step moves them down the slope by a set rate:")
        #expect(pdfStrays(page).map(\.text) == ["w_t", "w_{t+1} = w_t \u{2212} r", "r"])
        // Practice, Show Me and search read the same words, and the formulas aren't left at the page's end as well.
        let read = try pdfProse(#require(pdfPassages(doc, title: "Slope").first).text)
        #expect(read.contains("the weights w_t that make") && read.contains("set rate: w_{t+1} = w_t \u{2212} r The rate r is small"))
        #expect(read.contains("other side. 12/24/26"))
    }

    @Test func `a quote with a formula in it is found, and leads back to its words on the page`() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Fixtures/chrome-formulas.pdf")
        let doc = try #require(PDFDocument(url: file)), page = try #require(doc.page(at: 0)), read = PDFReading(page)
        Self.open.append(doc)
        let passage = try #require(pdfPassages(doc, title: "Slope").first)
        // Mostly formula, copied as it stands and in the ways a model writes it.
        for q in ["w_{t+1} = w_t \u{2212} r", "w_t+1 = w_t - r", "w\u{209C}\u{208A}\u{2081} = w\u{209C} \u{2212} r", "the weights w_t that make"] {
            #expect(Grounding.quoted(q, in: passage.text), "\(q)")
        }
        #expect(!Grounding.quoted("w_{t+1} = w_t + r", in: passage.text))
        #expect(!Grounding.quoted("w_t", in: passage.text))
        // Words after two formulas are where the page has them, though the page's own text counts from other letters.
        for q in ["step over the lowest point", "rate r is small"] {
            let r = try #require(Grounding.locate(q, in: passage.text))
            let on = read.selection(for: NSRange(location: passage.start + r.location, length: r.length))
            let words = pdfText(try #require(on))
            #expect(words == q)
        }
        // A quote that's all formula leads to the formula, between the paragraphs.
        let r = try #require(Grounding.locate("w_{t+1} = w_t \u{2212} r", in: read.text))
        let box = try #require(read.selection(for: r)).bounds(for: page)
        #expect(box.minY > 660 && box.maxY < 700)
    }
}
