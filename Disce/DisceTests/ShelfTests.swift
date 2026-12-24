import AppKit
import CoreText
import PDFKit
import Testing
@testable import BookKit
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

    /// A PDF that needs a password shows no text until it's opened, which once passed for scanned pages.
    @Test func aPDFWithAPasswordIsSaidToHaveOne() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 300, height: 400)
        let locked = [kCGPDFContextUserPassword: "pw", kCGPDFContextOwnerPassword: "pw"] as CFDictionary
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, locked)!
        let font = CTFontCreateWithName("Times-Roman" as CFString, 14, nil)
        let words = NSAttributedString(string: "Words a reader can select.", attributes: [.init(kCTFontAttributeName as String): font])
        ctx.beginPDFPage(nil)
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(),
                                             CGPath(rect: CGRect(x: 40, y: 200, width: 200, height: 100), transform: nil), nil), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let file = dir.appending(path: "locked.pdf")
        try (data as Data).write(to: file)
        let library = Library(root: dir.appending(path: "Library"))
        await #expect(throws: ImportError.password) { try await library.importFile(file) }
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

    /// Remove asks nothing, so Undo has to bring the book back whole: its file, cover and dates.
    /// It lasts until Disce quits.
    @Test func undoPutsARemovedBookBackUntilQuit() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 300, height: 400)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, nil)!
        let font = CTFontCreateWithName("Times-Roman" as CFString, 14, nil)
        let words = NSAttributedString(string: "Words a reader can select.", attributes: [.init(kCTFontAttributeName as String): font])
        ctx.beginPDFPage(nil)
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(words), CFRange(),
                                             CGPath(rect: CGRect(x: 40, y: 200, width: 200, height: 100), transform: nil), nil), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let file = dir.appending(path: "paper.pdf")
        try (data as Data).write(to: file)
        let library = Library(root: dir.appending(path: "Library"))
        let record = try await library.importFile(file)
        let cover = try #require(library.coverURL(record))

        library.remove(record.id)
        #expect(library.record(record.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: library.fileURL(record).path))
        library.restore()
        #expect(library.record(record.id) == record)
        #expect(FileManager.default.fileExists(atPath: library.fileURL(record).path))
        #expect(FileManager.default.fileExists(atPath: cover.path))
        #expect(Library(root: library.root).record(record.id) == record)

        // Removed, then added again from the same file: it comes back as it was, where he was reading, and once,
        // however Undo is pressed after.
        library.setPosition(record.id, Position(spine: 3, offset: 0), progress: 0.4)
        library.remove(record.id)
        let again = try await library.importFile(file)
        library.restore()
        #expect(library.books.filter { $0.id == record.id }.count == 1)
        #expect(again.position == Position(spine: 3, offset: 0) && again.progress == 0.4)

        // A name pasted with line breaks becomes one line, which the shelf and the title bar can show whole.
        library.rename(record.id, to: "On the Origin\nof  Species\n")
        #expect(library.record(record.id)?.title == "On the Origin of Species")
        library.rename(record.id, to: " \n ")
        #expect(library.record(record.id)?.title == "On the Origin of Species")

        // Removed, then Disce quits: the next launch can't bring it back, and leaves nothing of it behind.
        library.remove(record.id)
        let next = Library(root: library.root)
        next.restore()
        #expect(next.record(record.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: library.root.appending(path: "Removed").path))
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

/// How a bookmark reads in the list.
struct BookmarkTests {
    private func row(_ quote: String, chapter: String, prefix: String = "") -> String? {
        Bookmark(spine: 0, offset: 0, chapter: chapter, quote: quote, prefix: prefix).opening
    }

    @Test func `a page that opens on its chapter's heading is listed by the words after it`() {
        // The page sets the heading in its own case, over two lines.
        #expect(row("CHAPTER IV.\nNATURAL SELECTION.\n\nNatural Selection: its power", chapter: "Chapter IV. Natural Selection.")
                == "Natural Selection: its power\u{2026}")
        // Only the heading, or the start of a long one: nothing more to show.
        #expect(row("CHAPTER IV. NATURAL", chapter: "CHAPTER IV. NATURAL SELECTION.") == nil)
        // Words that only begin like the chapter's name are the page's own.
        #expect(row("Chapter four begins here", chapter: "Chapter IV. Natural Selection.") == "Chapter four begins here")
        #expect(row("When we look to the individuals", chapter: "CHAPTER I. VARIATION") == "When we look to the individuals")
        // The second half of a word hyphenated across the turn still goes.
        #expect(row("tion of species. Then", chapter: "Intro", prefix: "varia") == "of species. Then")
    }
}
