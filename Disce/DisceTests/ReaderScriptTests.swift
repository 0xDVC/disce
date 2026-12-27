import Testing
import WebKit
@testable import Disce

/// The page script in a real web view, as a book's window runs it.
@MainActor
struct ReaderScriptTests {
    final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let web: WKWebView
        let window: NSWindow
        private(set) var place: Int?
        /// The place saved for next time.
        private(set) var kept: Int?
        /// The words a bookmark made here starts with.
        private(set) var quote: String?
        private(set) var entry: Int?
        /// The place the page first reported.
        private(set) var first: Int?
        private(set) var end: Int?
        private(set) var selected: [Double]?
        private(set) var words: String?
        private(set) var start: Int?
        private(set) var prefix: String?
        private(set) var page: Int?
        private(set) var pages: Int?
        private(set) var left: Int?
        private(set) var figure: [String: Any]?
        private(set) var lost: [String] = []
        private(set) var selEnd: Int?
        private var ready: CheckedContinuation<Void, Never>?

        /// `files`, if given, are served at slow:// a quarter of a second late, as a book's files can come.
        init(_ html: String, size: CGSize, files: [String: String]? = nil) async {
            let config = WKWebViewConfiguration()
            if let files { config.setURLSchemeHandler(Late(files), forURLScheme: "slow") }
            config.userContentController.addUserScript(WKUserScript(source: readerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
            window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            super.init()
            config.userContentController.add(self, name: "disce")
            window.contentView = web
            window.orderFrontRegardless()
            await withCheckedContinuation { c in
                ready = c
                web.loadHTMLString(html, baseURL: files == nil ? nil : URL(string: "slow://book/"))
            }
        }

        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let body = m.body as? [String: Any] else { return }
            switch body["type"] as? String {
            case "ready": ready?.resume(); ready = nil
            case "place": if first == nil { first = body["offset"] as? Int }; place = body["offset"] as? Int; kept = body["kept"] as? Int; quote = body["quote"] as? String; entry = body["entry"] as? Int; end = body["end"] as? Int; page = body["page"] as? Int; pages = body["pages"] as? Int
                left = body["left"] as? Int
            case "select": selected = (body["rect"] as? [NSNumber])?.map(\.doubleValue); words = body["text"] as? String
                start = body["start"] as? Int; selEnd = body["end"] as? Int; prefix = body["prefix"] as? String
            case "figureContext": figure = body
            case "anchors": lost += body["lost"] as? [String] ?? []
            default: break
            }
        }

        func js(_ s: String) async { _ = try? await web.evaluateJavaScript(s + "; 1") }
        func resize(_ size: CGSize) async {
            window.setContentSize(size)
            // The page reflows once the window stops moving: 150 ms, then its fade.
            try? await Task.sleep(for: .milliseconds(500))
        }
        func close() { window.close() }
    }

    static let settings = ##"{"layout":"two","size":17,"serif":true,"lh":1.45,"bg":"#fff","fg":"#111","link":"#c64f3c","sel":"#00f","marks":{},"dots":{}}"##
    static let body = (0..<400).map {
        "<p>\($0). Elizabeth walked on alone, and her thoughts were of the letter, which she read again and again, \(String(repeating: "and so on ", count: $0 % 7))</p>"
    }.joined()

