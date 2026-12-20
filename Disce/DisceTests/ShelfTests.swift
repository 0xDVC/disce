import AppKit
import CoreText
import PDFKit
import Testing
@testable import Disce

/// What the library makes of a file it's given.
struct ImportTests {
    /// Three files that can't be read, added together: each is named with its own reason.
    @Test func everyFileThatFailsIsNamed() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = ["notes.txt", "fake.epub", "broken.pdf"].map { dir.appending(path: $0) }
        try Data("not a book".utf8).write(to: files[0])
        try Data("not a book".utf8).write(to: files[1])
        try Data("%PDF-1.5\n1 0 obj".utf8).write(to: files[2])
        let library = Library(root: dir.appending(path: "Library"))
        library.add(files)
        while library.importing > 0 { try await Task.sleep(for: .milliseconds(20)) }
        let said = try #require(library.error)
        for f in files { #expect(said.contains(f.lastPathComponent)) }
    }

    /// A PDF whose crop box leaves out a black band at the sheet's left, as arXiv's side stamp or printers' marks are
    /// left out. Its cover is the page the reader sees, so it has none of the band.
    @Test func aPDFCoverIsThePageInsideItsCropBox() async throws {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 400, height: 600)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        ctx.beginPDFPage(nil)
        ctx.setFillColor(.black)
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 600))
        let font = CTFontCreateWithName("Times-Roman" as CFString, 14, nil)
        let words = NSAttributedString(string: "Words a reader can select.", attributes: [.init(kCTFontAttributeName as String): font])
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(),
                                             CGPath(rect: CGRect(x: 150, y: 300, width: 200, height: 100), transform: nil), nil), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = try #require(PDFDocument(data: data as Data))
        doc.page(at: 0)?.setBounds(CGRect(x: 100, y: 0, width: 300, height: 600), for: .cropBox)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "cropped.pdf")
        try #require(doc.dataRepresentation()).write(to: file)

        let library = Library(root: dir.appending(path: "Library"))
        let record = try await library.importFile(file)
        let cover = try #require(library.coverURL(record).flatMap { NSBitmapImageRep(data: try Data(contentsOf: $0)) })
        // The cover's left edge, halfway down: white page, not the band outside the crop box.
        let edge = try #require(cover.colorAt(x: 2, y: cover.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
        #expect(edge.brightnessComponent > 0.9)
    }
}

/// Which book faces him after the turning shelf changes. Ids are last read first.
struct ShelfTests {
    @Test func theFrontBookKeepsItsPlaceWhenAnotherLeaves() {
        // "c" was at the front, third on the shelf; "a" finishing moves it to second.
        #expect(OrbitShelf.rest("c", at: 2, in: ["b", "c", "d"]) == 1)
        #expect(OrbitShelf.rest("b", at: 1, in: ["a", "b", "c"]) == 1)
    }

    @Test func theNextBookClosesUpWhenTheFrontOneLeaves() {
        #expect(OrbitShelf.rest("c", at: 2, in: ["a", "b", "d"]) == 2)
        // The last book leaving: the one before it comes round.
        #expect(OrbitShelf.rest("d", at: 3, in: ["a", "b", "c"]) == 2)
    }

    @Test func aBookJustOpenedComesToTheFront() {
        #expect(OrbitShelf.opened(["a", "b", "c", "d"], ["c", "a", "b", "d"]))
        #expect(OrbitShelf.opened(["a", "b", "c", "d"], ["e", "a", "b", "c", "d"]))
        // The first book finishing isn't an opening, nor is another one leaving.
        #expect(!OrbitShelf.opened(["a", "b", "c", "d"], ["b", "c", "d"]))
        #expect(!OrbitShelf.opened(["a", "b", "c", "d"], ["a", "b", "d"]))
    }
}
