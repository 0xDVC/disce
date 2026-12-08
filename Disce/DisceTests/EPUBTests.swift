import Foundation
import Testing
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
<p class="H1">More Than the Sum of Its Parts</p><p class="TX">Text &mdash; more.</p>
<span id="pg_24"/><p class="H1"><samp>One-Stock Systems</samp></p><p class="TX">A stock.</p>
<p class="B-head">Inflows</p><p class="TX">In.</p></body></html>
"""
private func book(_ extra: [(String, String)] = []) -> Data {
    zip([("mimetype", "application/epub+zip"), ("META-INF/container.xml", container), ("OEBPS/package.opf", opf),
         ("OEBPS/nav.xhtml", nav), ("OEBPS/xhtml/intro.xhtml", "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><span id=\"pg_1\"/><p>Hi</p></body></html>"),
         ("OEBPS/xhtml/chapter1.xhtml", chapter1),
         ("OEBPS/xhtml/chapter2.xhtml", "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h2 id=\"s1\">Stocks</h2></body></html>")] + extra)
}

struct EPUBTests {
    @Test func `reads metadata and reading order`() throws {
        let b = try EPUBBook(data: book())
        #expect(b.title == "Systems")
        #expect(b.author == "D. Meadows")
        #expect(b.spine == ["OEBPS/xhtml/intro.xhtml", "OEBPS/xhtml/chapter1.xhtml", "OEBPS/xhtml/chapter2.xhtml"])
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

    @Test func `search finds words in reading order with their chapter and print page`() throws {
        let b = try EPUBBook(data: book())
        let texts = b.spine.indices.map(b.plainText)
        let hits = b.search("STOCK", in: texts)
        // The page carries over into chapter 2, which has no page marker of its own.
        #expect(hits.map { "\($0.spine).\($0.occurrence) \($0.chapter) p\($0.page ?? "?") \($0.match)" } == [
            "1.0 The Basics p24 Stock", "1.1 The Basics p24 stock", "2.0 A Zoo p24 Stock",
        ])
        // Extra spaces in the query don't matter, and the match comes back as written in the book.
        let phrase = b.search("sum   of", in: texts)
        #expect(phrase.count == 1 && phrase[0].match == "Sum of" && phrase[0].before.hasSuffix("the ") && phrase[0].page == "11")
        #expect(b.pageJump("24") == PageJump(label: "24", spine: 1, target: .id("pg_24")))
        #expect(b.pageJump("99") == nil)
    }

    @Test(arguments: [("One: The Basics", "1", "The Basics"), ("Chapter 12. Delays", "12", "Delays"),
                      ("Part One: Structure", nil, "Part One: Structure"), ("Preface", nil, "Preface")])
    func `chapter numbers split from titles`(label: String, number: String?, title: String) {
        let (n, t) = EPUBBook.splitNumber(label)
        #expect(n == number && t == title)
    }
}
