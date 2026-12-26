import Compression
import Foundation
import PDFKit
import SwiftUI
import Testing
import WebKit
@testable import BookKit
@testable import Disce

/// Builds an uncompressed ZIP (method 0), which is all an EPUB needs for a test.
private func zip(_ files: [(String, String)]) -> Data {
    var out = Data(), central = Data()
    func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
    func u32(_ v: Int) -> [UInt8] { u16(v & 0xFFFF) + u16(v >> 16) }
    for (name, text) in files {
        let body = Data(text.utf8), n = Data(name.utf8), offset = out.count
        out += u32(0x0403_4B50) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0) + u32(0) + u32(body.count) + u32(body.count) + u16(n.count) + u16(0)
        out += n + body
        central += u32(0x0201_4B50) + u16(20) + u16(20) + u16(0) + u16(0) + u16(0) + u16(0) + u32(0) + u32(body.count) + u32(body.count)
        central += u16(n.count) + u16(0) + u16(0) + u16(0) + u16(0) + u32(0) + u32(offset)
        central += n
    }
    let start = out.count
    out += central
    out += u32(0x0605_4B50) + u16(0) + u16(0) + u16(files.count) + u16(files.count) + u32(central.count) + u32(start) + u16(0)
    return out
}

private let container = """
<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
"""
private let opf = """
<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>Systems</dc:title><dc:creator>D. Meadows</dc:creator></metadata>
<manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="intro" href="xhtml/intro.xhtml" media-type="application/xhtml+xml"/>
<item id="c1" href="xhtml/chapter1.xhtml" media-type="application/xhtml+xml"/>
<item id="c2" href="xhtml/chapter2.xhtml" media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="intro"/><itemref idref="c1"/><itemref idref="c2"/></spine></package>
"""
private let nav = """
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
<nav epub:type="toc"><ol><li><a href="xhtml/intro.xhtml">Introduction</a></li>
<li><a href="xhtml/part1.xhtml">Part One: Structure</a><ol>
<li><a href="xhtml/chapter1.xhtml">One: The Basics</a></li>
<li><a href="xhtml/chapter2.xhtml">Two: A Zoo</a><ol><li><a href="xhtml/chapter2.xhtml#s1">Stocks</a></li></ol></li>
</ol></li></ol></nav>
<nav epub:type="page-list"><ol><li><a href="xhtml/intro.xhtml#pg_1">1</a></li>
<li><a href="xhtml/chapter1.xhtml#pg_11">11</a></li><li><a href="xhtml/chapter1.xhtml#pg_24">24</a></li></ol></nav></body></html>
"""
private let chapter1 = """
<html xmlns="http://www.w3.org/1999/xhtml"><body>
<p class="CN"><span id="pg_11"/>ONE</p><p class="CT">The Basics</p>
<p class="H1">More Than the Sum of Its Parts</p><p class="TX">Text &mdash; more.</p><p class="Box"><samp class="Bold_B">The whole is more</samp><samp>. It adapts.</samp></p>
<span id="pg_24"/><p class="H1"><samp>One-Stock Systems</samp></p><p class="TX">A stock.</p>
<p class="B-head">Inflows</p><p class="TX">In.</p></body></html>
"""
private func book(_ extra: [(String, String)] = [], package: String = opf) -> Data {
    zip([("mimetype", "application/epub+zip"), ("META-INF/container.xml", container), ("OEBPS/package.opf", package),
         ("OEBPS/nav.xhtml", nav), ("OEBPS/xhtml/intro.xhtml", "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><span id=\"pg_1\"/><p>Hi</p></body></html>"),
         ("OEBPS/xhtml/chapter1.xhtml", chapter1),
         ("OEBPS/xhtml/chapter2.xhtml", "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h2 id=\"s1\">Stocks</h2></body></html>")] + extra)
}

@MainActor
struct BookEndTests {
    /// The end of a book he hasn't read is only the end: it is finished when he says so.
    @Test func theEndOfABookSkimmedToDoesntFinishIt() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(root: dir)
        let file = dir.appending(path: "skimmed.epub")
        // Words of its own, so no other test's reading is counted as this book's.
        try book([("OEBPS/skimmed.txt", dir.lastPathComponent)]).write(to: file)
        let record = try await library.importFile(file)
        library.setPosition(record.id, Position(spine: 2, offset: 0), progress: 1)
        #expect(library.record(record.id)?.finished == nil)

        let model = try ReaderModel(record: record, library: library)
        defer { model.close() }
        model.reachedEnd()
        for _ in 0..<100 where model.endAt == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.endAt != nil && !model.finished)
        model.markFinished()
        #expect(library.record(record.id)?.finished != nil)
    }
}

