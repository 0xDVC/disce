import CoreText
import PDFKit
import Testing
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
}
