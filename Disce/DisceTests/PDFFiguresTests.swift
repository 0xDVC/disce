import CoreText
import PDFKit
import Testing
@testable import Disce

/// One page laid out as a book's: a paragraph ending just above a labelled drawing, its caption, and a paragraph
/// that refers to it.
/// Positions are in points from the page's bottom, as a PDF counts them.
private func bookPage() -> PDFPage {
    let data = NSMutableData()
    var media = CGRect(x: 0, y: 0, width: 400, height: 600)
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
    ctx.beginPDFPage(nil)
    func text(_ s: String, size: CGFloat, in r: CGRect) {
        let font = CTFontCreateWithName("Times-Roman" as CFString, size, nil)
        let words = NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): font])
        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(), CGPath(rect: r, transform: nil), nil)
        CTFrameDraw(frame, ctx)
    }
    let prose = String(repeating: "The stock rises while the inflow is larger than the outflow and falls when it is smaller. ", count: 5)
    text(prose, size: 11, in: CGRect(x: 40, y: 395, width: 320, height: 110))
    ctx.setStrokeColor(.black)
    ctx.stroke(CGRect(x: 120, y: 300, width: 160, height: 110), width: 1.5)
    ctx.strokeLineSegments(between: [CGPoint(x: 60, y: 355), CGPoint(x: 120, y: 355), CGPoint(x: 280, y: 355), CGPoint(x: 340, y: 355)])
    text("Stock", size: 9, in: CGRect(x: 185, y: 345, width: 60, height: 14))
    text("Figure 2.1 A stock with an inflow and an outflow.", size: 9, in: CGRect(x: 40, y: 270, width: 320, height: 14))
    text("Figure 2.1 shows a bathtub. " + prose, size: 11, in: CGRect(x: 40, y: 60, width: 320, height: 190))
    ctx.endPDFPage()
    ctx.closePDF()
    return PDFDocument(data: data as Data)!.page(at: 0)!
}

struct PDFFiguresTests {
    @Test func `a figure is what is drawn beside its caption, short of the running text`() throws {
        let page = bookPage()
        let figures = PDFFigures.find(on: page)
        try #require(figures.count == 1)
        let paragraph = page.selection(for: CGRect(x: 0, y: 380, width: 400, height: 220))!.bounds(for: page)
        let f = figures[0]
        #expect(f.caption.hasPrefix("Figure 2.1 A stock"))
        #expect(f.area.contains(CGRect(x: 60, y: 300, width: 280, height: 110)))
        #expect(f.area.maxY <= paragraph.minY)
        #expect(f.area.minY > f.captionArea.maxY - 1)
    }
}