/// Runs `body` on a book whose first page is `page`, open in a window, once Disce's own script has laid it out.
@MainActor
func openedBook(_ page: String, size: CGSize = CGSize(width: 700, height: 500), _ body: (ReaderModel) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let library = Library(root: dir)
    let record = BookRecord(id: "hostile", title: "Hostile", author: "", kind: .epub, file: "hostile.epub", added: .now)
    try book([("OEBPS/xhtml/intro.xhtml", page), ("OEBPS/xhtml/dot.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"9\" height=\"9\"/>")])
        .write(to: library.fileURL(record))
    let model = try ReaderModel(record: record, library: library)
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: BookWebView(model: model))
    window.orderFrontRegardless()
    defer { model.close(); window.close() }
    for _ in 0..<100 where model.pageEnd == 0 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(model.pageEnd > 0)
    try await body(model)
}

/// A book is a file from anywhere, so nothing in it runs or reaches the network.
@MainActor
struct BookScriptTests {
    private func opened(_ page: String, _ body: (ReaderModel) async throws -> Void) async throws {
        try await openedBook(page, body)
    }

    @Test func aBooksOwnScriptsNeverRun() async throws {
        try await opened("""
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>ran nothing</title></head>
            <body><p id="p" onclick="document.title = 'ran a handler'">Words of the book.</p>
            <script>document.title = 'ran a script'</script></body></html>
            """) { model in
            let title = try await model.web?.evaluateJavaScript("document.getElementById('p').click(); document.title") as? String
            #expect(title == "ran nothing")
        }
    }

    /// Hears of each address the page is refused, from WebKit itself: offline, a load that was let out fails as well.
    private final class Refusals: NSObject, WKNavigationDelegate {
        var paths: Set<String> = []
        @objc(_webView:contentRuleListWithIdentifier:performedAction:forURL:)
        func refused(_ web: WKWebView, _ list: String, _ action: NSObject, _ url: URL) {
            if url.host() == "disce.invalid", action.value(forKey: "blockedLoad") as? Bool == true { paths.insert(url.lastPathComponent) }
        }
    }

    /// A picture kept on a server would tell it when the page is read. The book's own pictures still show.
    @Test func aBooksPageNeverReachesTheNetwork() async throws {
        try await opened("""
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Words</title></head>
            <body><p>Words of the book.</p><img id="own" src="dot.svg"/></body></html>
            """) { model in
            let web = try #require(model.web), refusals = Refusals()
            web.navigationDelegate = refusals
            _ = try await web.evaluateJavaScript("""
                const add = (tag, at, rel) => {
                    const el = document.createElement(tag); if (rel) el.rel = rel;
                    el[at] = 'https://disce.invalid/' + (rel || tag); (rel ? document.head : document.body).append(el);
                };
                add('img', 'src'); add('iframe', 'src'); add('link', 'href', 'stylesheet');
                setTimeout(() => location = 'https://disce.invalid/redirect', 200); 1
                """)
            for _ in 0..<40 where refusals.paths.count < 4 { try await Task.sleep(for: .milliseconds(50)) }
            #expect(refusals.paths == ["img", "iframe", "stylesheet", "redirect"])
            #expect(try await web.evaluateJavaScript("document.getElementById('own').naturalWidth") as? Int == 9)
        }
    }
}

struct EPUBTests {
    /// A deflated file, and how long it says it is once inflated: its true length unless `claims` says otherwise.
    private func deflated(_ body: [UInt8], claims: Int? = nil) -> Data {
        var packed = [UInt8](repeating: 0, count: body.count + 1_000)
        packed.removeLast(packed.count - compression_encode_buffer(&packed, packed.count, body, body.count, nil, COMPRESSION_ZLIB))
        func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func u32(_ v: Int) -> [UInt8] { u16(v & 0xFFFF) + u16(v >> 16) }
        let sizes = u32(0) + u32(packed.count) + u32(claims ?? body.count) + u16(1) + u16(0)
        let local = u32(0x0403_4B50) + u16(20) + u16(0) + u16(8) + u32(0) + sizes + [UInt8(ascii: "a")] + packed
        let central = u32(0x0201_4B50) + u16(20) + u16(20) + u16(0) + u16(8) + u32(0) + sizes
            + u16(0) + u16(0) + u16(0) + u32(0) + u32(0) + [UInt8(ascii: "a")]
        let end = u32(0x0605_4B50) + u32(0) + u16(1) + u16(1) + u32(central.count) + u32(local.count) + u16(0)
        return Data(local + central + end)
    }