    /// A book opens at the word he left off at, and once the page is laid out again (its fonts arrive a moment after
    /// it opens), that word is still on screen: not the first word of the page it first fell on, a page earlier.
    @Test func openingAtAWordKeepsItThroughTheNextLayout() async throws {
        let page = await Page("<html><body>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'offset', value: 40000}})")
        try await Task.sleep(for: .milliseconds(300))
        await page.resize(CGSize(width: 520, height: 420))
        let (from, to) = (try #require(page.place), try #require(page.end))
        #expect(from <= 40000 && 40000 < to)
    }

    /// Making the window smaller and back, as practice taking over the page or a drag of its corner does, leaves the
    /// reader on the page he was reading, however many times: each reflow keeps his place, not the start of the
    /// page it fell on, which is earlier.
    @Test func resizingBackKeepsThePage() async throws {
        let size = CGSize(width: 900, height: 700)
        let page = await Page("<html><body>\(Self.body)</body></html>", size: size)
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'offset', value: 40000}})")
        try await Task.sleep(for: .milliseconds(300))
        let before = try #require(page.place)
        #expect(before > 30000)

        for shrunk in [CGSize(width: 900, height: 520), CGSize(width: 700, height: 700), CGSize(width: 760, height: 610)] {
            await page.resize(shrunk)
            await page.resize(size)
        }
        #expect(page.place == before)
    }

    /// A turn says where it lands while the page is still sliding in, so the place is measured on a moving page. A second
    /// turn catches the first mid-slide.
    @Test func aTurnReportsThePlaceItLandsOn() async throws {
        let page = await Page("<html><body>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        for turns in [["next"], ["next", "next"], ["next", "prev"], ["prev"]] {
            for (i, t) in turns.enumerated() {
                if i > 0 { try await Task.sleep(for: .milliseconds(70)) }
                await page.js("disce.\(t)()")
            }
            try await Task.sleep(for: .milliseconds(900))
            let sliding = [page.page, page.place, page.end]
            await page.js("disce.goTo({kind: 'offset', value: \(try #require(page.place))})")
            try await Task.sleep(for: .milliseconds(100))
            #expect(sliding == [page.page, page.place, page.end], "after \(turns)")
        }
        #expect(page.page == 2)
    }

    /// Switched from pages to Scroll, the page is one long page, the first of one: not the page it was on of many,
    /// which counted as reading past the end of the file and marked the book finished.
    @Test func switchingToScrollLeavesOnePage() async throws {
        let page = await Page("<html><body>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'offset', value: 40000}})")
        try await Task.sleep(for: .milliseconds(300))
        #expect(try #require(page.page) > 0)
        let scroll = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"scroll""#)
        await page.js("disce.settings(\(scroll))")
        try await Task.sleep(for: .milliseconds(600))
        #expect(page.pages == 1)
        #expect(page.page == 0)
    }

    /// Switched to Scroll on a chapter's first page, the page shows from its top. It was scrolled to put the first
    /// word 72 px down, and a chapter's heading sat cut off under the toolbar.
    @Test func switchingToScrollAtAChaptersStartShowsItsHeading() async throws {
        let page = await Page("<html><body><h1 style='font-size:2.5em'>One</h1>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        let scroll = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"scroll""#)
        await page.js("disce.settings(\(scroll))")
        try await Task.sleep(for: .milliseconds(600))
        let y = try await page.web.evaluateJavaScript("scrollY") as? Double
        #expect(y == 0)
    }

    /// Words chosen from the end of one line to the start of the next are boxed from their first line, so the
    /// capsule goes above them, not over the first line's words.
    @Test(arguments: ["scroll", "single", "two"]) func aSelectionAcrossALineBreakIsBoxedFromItsFirstLine(layout: String) async throws {
        let settings = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"\#(layout)""#)
        let page = await Page("<html><body>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        // The paragraph's last few characters of its first line through the first few of its second: the second
        // line's part lies left of where the first line's part starts.
        let lineTop = try #require(try await page.web.evaluateJavaScript("""
            (() => { const t = document.querySelectorAll('p')[6].firstChild, at = i => { const r = document.createRange();
                r.setStart(t, i); r.setEnd(t, i + 1); return r.getClientRects()[0].top; };
              const first = at(0); let i = 0; while (at(i) === first) i++;
              const r = document.createRange(); r.setStart(t, i - 4); r.setEnd(t, i + 3);
              getSelection().removeAllRanges(); getSelection().addRange(r);
              document.dispatchEvent(new KeyboardEvent('keyup', {shiftKey: true}));
              return first; })()
            """) as? Double)
        try await Task.sleep(for: .milliseconds(100))
        let boxTop = try #require(page.selected?[1])
        #expect(boxTop == lineTop, "box \(boxTop), line \(lineTop)")
    }

    /// Words selected over a chapter's end and the next one's heading, set as Project Gutenberg sets it, come out a
    /// paragraph a line, with no empty lines between.
    @Test func wordsOverAHeadingHaveNoEmptyLines() async throws {
        let html = "<html><body><p>I quite detest the man.</p><h2 id='c4'><a id='CHAPTER_IV'></a><br/>\nCHAPTER IV.</h2>"
            + "<p>When Jane and Elizabeth were alone.</p><pre>def f(n):\n    return n</pre></body></html>"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        func select(_ from: String, _ i: Int, _ to: String, _ j: Int) async throws -> String? {
            await page.js("""
                (() => { const r = document.createRange(); r.setStart(\(from), \(i)); r.setEnd(\(to), \(j));
                  getSelection().removeAllRanges(); getSelection().addRange(r);
                  document.dispatchEvent(new KeyboardEvent('keyup', {shiftKey: true})) })()
                """)
            try await Task.sleep(for: .milliseconds(100))
            return page.words
        }
        let p = "document.querySelectorAll('p')"
        #expect(try await select("\(p)[0].firstChild", 2, "\(p)[1].firstChild", 9) == "quite detest the man.\nCHAPTER IV.\nWhen Jane")
        let code = "document.querySelector('pre').firstChild"
        #expect(try await select(code, 0, code, 22) == "def f(n):\n    return n")
    }

    /// A drag that takes only the break after a heading selects nothing to read, so it leaves nothing painted. Shift
    /// and an arrow over the same break keep it, to grow on to the words.
    @Test func aDragOverOnlyABreakLeavesNothingSelected() async throws {
        let page = await Page("<html><body><h2>CHAPTER I.\n</h2><p>\nAlice was beginning to get very tired.</p></body></html>",
                              size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        func blank(_ event: String) async throws -> String? {
            await page.js("""
                (() => { const h = document.querySelector('h2').firstChild, r = document.createRange();
                  r.setStart(h, h.length - 1); r.setEnd(document.querySelector('p').firstChild, 1);
                  getSelection().removeAllRanges(); getSelection().addRange(r);
                  document.dispatchEvent(\(event)) })()
                """)
            try await Task.sleep(for: .milliseconds(150))
            return try await page.web.evaluateJavaScript("getSelection().isCollapsed ? '' : JSON.stringify(getSelection().toString())") as? String
        }
        #expect(try await blank("new MouseEvent('mouseup', {detail: 1, clientX: 50, clientY: 40})") == "")
        #expect(try await blank("new KeyboardEvent('keyup', {shiftKey: true})") != "")
    }

    /// A formula a book writes in MathML, as SICP does, is saved on its line, written out: not a letter or digit a
    /// line, which is how the page reads it out.
    @Test func selectedFormulasStayOnTheirLine() async throws {
        let m = "xmlns='http://www.w3.org/1998/Math/MathML'"
        let html = "<html><body><p>A process requiring <math \(m)>\n  <msup>\n    <mi>n</mi>\n    <mn>2</mn>\n  </msup>\n</math> steps "
            + "and one requiring <math \(m)><mrow><mn>3</mn><msup><mi>n</mi><mn>2</mn></msup><mo>+</mo><mn>17</mn></mrow></math> "
            + "both have Θ(<math \(m)><msup><mi>n</mi><mn>2</mn></msup></math>) growth.</p><p>Next one.</p></body></html>"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        await page.js("""
            (() => { const p = document.querySelectorAll('p'), r = document.createRange();
              r.setStart(p[0].firstChild, 0); r.setEnd(p[1].firstChild, 4);
              getSelection().removeAllRanges(); getSelection().addRange(r);
              document.dispatchEvent(new KeyboardEvent('keyup', {shiftKey: true})) })()
            """)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.words == "A process requiring n^2 steps and one requiring 3n^2+17 both have Θ(n^2) growth.\nNext")

        // Opened again, a highlight with those words is found where it was, and again a little off its place.
        let words = try #require(page.words), start = try #require(page.start)
        let end = try #require(page.selEnd)
        // Highlights joined into one take their words from the page the same way, on one line.
        let joined = try await page.web.evaluateJavaScript("disce.words(\(start), \(end))") as? String
        #expect(joined?.hasPrefix("A process requiring n^2 steps and one requiring 3n^2+17 both have Θ(n^2) growth.") == true)
        let again = await Page(html, size: CGSize(width: 900, height: 700))
        defer { again.close() }
        let quoted = words.replacingOccurrences(of: "\n", with: "\\n")
        let mark = { (id: String, at: Int) in
            "{id: '\(id)', start: \(at), end: \(at + end - start), color: 'key', text: '\(quoted)', prefix: '', suffix: '', note: false}"
        }
        await again.js("""
            disce.start({settings: \(Self.settings), anchors: [], target: {kind: 'start'},
                         highlights: [\(mark("here", start)), \(mark("off", start + 3))]})
            """)
        try await Task.sleep(for: .milliseconds(300))
        #expect(again.lost.isEmpty)
    }

    /// However the words before it fall, a chapter's heading is never left at a page's foot with its chapter's
    /// first words over the page.
    @Test func aHeadingStaysWithItsChaptersFirstWords() async throws {
        let html = "<html><body><p id='before'></p><h2>CHAPTER V.</h2><p id='after'>Within a short walk of Longbourn lived a family.</p>"
            + String(repeating: "<p>And so on and so on, and so on again.</p>", count: 80) + "</body></html>"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        // For each length of the words before it, whether the heading sat in another column from its chapter's
        // first word, and at how many lengths the heading fell in the first column's lower half at all.
        let found = try #require(try await page.web.evaluateJavaScript("""
            (() => { const h = document.querySelector('h2'), a = document.querySelector('#after'), b = document.querySelector('#before');
              const r = document.createRange(); r.setStart(a.firstChild, 0); r.setEnd(a.firstChild, 1);
              let apart = [], low = 0;
              for (let n = 0; n < 160; n++) {
                b.textContent = 'Here she was interrupted again by the arrival of the post. '.repeat(n);
                const hr = h.getBoundingClientRect(), wr = r.getClientRects()[0];
                if (hr.top > innerHeight / 2) low++;
                if (Math.abs(hr.left - wr.left) > innerWidth / 4) apart.push(n);
              }
              return [apart.length, low]; })()
            """) as? [Int])
        #expect(found[1] > 3, "the heading never came near a page's foot")
        #expect(found[0] == 0, "\(found[0]) lengths left the heading apart from its words")
    }

    /// A file that opens with its contents entry's anchor, then a line break before its first words, as SICP's do,
    /// is in that entry from its top: the place isn't taken from the line break, which comes before the entry's words
    /// and marked the file before's entry in Contents.
    @Test func aFileOpeningOnItsEntryIsInItFromTheTop() async throws {
        let html = "<html><body><section><span style='display:none'>\u{21E1}</span><a id='Figures'></a>\n<nav>\n<p style='margin-left:1em'>\nNext: Term Index</p>\n</nav>"
            + "<h2>List of Figures</h2><p>Chapter 1</p></section></body></html>"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [[7, 'id', 'Figures', true]], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.entry == 7)
    }

    final class Late: NSObject, WKURLSchemeHandler {
        let files: [String: String]
        init(_ files: [String: String]) { self.files = files }
        func webView(_ web: WKWebView, start task: any WKURLSchemeTask) {
            let body = Data((files[task.request.url?.lastPathComponent ?? ""] ?? "").utf8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                task.didReceive(URLResponse(url: task.request.url!, mimeType: "text/css", expectedContentLength: body.count, textEncodingName: "utf-8"))
                task.didReceive(body)
                task.didFinish()
            }
        }
        func webView(_ web: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    /// The page is laid out once the book's own stylesheet is in: SICP's hides a jump link at each file's top, and
    /// laid out before it the page's first place was the link, ahead of its section.
    @Test func thePageWaitsForTheBooksStylesheet() async throws {
        let page = await Page("<html><head><link rel='stylesheet' href='book.css'/></head><body><p class='jump'>Top</p><p>Words of the book.</p></body></html>",
                              size: CGSize(width: 900, height: 700), files: ["book.css": ".jump{display:none}"])
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.first == 3)
    }

    /// A table like SICP's list of figures, a row of figure numbers: too wide for its column, it's drawn smaller to fit
    /// rather than cut off at the page's edge with an empty page after it; and taller than what's left of a page, it
    /// flows on over the page with its heading and first row together.
    @Test func aTableFitsItsColumnAndKeepsItsHeading() async throws {
        let row = "<tr>" + String(repeating: "<td><a style='white-space:nowrap; margin:0 1ex'>3.15</a></td>", count: 10) + "</tr>"
        let html = "<html><body><p id='before'></p><h5>Chapter 3</h5><table>\(String(repeating: row, count: 40))</table></body></html>"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        let found = try #require(try await page.web.evaluateJavaScript("""
            (() => { const h = document.querySelector('h5'), t = document.querySelector('table'), b = document.querySelector('#before');
              // Long enough to go on over a page, the table still fills its column, drawn no smaller than it must be.
              const column = (innerWidth - 64) / 2, wide = t.offsetWidth * (parseFloat(t.style.zoom) || 1);
              let apart = [], low = 0;
              for (let n = 0; n < 120; n++) {
                b.textContent = 'Here she was interrupted again by the arrival of the post. '.repeat(n);
                const hr = h.getBoundingClientRect(), rr = t.rows[0].getBoundingClientRect();
                if (hr.top > innerHeight / 2) low++;
                if (Math.abs(hr.left - rr.left) > innerWidth / 4) apart.push(n);
              }
              return [wide <= column && wide > column * 0.8 ? 1 : 0, apart.length, low]; })()
            """) as? [Int])
        #expect(found[0] == 1, "the table runs past its column or shrank too far")
        #expect(found[2] > 3, "the heading never came near a page's foot")
        #expect(found[1] == 0, "\(found[1]) lengths left the heading apart from the table")
    }

    /// At the top of a file in Scroll nothing has been read yet, even when the first line is drawn under the bar, as
    /// SICP's is before its page settles: the place is the first line, not the one below it.
    @Test func theTopOfAFileInScrollIsItsFirstLine() async throws {
        let scroll = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"scroll""#)
        let page = await Page("<html><body><p style='margin-top:-60px'>Next: Term Index</p><h2>List of Figures</h2><p>Chapter 1</p></body></html>",
                              size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(scroll), anchors: [], highlights: [], target: {kind: 'offset', value: 0}})")
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.place == 0)
    }

    /// In Scroll a chapter ends with a Next Chapter button, but the story's last file has no chapter after it.
    @Test(arguments: [false, true]) func onlyTheBooksLastFileHasNoNextChapter(last: Bool) async throws {
        let scroll = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"scroll""#)
        let page = await Page("<html><body><p>The end.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(scroll), anchors: [], highlights: [], target: {kind: 'start'}, last: \(last)})")
        let shown = try await page.web.evaluateJavaScript("getComputedStyle(document.querySelector('.disce-next')).visibility === 'visible'") as? Bool
        #expect(shown == !last)
    }

    /// Reopening a book in Scroll lands on the place it saved, and that place is saved again: not the line above it,
    /// a line further back on every reopen. The place is mid-paragraph, where the line above is close.
    @Test func reopeningInScrollKeepsThePlace() async throws {
        let scroll = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"scroll""#)
        let body = (0..<40).map { "<p>\($0). " + String(repeating: "Elizabeth walked on alone, and her thoughts were of the letter. ", count: 30) + "</p>" }.joined()
        var place = 40000
        for i in 0..<3 {
            let page = await Page("<html><body>\(body)</body></html>", size: CGSize(width: 900, height: 700))
            await page.js("disce.start({settings: \(scroll), anchors: [], highlights: [], target: {kind: 'offset', value: \(place)}})")
            try await Task.sleep(for: .milliseconds(300))
            let saved = try #require(page.place)
            page.close()
            // The first opening may settle on the start of the line holding the word; after that it doesn't move.
            if i > 0 { #expect(saved == place) }
            place = saved
        }
    }

    /// Chosen from Contents, a chapter that starts lower on a page shared with the one before it counts its own pages
    /// at the foot, not the few lines left of the one above it.
    @Test func aChapterOpenedFromContentsCountsItsOwnPages() async throws {
        let body = "<h1 id='a'>Title</h1><p>A short opening.</p><h1 id='b'>Introduction</h1>" + Self.body
        let page = await Page("<html><body>\(body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("""
            disce.start({settings: \(Self.settings), anchors: [[1, 'id', 'a', true], [2, 'id', 'b', true]], highlights: [],
                         entry: 2, target: {kind: 'id', value: 'b'}})
            """)
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.page == 0)
        #expect(try #require(page.left) > 2)
    }

    /// A chapter gone to that starts on the right-hand page of a spread is the place, though the facing page comes
    /// first: Contents marks it, a bookmark made there starts at it, and the book reopens on it in Single, not on the
    /// end of the section before.
    @Test func aChapterOnASpreadsRightPageIsThePlace() async throws {
        let body = "<h1 id='a'>List</h1>" + (0..<14).map { "<p>Heading to Chapter \($0)</p>" }.joined()
            + "<h1 id='b'>Chapter I.</h1>" + Self.body
        let html = "<html><body>\(body)</body></html>"
        let anchors = "[[1, 'id', 'a', true], [2, 'id', 'b', true]]"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: \(anchors), highlights: [], target: {kind: 'id', value: 'b'}})")
        try await Task.sleep(for: .milliseconds(300))
        let right = try await page.web.evaluateJavaScript("document.getElementById('b').getBoundingClientRect().left > innerWidth / 2") as? Bool
        try #require(right == true && page.page == 0)
        #expect(page.entry == 2)
        #expect(page.quote?.hasPrefix("Chapter I.") == true)
        let kept = try #require(page.kept)

        let single = await Page(html, size: CGSize(width: 900, height: 700))
        defer { single.close() }
        await single.js("disce.start({settings: \(Self.settings.replacingOccurrences(of: "two", with: "single")), anchors: \(anchors), highlights: [], target: {kind: 'offset', value: \(kept)}})")
        try await Task.sleep(for: .milliseconds(300))
        let seen = try await single.web.evaluateJavaScript("""
            (() => { const r = document.getElementById('b').getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth; })()
            """) as? Bool
        #expect(seen == true)
    }

    /// A section whose place in the file is an empty anchor before its heading, on a line of its own, opens on the
    /// page the heading is on, not at the start of the file.
    @Test func aSectionMarkedByAnEmptyAnchorOpensOnItsHeading() async throws {
        let body = "<section>\(Self.body)\n\n<a id='s2'></a>\n<a id='Tree-Recursion'></a>\n<h4>1.2.2 Tree Recursion</h4>\n<p>Another pattern.</p>\(Self.body)</section>"
        let page = await Page("<html><body>\(body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [[1, 'id', 's2', true]], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(200))
        await page.js("disce.goTo({kind: 'id', value: 's2'}, 1)")
        try await Task.sleep(for: .milliseconds(200))
        let seen = try await page.web.evaluateJavaScript("""
            (() => { const r = document.querySelector('h4').getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth; })()
            """) as? Bool
        #expect(seen == true)
        #expect(try #require(page.page) > 0)
    }

    /// A link to a figure, whose anchor sits just before the picture, shows the picture, not only the caption under it
    /// with the picture off the top of the screen.
    @Test(arguments: ["scroll", "two"]) func aLinkToAFigureShowsItsPicture(layout: String) async throws {
        let settings = Self.settings.replacingOccurrences(of: #""layout":"two""#, with: #""layout":"\#(layout)""#)
        let figure = "<figure><a id='fig'></a><img style='width:300px;height:400px;display:block' src='data:image/gif;base64,R0lGODlhAQABAAAAACw='>"
            + "<figcaption><p>Figure 1.1: Tree representation.</p></figcaption></figure>"
        let page = await Page("<html><body>\(Self.body)\(figure)\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(200))
        await page.js("disce.goTo({kind: 'id', value: 'fig'}, 0)")
        try await Task.sleep(for: .milliseconds(200))
        let seen = try await page.web.evaluateJavaScript("""
            (() => { const r = document.querySelector('img').getBoundingClientRect();
                     return r.top >= 0 && r.left >= 0 && r.right <= innerWidth; })()
            """) as? Bool
        #expect(seen == true)
        // A change of theme lays the page out again, and the picture stays: in Scroll, putting the caption, the first
        // words on screen, back at the top took it off.
        let night = settings.replacingOccurrences(of: ##""bg":"#fff","fg":"#111""##, with: ##""bg":"#111","fg":"#eee""##)
        await page.js("disce.settings(\(night))")
        try await Task.sleep(for: .milliseconds(500))
        let still = try await page.web.evaluateJavaScript("""
            (() => { const r = document.querySelector('img').getBoundingClientRect();
                     return r.top >= 0 && r.left >= 0 && r.right <= innerWidth; })()
            """) as? Bool
        #expect(still == true)
    }

    /// A link to an anchor in the same file is scrolled to by WebKit itself, before Swift turns the link down. The
    /// page then goes back, as Back does: before, the words stayed that far off, and the page seemed stuck.
    @Test func goingBackAfterALinkInTheSameFileShowsThePage() async throws {
        let page = await Page("<html><body><p id='first'>First words.</p>\(Self.body)<p id='deep'>Deep.</p>\(Self.body)</body></html>",
                              size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(200))
        await page.js("document.getElementById('deep').scrollIntoView(); disce.goTo({kind: 'id', value: 'deep'}, null)")
        try await Task.sleep(for: .milliseconds(200))
        let deep = try await page.web.evaluateJavaScript("""
            (() => { const r = document.getElementById('deep').getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth; })()
            """) as? Bool
        #expect(deep == true)
        await page.js("disce.goTo({kind: 'offset', value: 0}, null)")
        try await Task.sleep(for: .milliseconds(200))
        let first = try await page.web.evaluateJavaScript("""
            (() => { const r = document.getElementById('first').getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth; })()
            """) as? Bool
        #expect(first == true)
    }

    /// A note marker EPUB 3 marks only with epub:type, as a bare digit after a word, takes the link colour, as one in
    /// `<sup>` does, whether the attribute came namespaced from an XHTML book or not. Before, it read as part of the word.
    @Test func aMarkerTaggedNoterefTakesTheLinkColour() async throws {
        let page = await Page("""
            <html><body><p>Words<a id='m' epub:type='noteref' href='#n'>4</a> and <a id='plain' href='#n'>a link</a>.</p>
            <p id='n'>4. The note.</p>\(Self.body)</body></html>
            """, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("""
            const a = document.createElement('a'); a.id = 'ns'; a.href = '#n'; a.textContent = '5';
            a.setAttributeNS('http://www.idpf.org/2007/ops', 'epub:type', 'noteref'); document.querySelector('p').append(a)
            """)
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(200))
        let colours = try #require(try await page.web.evaluateJavaScript("""
            ['m', 'ns', 'plain'].map(id => getComputedStyle(document.getElementById(id)).color)
            """) as? [String])
        #expect(colours == ["rgb(198, 79, 60)", "rgb(198, 79, 60)", "rgb(17, 17, 17)"])
    }

    /// A figure a book embeds as a drawing, sized wider than its column, shrinks to it in proportion instead of
    /// running over the next column's words.
    @Test func anEmbeddedDrawingStaysInItsColumn() async throws {
        let svg = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 900 450'%3E%3Cpath d='M0 0H900V450'/%3E%3C/svg%3E"
        let html = "<p>Before.</p><object style='width: 900px; height: 450px' data=\"\(svg)\" type='image/svg+xml'>SVG</object><p id='after'>After.</p>"
        let page = await Page("<html><body>\(html)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        let box = try #require(try await page.web.evaluateJavaScript("""
            (() => { const o = document.querySelector('object').getBoundingClientRect(), p = document.querySelector('p').getBoundingClientRect();
              return [o.width, o.height, p.width]; })()
            """) as? [Double])
        #expect(box[0] <= box[2] + 1, "drawing \(box[0]) wide in a column \(box[2]) wide")
        #expect(abs(box[1] - box[0] / 2) < 2, "\(box[0]) by \(box[1])")
    }

    /// ⇧→ grows the words selected, as everywhere on a Mac, and leaves the page where it is; → alone turns it.
    @Test func shiftArrowKeepsThePageForTheSelection() async throws {
        let page = await Page("<html><body>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(200))
        func key(shift: Bool) async {
            await page.js("document.dispatchEvent(new KeyboardEvent('keydown', {key: 'ArrowRight', shiftKey: \(shift), bubbles: true}))")
            try? await Task.sleep(for: .milliseconds(300))
        }
        await page.js("const r = document.createRange(); r.selectNodeContents(document.querySelector('p')); getSelection().addRange(r)")
        await key(shift: true)
        #expect(page.page == 0)
        await key(shift: false)
        #expect(page.page == 1)
    }

    static let pixel = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"

    /// Every picture in a book has a figure's menu. Its caption is what a highlight of it lies on, whatever the book
    /// sets the caption in; with none, the figure's own place is, and a paragraph about a figure is no caption.
    @Test(arguments: [
        ("<figure><img/><figcaption>The cache</figcaption></figure>", "The cache"),
        ("<div><img/></div><h6>Figure 2.1 The cache</h6>", "Figure 2.1 The cache"),
        ("<p><a href='#x'><img/></a></p><p>Figure 2. The cache</p>", "Figure 2. The cache"),
        ("<p><img/></p><p>Figure 2.1 shows the cache.</p>", nil),
        ("<p><img/></p><p>The next paragraph.</p>", nil),
        ("<figure><object></object><figcaption>The cache</figcaption></figure>", "The cache"),
        ("<p><object></object></p><p>The next paragraph.</p>", nil),
    ] as [(String, String?)]) func aRightClickOnAnyPictureFindsItsCaptionOrItsPlace(figure: String, caption: String?) async throws {
        let html = figure.replacingOccurrences(of: "<img/>", with: "<img src='\(Self.pixel)' width='200' height='100'/>")
            .replacingOccurrences(of: "<object>", with: "<object data='\(Self.pixel)' type='image/gif' width='200' height='100'>")
        let page = await Page("<html><body><p>Before.</p>\(html)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        // On what the mouse hits in the picture's middle. An object it hits keeps the click to itself.
        await page.js("""
            { const q = document.querySelector('img,object').getBoundingClientRect(), at = {clientX: q.left + q.width / 2, clientY: q.top + q.height / 2};
              const hit = document.elementFromPoint(at.clientX, at.clientY);
              if (hit.localName !== 'object') hit.dispatchEvent(new MouseEvent('contextmenu', {bubbles: true, cancelable: true, ...at})) }
            """)
        try await Task.sleep(for: .milliseconds(200))
        let found = try #require(page.figure), start = try #require(found["start"] as? Int), end = try #require(found["end"] as? Int)
        #expect(found["text"] as? String == caption)
        #expect(end - start == caption?.count ?? 0)
        #expect(start >= "Before.".count)
    }

    /// WebKit gives a right click on an embedded drawing to the drawing's own document, with a menu of its own. The
    /// page takes it, at the same spot on the page.
    @Test func aRightClickInsideAnEmbeddedDrawingIsThePages() async throws {
        let page = await Page("<html><body><p>Before.</p><p><object type='image/svg+xml' width='200' height='100'></object></p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        _ = try await page.web.callAsyncJavaScript("""
            const o = document.querySelector('object');
            await new Promise(r => { o.onload = r; o.data = URL.createObjectURL(new Blob(["<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 2 1'/>"], {type: 'image/svg+xml'})); });
            """, contentWorld: .page)
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        let spot = try #require(try await page.web.evaluateJavaScript("""
            (() => { const o = document.querySelector('object'), q = o.getBoundingClientRect(), d = o.contentDocument;
              const kept = d.documentElement.dispatchEvent(new d.defaultView.MouseEvent('contextmenu', {bubbles: true, cancelable: true, clientX: 30, clientY: 20}));
              return [kept ? 1 : 0, q.left + 30, q.top + 20]; })()
            """) as? [Double])
        try await Task.sleep(for: .milliseconds(200))
        let found = try #require(page.figure), x = try #require(found["x"] as? Double), y = try #require(found["y"] as? Double)
        #expect(spot[0] == 0, "WebKit's own menu would open")
        // A mouse event's place is in whole points.
        #expect(abs(x - spot[1]) <= 1 && abs(y - spot[2]) <= 1)
    }

    /// An embedded drawing's fallback text, SICP's \u{201C}SVG\u{201D}, is never on the page, so it isn't counted: words after
    /// the drawing sit where the book's index puts them, and a highlight's sidebar row doesn't start with it.
    @Test func anEmbeddedDrawingsFallbackTextIsNotTheBooks() async throws {
        let page = await Page("<html><body><p>Before.</p><object type='image/svg+xml' width='200' height='100'>SVG</object><p>Figure 1: A half-adder.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        await page.js("""
            (() => { const r = document.createRange(), t = document.querySelectorAll('p')[1].firstChild; r.setStart(t, 0); r.setEnd(t, 8);
              getSelection().removeAllRanges(); getSelection().addRange(r);
              document.dispatchEvent(new KeyboardEvent('keyup', {shiftKey: true})) })()
            """)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.words == "Figure 1")
        #expect(page.start == 7)
        #expect(page.prefix?.contains("SVG") == false)
    }

    /// A figure highlighted itself is framed when the book opens again, and one whose picture is gone is reported.
    @Test(arguments: [("img", "src"), ("object", "data")])
    func aHighlightedFigureIsFoundByItsPicture(tag: String, source: String) async throws {
        let page = await Page("<html><body><p>Before.</p><p><\(tag) style='display:inline-block; width:200px; height:100px'></\(tag)></p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("document.querySelector('\(tag)').\(source) = 'https://book.example/images/a%20b.png'")
        let mark = { (id: String, path: String) in "{id: '\(id)', start: 7, end: 7, color: 'key', text: 'Figure', prefix: '', suffix: '', note: false, figure: '\(path)'}" }
        await page.js("""
            disce.start({settings: \(Self.settings), anchors: [], target: {kind: 'start'},
                         highlights: [\(mark("here", "images/a b.png")), \(mark("gone", "images/c.png"))]})
            """)
        try await Task.sleep(for: .milliseconds(300))
        let framed = try await page.web.evaluateJavaScript("""
            (() => { const i = document.querySelector('\(tag)').getBoundingClientRect(), b = [...document.querySelectorAll('.disce-frame')].map(x => x.getBoundingClientRect());
              return b.length === 1 && ['left', 'top', 'right', 'bottom'].every(k => Math.abs(b[0][k] - i[k]) < 1); })()
            """) as? Bool
        #expect(framed == true)
        #expect(page.lost == ["gone"])
    }

    /// A note's mark grows in with the note's first letter only: not when the book opens on it, nor when another
    /// highlight has the marks drawn again.
    @Test func aNoteMarkGrowsInOnce() async throws {
        let page = await Page("<html><body><p>The unit of a network is a node.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        let mark = { (id: String, a: Int, b: Int, text: String, note: Bool) in "{id: '\(id)', start: \(a), end: \(b), color: 'key', text: '\(text)', prefix: null, suffix: null, note: \(note), page: '1', figure: null}" }
        let growing = "[...document.querySelectorAll('.disce-note')].map(b => b.dataset.id + (b.getAnimations().length ? ' grows' : '')).sort().join()"
        let old = mark("old", 0, 3, "The", true)
        await page.js("disce.start({settings: \(Self.settings), anchors: [], target: {kind: 'start'}, highlights: [\(old), \(mark("new", 4, 8, "unit", false))]})")
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await page.web.evaluateJavaScript(growing) as? String == "old")
        let typed = "\(old), \(mark("new", 4, 8, "unit", true))"
        #expect(try await page.web.evaluateJavaScript("disce.highlights([\(typed)]); \(growing)") as? String == "new grows,old")
        #expect(try await page.web.evaluateJavaScript("disce.highlights([\(typed), \(mark("third", 14, 21, "network", false))]); \(growing)") as? String == "new,old")
    }

    /// A key idea kept inside a question: the question's band stops at its edges, so neither colour mixes with the other.
    @Test func aHighlightInsideAnotherIsNotDrawnOver() async throws {
        let page = await Page("<html><body><p>The unit of a network is a node.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        let settings = Self.settings.replacingOccurrences(of: ##""marks":{}"##, with: ##""marks":{"question":"rgb(0, 0, 255)","key":"rgb(255, 255, 0)"}"##)
        let mark = { (id: String, a: Int, b: Int, text: String) in "{id: '\(id)', start: \(a), end: \(b), color: '\(id)', text: '\(text)', prefix: null, suffix: null, note: false, page: '1', figure: null}" }
        await page.js("""
            disce.start({settings: \(settings), anchors: [], target: {kind: 'start'}, highlights: [
                \(mark("question", 0, 32, "The unit of a network is a node.")), \(mark("key", 4, 8, "unit"))]})
            """)
        try await Task.sleep(for: .milliseconds(300))
        let drawn = try await page.web.evaluateJavaScript("""
            (() => { const b = [...document.querySelectorAll('div')].filter(x => x.style.background.startsWith('rgb') && x.style.position !== 'fixed')
                .map(x => { const r = x.getBoundingClientRect(); return [x.style.background === 'rgb(255, 255, 0)' ? 'key' : 'question', r.left, r.right]; })
                .sort((a, b) => a[1] - b[1]);
              return b.map(x => x[0]).join() + ' ' + b.slice(1).every((x, i) => Math.abs(x[1] - b[i][2]) < 1); })()
            """) as? String
        #expect(drawn == "question,key,question true")
    }

    /// A passage asked about: its question's dot, and where its lines are.
    static let askSettings = settings.replacingOccurrences(of: ##""dots":{}"##, with: ##""dots":{"question":"#95b9ff","key":"#efd039"}"##)
    static func asked(_ id: String, _ a: Int, _ b: Int, _ text: String, note: Bool = false, asked: Bool = true) -> String {
        "{id: '\(id)', start: \(a), end: \(b), color: 'question', text: '\(text)', prefix: null, suffix: null, note: \(note), asked: \(asked), page: '1', figure: null}"
    }

    @Test func aPassageAskedAboutHasADotLevelWithItsFirstLine() async throws {
        let page = await Page("<html><body><p>The unit of a network is a node.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.askSettings), anchors: [], target: {kind: 'start'}, highlights: [\(Self.asked("q", 4, 8, "unit"))]})")
        try await Task.sleep(for: .milliseconds(300))
        let got = try #require(try await page.web.evaluateJavaScript("""
            (() => { const d = document.querySelectorAll('.disce-ask'), t = document.querySelector('p').firstChild, r = document.createRange();
              r.setStart(t, 4); r.setEnd(t, 8); const l = r.getClientRects()[0], b = d[0].getBoundingClientRect();
              return [d.length, Math.abs((b.top + b.bottom) / 2 - (l.top + l.bottom) / 2)]; })()
            """) as? [Double])
        #expect(got[0] == 1)
        #expect(got[1] < 2, "\(got[1]) off")
    }

    @Test func aNoteAndAQuestionDontOverlap() async throws {
        let page = await Page("<html><body><p>The unit of a network is a node.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.askSettings), anchors: [], target: {kind: 'start'}, highlights: [\(Self.asked("q", 4, 8, "unit", note: true))]})")
        try await Task.sleep(for: .milliseconds(300))
        let apart = try await page.web.evaluateJavaScript("""
            (() => { const n = document.querySelector('.disce-note'), a = document.querySelector('.disce-ask');
              if (!n || !a) return 'missing'; const p = n.getBoundingClientRect(), q = a.getBoundingClientRect();
              return p.bottom <= q.top || q.bottom <= p.top || p.right <= q.left || q.right <= p.left ? 'apart' : 'overlap'; })()
            """) as? String
        #expect(apart == "apart")
    }

    @Test func openAskHidesItsDot() async throws {
        let page = await Page("<html><body><p>The unit of a network is a node.</p></body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.askSettings), anchors: [], target: {kind: 'start'}, highlights: [\(Self.asked("q", 4, 8, "unit"))]})")
        try await Task.sleep(for: .milliseconds(300))
        let shown = "getComputedStyle(document.querySelector('.disce-ask')).visibility"
        #expect(try await page.web.evaluateJavaScript("disce.askOpen('q'); \(shown)") as? String == "hidden")
        // Drawn again while open, it stays hidden.
        #expect(try await page.web.evaluateJavaScript("disce.highlights([\(Self.asked("q", 4, 8, "unit"))]); \(shown)") as? String == "hidden")
        #expect(try await page.web.evaluateJavaScript("disce.askOpen(null); \(shown)") as? String == "visible")
    }

    @Test func quoteLinesDontMoveThePage() async throws {
        let page = await Page("<html><body>\(Self.body)</body></html>", size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        let place = page.place, at = "[scrollX, scrollY, document.scrollingElement.scrollLeft].join()"
        let before = try await page.web.evaluateJavaScript(at) as? String
        let here = try #require(try await page.web.evaluateJavaScript("disce.quoteLines(0, '1. Elizabeth walked on alone')") as? [[Double]])
        let away = try #require(try await page.web.evaluateJavaScript("disce.quoteLines(60000, '399. Elizabeth walked on alone')") as? [[Double]])
        #expect(here.count == 1 && here[0][0] >= 0 && here[0][0] + here[0][2] <= 900)
        #expect(away.isEmpty)
        #expect(try await page.web.evaluateJavaScript(at) as? String == before)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.place == place)
    }

    /// A cover in the Library opens its book on one click, so a double-click's second click lands on the page.
    @Test func aDoubleClickBegunInAnotherWindowIsLeftAlone() {
        let gap = NSEvent.doubleClickInterval / 2
        var page = Clicks()
        // Its own: a double-click, and a triple-click whose second click WebKit kept to itself.
        let mine = [page.down(count: 1, at: 200), page.down(count: 2, at: 200 + gap),
                    page.down(count: 1, at: 300), page.down(count: 3, at: 300 + 2 * gap)]
        #expect(mine == [false, false, false, false])
        // Not its own: a second click with no first, and one whose single click came long before.
        var fresh = Clicks()
        let lone = fresh.down(count: 2, at: 100)
        let late = page.down(count: 2, at: 400)
        #expect(lone && late && page.stray)
    }

    /// A triple-clicked paragraph's selection runs into the gap after it. Its figure's button still goes after its last
    /// word, inside it: in the gap it fell outside the paragraph, at the foot of the page, where nothing drew it.
    @Test func aWholeParagraphsButtonFollowsItsLastWord() async throws {
        let html = "<html><body><p>One two three.</p>\n<p>Four five six.</p></body></html>"
        let page = await Page(html, size: CGSize(width: 900, height: 700))
        defer { page.close() }
        await page.js("disce.start({settings: \(Self.settings), anchors: [], highlights: [], target: {kind: 'start'}})")
        try await Task.sleep(for: .milliseconds(300))
        await page.js("disce.showMe([{id: 'a', at: 15, title: 'One'}])")
        try await Task.sleep(for: .milliseconds(300))
        let after = try await page.web.evaluateJavaScript(
            "(b => b.parentElement.tagName + ':' + b.previousSibling.data)(document.querySelector('.disce-show'))"
        ) as? String
        #expect(after == "P:One two three.")
    }

    /// Swift gives each call into the page a name, and a second `T.name =` quietly replaces the first: Margin Ask's
    /// `T.hold` once took over the one that keeps a figure's sentence in view while the Show Me pane opens.
    @Test func everyCallIntoThePageHasOneMeaning() {
        let names = readerScript.split(separator: "\n").compactMap { line in
            line.firstMatch(of: /^T\.(\w+) =/).map { String($0.1) }
        }
        let twice = Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        #expect(!names.isEmpty)
        #expect(twice.isEmpty, "defined more than once: \(twice)")
    }
}
