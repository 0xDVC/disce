import CoreImage
import PDFKit
import Synchronization

/// A PDF page drawn in the reader's theme. A PDF can't be restyled, so each piece of page PDFKit draws is drawn
/// as printed into a picture at the screen's own resolution, tinted (`Theme.pdfFilters`), and put in its place:
/// sharp at any size, in every layout, and in the pictures a page turn slides.
nonisolated final class ThemedPage: PDFPage {
    private static let images = CIContext()

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let clip = context.boundingBoxOfClipPath
        let area = (clip.isNull || clip.isInfinite || clip.width > 1e6 ? bounds(for: box) : clip).integral
        let look = (document as? ThemedDocument)?.look
        let tinted = look.map { drawTinted(box, $0.theme.pdfFilters(dark: $0.dark), area: area, to: context) } ?? false
        if !tinted { super.draw(with: box, to: context) }
        // The highlights go on last, in their own colours: on a tinted page, as they lie over the EPUB page's dark
        // paper. PDFKit doesn't show them itself (see `MarkAnnotation`).
        let dark = tinted && (look?.dark == true || look?.theme == .night)
        // PDFKit draws a page from its box's corner, but a highlight's bounds are in the page's own space: a book
        // whose pages start at (28, 28) had every highlight painted that far up and right of its words, where a
        // click couldn't find it.
        let corner = bounds(for: box).origin
        context.saveGState()
        context.translateBy(x: -corner.x, y: -corner.y)
        for case let a as MarkAnnotation in annotations where a.bounds.intersects(area.offsetBy(dx: corner.x, dy: corner.y)) {
            a.paint(in: context, dark: dark)
        }
        context.restoreGState()
    }

    /// The page as printed, tinted in the theme's colours; false, having drawn nothing, when the theme has no tint or
    /// the picture would be too big to make.
    private func drawTinted(_ box: PDFDisplayBox, _ filters: [CIFilter], area: CGRect, to context: CGContext) -> Bool {
        guard !filters.isEmpty else { return false }
        let t = context.userSpaceToDeviceSpaceTransform
        let scale = max(hypot(t.a, t.b), hypot(t.c, t.d), 1)
        let w = Int((area.width * scale).rounded(.up)), h = Int((area.height * scale).rounded(.up))
        guard w > 0, h > 0, w * h < 80_000_000,
              let bmp = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        bmp.setFillColor(.white)
        bmp.fill(CGRect(x: 0, y: 0, width: w, height: h))
        bmp.scaleBy(x: scale, y: scale)
        bmp.translateBy(x: -area.minX, y: -area.minY)
        super.draw(with: box, to: bmp)
        guard let drawn = bmp.makeImage() else { return true }
        var image = CIImage(cgImage: drawn)
        for f in filters { f.setValue(image, forKey: kCIInputImageKey); image = f.outputImage ?? image }
        guard let out = Self.images.createCGImage(image, from: CGRect(x: 0, y: 0, width: w, height: h)) else { return true }
        context.draw(out, in: CGRect(x: area.minX, y: area.minY, width: CGFloat(w) / scale, height: CGFloat(h) / scale))
        return true
    }
}

/// A highlight Disce drew on a PDF page, there to be found under a click. The page paints it (`ThemedPage`): PDFKit's
/// view lays a highlight on itself, a square multiplied over the words even on a dark page, without asking this
/// class, so it isn't shown.
nonisolated final class MarkAnnotation: PDFAnnotation {
    /// A line of a highlight, a note's marker beside it, the frame round a figure highlighted itself, or the dot of a
    /// passage asked about.
    enum Shape { case line, marker, frame, asked }
    private(set) var shape = Shape.line
    /// A marker still growing into place, drawn over the page meanwhile (`ReaderModel.bringInNoteMark`).
    var waits = false

    convenience init(_ bounds: CGRect, color: NSColor, shape: Shape = .line) {
        self.init(bounds: bounds, forType: .highlight, withProperties: nil)
        self.color = color
        self.shape = shape
        shouldDisplay = false
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {}

    /// One line of a highlight, as on a book's page: a band rounded at its ends, multiplied onto a light page as
    /// PDFKit lays a highlight on, and screened onto a dark one, which multiplying can't lighten. A marker is a disc in
    /// its meaning's colour with a note in it, as Books marks a highlight that has one.
    func paint(in ctx: CGContext, dark: Bool) {
        if waits { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(color.cgColor)
        if shape == .asked {
            ctx.fillEllipse(in: bounds)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.15))
            ctx.setLineWidth(0.4)
            ctx.strokeEllipse(in: bounds.insetBy(dx: 0.2, dy: 0.2))
            return
        }
        if shape == .marker {
            ctx.fillEllipse(in: bounds)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.15))
            ctx.setLineWidth(0.4)
            ctx.strokeEllipse(in: bounds.insetBy(dx: 0.2, dy: 0.2))
            let s = bounds.width * 0.32
            ctx.setFillColor(.white)
            ctx.addPath(CGPath(roundedRect: CGRect(x: bounds.midX - s / 2, y: bounds.midY - s / 2, width: s, height: s),
                               cornerWidth: s * 0.3, cornerHeight: s * 0.3, transform: nil))
            ctx.fillPath()
            return
        }
        ctx.setBlendMode(dark ? .screen : .multiply)
        if shape == .frame {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(3)
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.strokePath()
            return
        }
        let r = min(2, bounds.height / 4)
        ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
    }
}

/// A PDF the reader opens. Its pages are `ThemedPage`s, drawn in the colours of the window showing it, since each
/// window can have its own theme. Being its own delegate, it makes its pages itself.
nonisolated final class ThemedDocument: PDFDocument, PDFDocumentDelegate {
    typealias Look = (theme: ReaderSettings.Theme, dark: Bool)

    /// PDFKit draws pages on its own threads while the window changes the colours.
    private let held = Mutex<Look>((.paper, false))
    var look: Look {
        get { held.withLock { $0 } }
        set { held.withLock { $0 = newValue } }
    }

    func classForPage() -> AnyClass { ThemedPage.self }
}