    @Test func `a file that claims more than its bytes could hold is refused before memory is set aside for it`() throws {
        // Zeros pack about as tightly as anything can, and still open.
        let zeros = [UInt8](repeating: 0, count: 8_000_000)
        #expect(try ZipArchive(data: deflated(zeros)).data("a") == Data(zeros))
        let words = Array("Words of the book.".utf8)
        #expect(throws: ZipArchive.Failure.corrupt("size of a")) { try ZipArchive(data: deflated(words, claims: 0xFFFF_FFF0)).data("a") }
    }

    @Test func `reads metadata and reading order`() throws {
        let b = try EPUBBook(data: book())
        #expect(b.title == "Systems")
        #expect(b.author == "D. Meadows")
        #expect(b.spine == ["OEBPS/xhtml/intro.xhtml", "OEBPS/xhtml/chapter1.xhtml", "OEBPS/xhtml/chapter2.xhtml"])
    }

    @Test func `a Project Gutenberg book's story ends before the license it adds as its last file`() throws {
        #expect(try EPUBBook(data: book()).storyEnd == 2)
        let gutenberg = opf.replacingOccurrences(of: "id=\"c2\"", with: "id=\"pg-footer\"")
            .replacingOccurrences(of: "idref=\"c2\"", with: "idref=\"pg-footer\"")
        let b = try EPUBBook(data: book(package: gutenberg))
        #expect(b.spine.count == 3 && b.storyEnd == 1)
    }

    @Test func `contents come from the nav, with sections found under a chapter that lists none`() throws {
        let b = try EPUBBook(data: book())
        let rows = b.contents.map { "\($0.depth) \($0.number ?? "-") \($0.title) p\($0.page ?? "?")" }
        // The part's file is not in the spine, so it is dropped; chapter 1 gains its H1 and B-head sections,
        // each with the print page it starts on (a hyphen in the title must not lose it); chapter 2 keeps the section the nav lists, with no duplicates.
        #expect(rows == [
            "0 - Introduction p1",
            "1 1 The Basics p11",
            "2 - More Than the Sum of Its Parts p11",
            "2 - One-Stock Systems p24",
            "3 - Inflows p24",
            "1 2 A Zoo p24",
            "2 - Stocks p24",
        ])
        #expect(b.contents[1].hasChildren && b.contents[2].detected && !b.contents[6].detected)
    }

    @Test func `sections line up under their chapter's title`() throws {
        let b = try EPUBBook(data: book())
        let x = ReaderModel.indents(b.contents)
        #expect(x[0] == 0)   // Introduction
        #expect(x[1] == 0)   // 1 The Basics, flush inside an unnumbered part
        #expect(x[2] == 22)  // its sections start where its title starts
        #expect(x[4] == 36)  // a sub-section steps in again
    }

    @Test func `boxed principles become ideas at the offset the page counts, under their section and page`() throws {
        let b = try EPUBBook(data: book())
        let boxes = b.boxes()
        #expect(boxes.map { "\($0.spine) \($0.section) p\($0.page ?? "?") [\($0.lead ?? "-")] \($0.text)" } == [
            "1 More Than the Sum of Its Parts p11 [The whole is more] The whole is more. It adapts.",
        ])
        let text = b.plainText(1).text
        #expect(text.substring(from: boxes[0].offset).hasPrefix("The whole is more. It adapts."))
    }

    @Test func `store-locked books are refused, font obfuscation is not`() throws {
        #expect(throws: EPUBBook.Failure.locked) { try EPUBBook(data: book([("META-INF/rights.xml", "<rights/>")])) }
        let enc = { (alg: String) in """
            <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
            <enc:EncryptedData><enc:EncryptionMethod Algorithm="\(alg)"/></enc:EncryptedData></encryption>
            """ }
        #expect(throws: EPUBBook.Failure.locked) {
            try EPUBBook(data: book([("META-INF/encryption.xml", enc("http://www.w3.org/2001/04/xmlenc#aes128-cbc"))]))
        }
        _ = try EPUBBook(data: book([("META-INF/encryption.xml", enc("http://www.idpf.org/2008/embedding"))]))
    }

    @Test func `search finds every form of a word, with its chapter, page and place in the file`() async throws {
        let b = try EPUBBook(data: book())
        let r = await SearchIndex(b.passages()).search("stocks")
        // "stocks" finds "Stock" and "stock"; the second hit in chapter 1 is the second "stock" in its file,
        // which is how the page script finds it. Chapter 2 has no page marker, so page 24 carries over.
        #expect(r.hits.map { "\($0.chapter) \($0.match)#\($0.occurrence) p\($0.page ?? "?")" }.sorted() == [
            "A Zoo Stocks#0 p24", "The Basics Stock#0 p24", "The Basics stock#1 p24",
        ])
        #expect(b.pageJump("24") == PageJump(label: "24", spine: 1, target: .id("pg_24")))
        #expect(b.pageJump("99") == nil)
    }

    @Test func `chapters about the words come first, and typos and half-typed words still find them`() async {
        let filler = Array(repeating: "Rivers run to the sea and the sea is never full.", count: 6).joined(separator: " ")
        let p = { (key: Int, start: Int, text: String) in
            Passage(spine: key, start: start, text: text, chapter: "C\(key)", chapterKey: key, page: nil)
        }
        let index = SearchIndex([
            p(0, 0, filler + " Once, a feedback loop."),
            p(1, 0, "A feedback loop is a closed chain."),
            p(1, 40, "Balancing feedback loops seek goals."),
            p(1, 80, "Leverage points are places to intervene."),
            p(3, 0, "TCP opens with a three-way handshake."),
            Passage(spine: 2, start: 0, text: "Feedback loop, 3, 9. Feedback loops, 12.", chapter: "Index", chapterKey: 2, page: nil),
        ])
        // The book's index is densest with the words but still comes last.
        let loops = await index.search("feedback loops")
        #expect(loops.hits.map(\.chapter) == ["C1", "C1", "C0", "Index"])
        #expect(loops.hits.map(\.match) == ["feedback loop", "feedback loops", "feedback loop", "Feedback loop"])
        #expect(loops.hits[0].snippet == [.init(text: "A ", bold: false), .init(text: "feedback", bold: true),
                                          .init(text: " ", bold: false), .init(text: "loop", bold: true),
                                          .init(text: " is a closed chain.", bold: false)])
        #expect(loops.correction == nil)

        #expect(await index.search("lever").hits.map(\.match) == ["Leverage"])
        #expect(await index.search("three way handshake").hits.map(\.match) == ["three-way handshake"])
        let typo = await index.search("feedbak ")
        #expect(typo.correction == "feedback" && typo.hits.count == 4)
        #expect(await index.search("zebra ").hits.isEmpty)

        // A whole word typed is that word, in any form, not the start of others: "going" stems to "go", and searched as
        // "go…" it found "good" and "gopher". Half typed, "goo" still finds "good".
        let go = SearchIndex([p(0, 0, "We are going home."), p(1, 0, "A good gopher digs."), p(2, 0, "Go now.")])
        #expect(await go.search("going").hits.map(\.match).sorted() == ["Go", "going"])
        #expect(await go.search("goo").hits.map(\.match) == ["good"])
        // On its way to "going", "goi" finds it, though the index keeps only its stem, "go".
        #expect(await go.search("goi").hits.map(\.match).sorted() == ["Go", "going"])
    }

    @Test func `Ask reads earlier chapters he has read, and only points to a later one that shares the question`() async {
        // Each passage padded past a stray running head's length with words no question here uses.
        let pad = " Rivers run to the sea, and the sea is never full."
        let p = { (key: Int, text: String) in Passage(spine: key, start: 0, text: text + pad, chapter: "C\(key)", chapterKey: key, page: nil) }
        let index = SearchIndex([
            p(0, "A cache keeps recent data close to the processor."),
            Passage(spine: 1, start: 0, text: "Cache, 3, 9. Memory, 12." + pad, chapter: "Index", chapterKey: 1, page: nil),
            p(2, "The memory hierarchy runs from registers through the cache to main memory."),
            p(3, "His passage: virtual memory gives each program its own pages."),
            p(4, "Cache. Cache. Cache."),
            p(5, "Cache misses and virtual memory meet in the TLB."),
        ])
        let r = await index.related(to: "Why does the cache matter for memory?", from: Position(spine: 3, offset: 0),
                                    to: Position(spine: 3, offset: 0), chapterKey: 3, most: 5_000)
        // Before his passage and not the book's index; in reading order.
        #expect(r.earlier.map(\.chapter) == ["C0", "C2"])
        #expect(r.ahead?.chapter == "C5")
        // A later chapter that shares only "cache", however often, isn't worth sending him to.
        let one = await SearchIndex([p(0, "Memory and the cache."), p(1, "His passage."), p(2, "Cache. Cache. Cache.")])
            .related(to: "Why does the cache matter for memory?", from: Position(spine: 1, offset: 0),
                     to: Position(spine: 1, offset: 0), chapterKey: 1, most: 5_000)
        #expect(one.ahead == nil)

        // A PDF page is cut to about a page around the question's word, and still says where it is in the page.
        let filler = String(repeating: "Words that say nothing in particular. ", count: 80)
        let page = Passage(spine: 9, start: 100, text: filler + "The TLB caches address translations. " + filler,
                           chapter: "C9", chapterKey: 9, page: "40")
        let cut = SearchIndex.excerpt(page, around: ["tlb"])
        #expect(cut.text.count <= SearchIndex.excerptLength && cut.text.contains("The TLB caches"))
        #expect((page.text as NSString).substring(with: NSRange(location: cut.start - 100, length: (cut.text as NSString).length)) == cut.text)
    }

    @Test func `a saved index opens again without rebuilding`() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "book.sqlite")
        let b = try EPUBBook(data: book())
        _ = SearchIndex(at: url) { b.passages() }
        // Opened again with nothing to build from, it can only find words if it read the saved index.
        let reopened = SearchIndex(at: url) { [] }
        #expect(await reopened.search("stocks").hits.map(\.match).sorted() == ["Stock", "Stocks", "stock"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["book.sqlite"])
    }

    @Test func `a book searched while its import is still indexing it finds its words`() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "book.sqlite")
        let passages = try EPUBBook(data: book()).passages()
        // The import starts first and finishes last: the book's window builds and opens its own index in between.
        var window: SearchIndex?
        SearchIndex.save(to: url) {
            window = SearchIndex(at: url) { passages }
            return passages
        }
        #expect(await window?.search("stocks").hits.map(\.match).sorted() == ["Stock", "Stocks", "stock"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["book.sqlite"])
    }

    @Test func `printed page numbers come from running heads, not section numbers or front matter`() {
        // 28 pages come before printed page 1. Section numbers (3.5), figure numbers and the cover must not outvote that.
        let edges: [Int: String] = [
            0: "COMPUTER NETWORKING\nEighth Edition",
            5: "Preface\nxii",
            100: "73 CHAPTER 1 • COMPUTER NETWORKS\nFigure 1.12 shows",
            276: "3.5 • CONNECTION-ORIENTED TRANSPORT: TCP 249\nthe client sends 3",
            277: "250 CHAPTER 3 • TRANSPORT LAYER\nin Section 3.4",
            422: "5.3 • INTRA-AS ROUTING 395\nof 12",
        ]
        #expect(printedPageOffset(edges) == 28)
        #expect(printedPageOffset([0: "Cover", 1: "12 Title\nx"]) == nil)
    }

    @Test func `chapters that share one file each hold their own passages, and a section inside a chapter stays in it`() async throws {
        // As Project Gutenberg builds a book: every chapter in one file, the contents pointing at their places in it.
        let opf = """
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Candle</dc:title></metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="all" href="all.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="all"/></spine></package>
            """
        let nav = """
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>
            <li><a href="all.xhtml#pre">Preface</a></li>
            <li><a href="all.xhtml#l1">Lecture I</a><ol><li><a href="all.xhtml#flame">The Flame</a></li></ol></li>
            <li><a href="all.xhtml#l2">Lecture II</a></li></ol></nav></body></html>
            """
        let all = """
            <html xmlns="http://www.w3.org/1999/xhtml"><body><p>Title page.</p><h2 id="pre">Preface</h2><p>Why these lectures.</p>
            <h2 id="l1">Lecture I</h2><p>A candle burns.</p><h3 id="flame">The Flame</h3><p>Its brightness.</p>
            <h2 id="l2">Lecture II</h2><p>Water from the flame.</p></body></html>
            """
        let b = try EPUBBook(data: zip([("mimetype", "application/epub+zip"), ("META-INF/container.xml", container),
                                        ("OEBPS/package.opf", opf), ("OEBPS/nav.xhtml", nav), ("OEBPS/all.xhtml", all)]))
        let chapter = Dictionary(b.passages().map { (squash($0.text), $0.chapter) }, uniquingKeysWith: { a, _ in a })
        #expect(chapter["Title page."] == "Preface")
        #expect(chapter["Why these lectures."] == "Preface")
        #expect(chapter["A candle burns."] == "Lecture I")
        #expect(chapter["Its brightness."] == "Lecture I")
        #expect(chapter["Water from the flame."] == "Lecture II")
        // The book's usual shape is untouched: Stocks is a section of chapter two's file, so it stays in A Zoo.
        #expect(try EPUBBook(data: book()).passages().first { squash($0.text) == "Stocks" }?.chapter == "A Zoo")

        // A practice card from a highlight names the same chapter, not the file's last one.
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "candle.epub")
        try zip([("mimetype", "application/epub+zip"), ("META-INF/container.xml", container), ("OEBPS/package.opf", opf),
                 ("OEBPS/nav.xhtml", nav), ("OEBPS/all.xhtml", all)]).write(to: file)
        let start = b.plainText(0).text.range(of: "A candle burns.").location
        let h = Highlight(spine: 0, start: start, end: start + 15, text: "A candle burns.", meaning: .key,
                          created: .distantPast)
        try JSONEncoder().encode([h]).write(to: dir.appending(path: "c.json"))
        let r = BookRecord(id: "c", title: "Candle", author: "", kind: .epub, file: "candle.epub", added: .now)
        let card = Practice.cards([(r, file)], marks: dir, concepts: dir).first { $0.id == h.id.uuidString }
        #expect(card?.context == "Lecture I")
        // And the end of Practice lists it under that chapter's row, not the file's last chapter's.
        let library = Library(root: dir)
        try zip([("mimetype", "application/epub+zip"), ("META-INF/container.xml", container), ("OEBPS/package.opf", opf),
                 ("OEBPS/nav.xhtml", nav), ("OEBPS/all.xhtml", all)]).write(to: library.fileURL(r))
        let title = try await MainActor.run { try ReaderModel(record: r, library: library).chapterTitle(at: Position(spine: 0, offset: start)) }
        #expect(title == "Lecture I")

        // Its sidebar row keeps to its paragraph: the words before the first sentence are the chapter's heading,
        // which has no full stop to stop at.
        let text = b.plainText(0).text as String
        var candle = Highlight(spine: 0, start: start + 2, end: start + 8, text: "candle", meaning: .key, created: .distantPast)
        candle.prefix = String(text.utf16.prefix(start + 2))
        candle.suffix = String(text.utf16.dropFirst(start + 8))
        let paragraph = try await MainActor.run { try ReaderModel(record: r, library: library).paragraph(of: candle) }
        #expect(paragraph?.before == 2)
        let (lead, trail) = MarkRow.sentence(around: candle, paragraph: paragraph)
        #expect(lead == "A ")
        #expect(trail == " burns.")
        #expect(MarkRow.sentence(around: candle).lead.contains("Lecture"))
    }

    @Test func `a proceedings paper takes the page numbers printed on it, even when its PDF labels every page empty`() {
        // Firecracker's PDF: a cover, then pages printed 419 onwards, and an empty string for every page's label.
        let pages = ["Cover"] + (419...422).map { "Firecracker\nThe text of the page.\nUSENIX Association \($0)" }
        func stream(_ body: String) -> String { "<< /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream" }
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R /PageLabels << /Nums [0 << >>] >> >>",
            "<< /Type /Pages /Kids [\(pages.indices.map { "\(4 + 2 * $0) 0 R" }.joined(separator: " "))] /Count \(pages.count) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Times-Roman >>",
        ]
        for (i, page) in pages.enumerated() {
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 600] /Resources << /Font << /F1 3 0 R >> >> /Contents \(5 + 2 * i) 0 R >>")
            objects.append(stream(page.split(separator: "\n").enumerated().map { k, line in "BT /F1 10 Tf 40 \(560 - k * 240) Td (\(line)) Tj ET" }.joined(separator: "\n")))
        }
        var pdf = "%PDF-1.4\n", offsets: [Int] = []
        for (i, o) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(i + 1) 0 obj\n\(o)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010ld 00000 n \n", $0) }.joined()
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        let doc = PDFDocument(data: Data(pdf.utf8))!
        #expect(doc.page(at: 1)?.label == "")
        #expect(Array(printedPageLabels(doc)[1...]) == ["419", "420", "421", "422"])
    }

    @Test func `a note marker opens its note, and an ordinary link does not`() throws {
        let notes = """
            <html xmlns="http://www.w3.org/1999/xhtml"><body><p class="ENH">Chapter One</p>
            <p class="NTX"> <a href="chapter1.xhtml#c1_2" id="c1-2">2</a>. Albert Einstein, \u{201C}On Method.\u{201D}</p>
            <p id="plain">A paragraph that links nowhere.</p></body></html>
            """
        let b = try EPUBBook(data: book([("OEBPS/xhtml/notes.xhtml", notes)]))
        let ch1 = "OEBPS/xhtml/chapter1.xhtml", path = "OEBPS/xhtml/notes.xhtml"
        // The id is on the back link inside the paragraph; the note is the paragraph, without its own number.
        let n = try #require(b.footnote(path, "c1-2", from: ch1, marker: "2"))
        #expect(n.text == "Albert Einstein, \u{201C}On Method.\u{201D}" && n.id == "c1-2")
        // A paragraph that doesn't link back, or links back to another chapter, is not this link's note.
        #expect(b.footnote(path, "plain", from: ch1, marker: "1") == nil)
        #expect(b.footnote(path, "c1-2", from: "OEBPS/xhtml/intro.xhtml", marker: "2") == nil)
        // A note marked as one needs no back link.
        let aside = "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><body>" +
            "<aside epub:type=\"footnote\" id=\"fn3\"><p>3 See the appendix.</p></aside></body></html>"
        let c = try EPUBBook(data: book([("OEBPS/xhtml/notes.xhtml", aside)]))
        #expect(c.footnote(path, "fn3", from: ch1, marker: "3")?.text == "See the appendix.")
    }

    @Test func `reading time counts movement in front, not time away`() {
        var clock = ReadingClock()
        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(clock.tick(t0) == nil)
        #expect(clock.tick(t0 + 60) == nil)
        // Four minutes without a page moving: the reader was away. The spell ends with only the minute before it.
        #expect(clock.tick(t0 + 300) == ReadingClock.Spell(start: t0, seconds: 60))
        #expect(clock.tick(t0 + 330) == nil)
        // The window goes to the back 170 s after the last page turn; that page was still being read.
        #expect(clock.stop(t0 + 500) == ReadingClock.Spell(start: t0 + 300, seconds: 200))
        #expect(clock.stop(t0 + 600) == nil)
        // Activity arrives stamped with when it happened, which can be older than the last tick: it adds nothing.
        #expect(clock.tick(t0 + 700) == nil)
        #expect(clock.tick(t0 + 690) == nil)
        #expect(clock.stop(t0 + 760) == ReadingClock.Spell(start: t0 + 700, seconds: 60))
    }

    @Test func `the event log keeps each book's events in order, and sums reading time`() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "events-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let day = Date(timeIntervalSince1970: 1_000_000)
        do {
            let log = EventLog(at: url)
            log.add(.read, book: "a", at: Position(spine: 2, offset: 10), seconds: 90, time: day - 3600)
            log.add(.read, book: "a", at: Position(spine: 2, offset: 900), seconds: 120, time: day + 60)
            log.add(.read, book: "b", at: nil, seconds: 45, time: day + 120)
            log.add(.highlighted, book: "a", at: Position(spine: 2, offset: 950), ref: "H1", data: ["meaning": "key"], time: day + 200)
        }
        let log = EventLog(at: url)  // reopened from disk
        #expect(log.events(book: "a").map(\.kind) == ["read", "read", "highlighted"])
        #expect(log.events(book: "a").last?.data == #"{"meaning":"key"}"#)
        #expect(log.readingByDay(since: day).values.reduce(0, +) == 165)
    }

    @Test func `a chapter's connecting case is read back from its check as it was saved, and a check without one gives none`() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "events-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        func card(_ id: String, _ name: String?) -> Card {
            Card(id: id, book: "a", source: name == nil ? .box : .concept, context: "The Basics", cue: "\u{201C}Loops add up.\u{201D}",
                 prompt: "", answer: "words", lead: nil, note: nil, spine: 0, offset: 0, concept: name)
        }
        // An idea without a name, such as a boxed principle, goes by what its card shows.
        let pair = Connection(ideas: [card("concept:0:900", "Balancing loop"), card("box:0:1300", nil)], question: "Why does the count settle?")
        let missed = Verdict(showed: .missing, quote: "a balancing loop", missing: "the second loop")
        let log = EventLog(at: url)
        log.add(.recalled, book: "a", at: nil, data: ["title": "Stocks", "text": "no case"])
        log.add(.recalled, book: "a", at: nil, data: ["title": "The Basics", "connect": Connected(
            connection: pair, answer: "Foxes pull it back.", graded: .model(missed, model: "m", retention: "zdr")).logged])
        log.add(.recalled, book: "a", at: nil, data: ["title": "Feedback", "connect": Connected(
            connection: pair, answer: "Both loops.", graded: .selfRate("offline")).logged])
        let cases = log.connectingCases(book: "a")
        try #require(cases.map(\.title) == ["The Basics", "Feedback"])
        #expect(cases[0].names == ["Balancing loop", "\u{201C}Loops add up.\u{201D}"] && cases[0].question == "Why does the count settle?")
        #expect(cases[0].answer == "Foxes pull it back." && cases[0].label == .missing && cases[0].missing == "the second loop")
        // An answer the grader couldn't read has no label, so it isn't counted either way.
        #expect(cases[1].label == nil)
        #expect(log.connectingCases(book: "b").isEmpty)
    }

    @Test func `saved words are found again by their context, across line breaks and hyphens`() {
        // The words appear twice; the saved context names the second copy, which is also hyphenated over a line break.
        let page = "The future is inherently uncertain. Later: the future is inherently uncer-\ntain, again."
        let r = relocate("inherently uncertain", prefix: "Later: the future is ", suffix: ", again.", near: 0, in: page)
        #expect(r.map { (page as NSString).substring(with: $0) } == "inherently uncer-\ntain")
        #expect(r?.location == (page as NSString).range(of: "inherently uncer-").location)
        // Without context, the copy nearest the old offset wins.
        #expect(relocate("inherently uncertain", prefix: nil, suffix: nil, near: 5, in: page)?.location == 14)
        #expect(relocate("certainly not here", prefix: nil, suffix: nil, near: 0, in: page) == nil)
    }

    @Test func `a PDF section starts at its heading, not at its page's running head, however the PDF breaks its letters`() {
        // Inference Engineering's page 39 as PDFKit reads it: the running head names 1.4.2 with a page number, the end
        // of 1.4.1 fills the top, and 1.4.2's heading comes halfway down.
        let page = "1.4.2 End-to-End Metrics 37\nThe naive approach is to simply look at an average.\n"
            + "focuses on reducing P90/P99 latencies.\n1.4.2 End-to-End Metrics\nThe other important distinction"
        let heading = (page as NSString).range(of: "1.4.2 End-to-End Metrics\nThe other").location
        #expect(headingOffset(["1.4.2 End-to-End Metrics", "End-to-End Metrics"], in: page) == heading)
        // A title the PDF set with a broken ligature and a line-end hyphen, wrapped over two lines.
        let broken = "1.3.2 Fi ne-Tuning for Domain-\nSpecifi c Quality\nIf you can fi ne-tune a small model"
        #expect(headingOffset(["Fine-Tuning for Domain- Specific Quality"], in: broken) == 0)
        #expect(headingOffset(["1.3.2 Fine-Tuning for Domain- Specific Quality"], in: broken) == 0)
        // Llama 2's page 5: its outline says "Pretraining Data" and the page "2.1 Pretraining Data". Unfound, every
        // section starting there began at the page's top, and all but the last were left with no text.
        let llama = "Figure 4: Training of Llama 2-Chat.\n2 Pretraining\nTo create the new family\n2.1 Pretraining Data\n"
            + "Our training corpus\n2.2 TrainingDetails\nWe adopt most of"
        for (title, line) in [("Pretraining", "2 Pretraining\n"), ("Pretraining Data", "2.1 Pretraining Data"), ("Training Details", "2.2 Training")] {
            #expect(headingOffset([title], in: llama) == (llama as NSString).range(of: line).location)
        }
        // A page number before the section's own is a running head, not the heading.
        #expect(headingOffset(["End-to-End Metrics"], in: "38 1.4.2 End-to-End Metrics\nThe naive approach") == nil)
        #expect(headingOffset(["Distillation"], in: broken) == nil)
        // The model copies the sentence whole; the page has it as the PDF set it.
        let r = Grounding.locate("If you can fine-tune a small model", in: broken)
        #expect(r.map { (broken as NSString).substring(with: $0) } == "If you can fi ne-tune a small model")
    }

    @Test(arguments: [("One: The Basics", "1", "The Basics"), ("Chapter 12. Delays", "12", "Delays"),
                      ("Part One: Structure", nil, "Part One: Structure"), ("Preface", nil, "Preface"),
                      ("1.1 What Is the Internet?", nil, "1.1 What Is the Internet?"),
                      ("1 Building Abstractions with Procedures", "1", "Building Abstractions with Procedures"),
                      ("Chapter 3 Delays", "3", "Delays"), ("2001 A Space Odyssey", nil, "2001 A Space Odyssey"),
                      ("3 ways to start", nil, "3 ways to start"),
                      ("He rode a black horse. CHAPTER III.", nil, "CHAPTER III."),
                      ("\u{201C}Protested he must be entirely mistaken.\u{201D} CHAPTER XXIII.", nil, "CHAPTER XXIII."),
                      ("Mr. Bingley's Chapter", nil, "Mr. Bingley's Chapter")])
    func `chapter numbers split from titles`(label: String, number: String?, title: String) {
        let (n, t) = EPUBBook.splitNumber(label)
        #expect(n == number && t == title)
    }

    /// A drawing opened large, or shown to Ask, looks as it does on the page: styled by the book's own files, which
    /// macOS's drawing of an SVG ignores. Here the book's style hides a square over the left half.
    @Test @MainActor func `a drawing is drawn with the book's styles`() async throws {
        let svg = """
            <?xml version="1.0"?><?xml-stylesheet href="a.css" type="text/css"?>
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><rect class="draft" width="100" height="100"/><rect x="100" width="100" height="100"/></svg>
            """
        let b = try EPUBBook(data: book([("OEBPS/fig/a b.svg", svg), ("OEBPS/fig/a.css", ".draft{display:none}")]))
        let image = try #require(await BookDrawing().draw("OEBPS/fig/a b.svg", scheme: BookSchemeHandler(book: b)))
        #expect(image.size == CGSize(width: 200, height: 100) && image.isDrawing)
        let pixels = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let ink = { (x: Double) in pixels.colorAt(x: Int(Double(pixels.pixelsWide) * x), y: pixels.pixelsHigh / 2)?.alphaComponent }
        #expect(try #require(ink(0.25)) < 0.1)
        #expect(try #require(ink(0.75)) > 0.9)
    }
}
