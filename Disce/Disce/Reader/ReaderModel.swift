import AppKit
import Observation
import PDFKit
import SwiftUI
import WebKit


/// The four meanings a highlight can carry. Practice uses them later: key ideas become recall prompts,
/// questions come back as open questions, disagreements as arguments to test.
nonisolated enum Meaning: String, Codable, CaseIterable, Identifiable {
    case key, question, example, disagree

    var id: Self { self }
    var name: String {
        switch self { case .key: "Key Idea"; case .question: "Question"; case .example: "Example"; case .disagree: "Disagree" }
    }
    /// The meaning beside the words: its dot, its bar and a note's marker. One soft ink in light and dark, Books' own
    /// menu dots; the system's bright yellow and blue are for buttons and would make the list shout beside the page.
    var hex: UInt32 {
        switch self { case .key: 0xEFD039; case .question: 0x95B9FF; case .example: 0x99DC82; case .disagree: 0xFF9BB4 }
    }
    var color: Color { Color(hex: hex) }
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// The meaning on the page, after Books: a colour of its own for each page, not one colour made fainter. Light
    /// pages get the bright one and dark pages a deep one, so the words read through it on either; Books' yellow,
    /// blue, green and pink stand for key, question, example and disagree. Sepia is Books' own Sepia, at its 0.8.
    func ink(_ theme: ReaderSettings.Theme, dark: Bool) -> (hex: UInt32, alpha: Double) {
        let dark = dark || theme == .night
        let row: [UInt32] = switch (theme, dark) {
        case (_, true): [0x886000, 0x2C5096, 0x2D6810, 0x833859]
        case (.sepia, false): [0xF7D83E, 0x93B7FC, 0x95D67F, 0xF796AF]
        default: [0xFFDC00, 0x8DB9FF, 0x83DF76, 0xFF94B4]
        }
        let i = Self.allCases.firstIndex(of: self)!
        return (row[i], theme == .sepia && !dark ? 0.8 : 1)
    }
    func inkColor(_ theme: ReaderSettings.Theme, dark: Bool) -> NSColor {
        let (hex, a) = ink(theme, dark: dark)
        return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }
    /// Turns the note into a self-explanation question.
    var prompt: String {
        switch self {
        case .key: "Why does this matter to you?"
        case .question: "What don\u{2019}t you understand yet?"
        case .example: "What is this an example of?"
        case .disagree: "Where do you think it\u{2019}s wrong?"
        }
    }
}

/// A figure opened from the page: its image, its caption and where it sat on the page.
struct Figure: Identifiable, Equatable {
    let id = UUID()
    let image: NSImage
    let caption: String
    let from: CGRect
    /// Sharp at any size, as a PDF's drawing is; a picture, a book's own or a photo set into a PDF, blurs past twice
    /// its size.
    var scalable = false
    /// What a highlight of it lies on, for its right-click menu: its caption, or its own place when it has none.
    let words: PageSelection
    static func == (a: Figure, b: Figure) -> Bool { a.id == b.id }
}

nonisolated struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var spine: Int
    var offset: Int
    var page: String?
    var chapter: String
    var created = Date()
    /// The first words on the page and the text just before them, to find the place again if the offset drifts.
    var quote: String?
    var prefix: String?
}

extension Bookmark {
    /// The page's first words as its row in the list shows them, under the chapter's name. From the first whole word:
    /// a page can open on the second half of a word hyphenated across the turn, which shows as lower-case letters
    /// straight after the letters before it. (A paragraph after a heading can follow a letter too, with no space
    /// between the blocks, but it opens on a capital.) And after the chapter's heading, when the page opens on it:
    /// the row said the chapter's name twice.
    var opening: String? {
        guard var q = quote?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !q.isEmpty else { return nil }
        if prefix?.last?.isLetter == true, q.first?.isLowercase == true, let space = q.firstIndex(of: " ") {
            q = String(q[q.index(after: space)...])
        }
        // The heading is matched by its letters and digits alone: the page sets it in its own case and breaks.
        let title = chapter.lowercased().filter { $0.isLetter || $0.isNumber }
        var seen = "", i = q.startIndex
        while !title.isEmpty, i < q.endIndex, seen != title {
            let c = q[i]
            if c.isLetter || c.isNumber {
                seen += c.lowercased()
                guard title.hasPrefix(seen) else { return q }
            }
            i = q.index(after: i)
        }
        guard !title.isEmpty, title.hasPrefix(seen), !seen.isEmpty else { return q }
        // Only the heading, or the start of it: nothing else to tell the mark apart by. What's left is a few words, cut
        // off where the saved ones stop, often inside a word, so it says it goes on.
        let rest = q[i...].drop { $0.isWhitespace || ".:;,\u{2014}-".contains($0) }
        return rest.isEmpty ? nil : rest.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}

nonisolated struct Highlight: Codable, Identifiable, Hashable {
    var id = UUID()
    var spine: Int
    var start: Int
    var end: Int
    /// The page a PDF highlight ends on, when it runs over a page break.
    var endSpine: Int?
    var text: String
    var meaning: Meaning
    var note = ""
    var created = Date()
    /// The text just before and after the words, so they can be found again if their offset drifts.
    var prefix: String?
    var suffix: String?
    /// The figure a highlight of its caption stands for: in a book, the picture's path in it; in a PDF, "pdf" and the
    /// figure's area on its page. Ask shows the model the figure itself.
    var figure: String?
    /// A book's printed page the words were on when highlighted, for the list; a PDF's comes from its page.
    var page: String?

    /// A figure with no caption, highlighted itself: it covers no words of the book, and `text` only names it in the
    /// list and on its card.
    var wordless: Bool { figure != nil && start == end && endSpine == nil }

    /// Reading order: where the highlight starts in the book. Of two that start together, the longer comes first, so a
    /// highlight always comes before those kept inside it.
    static func inBook(_ a: Highlight, _ b: Highlight) -> Bool {
        (a.spine, a.start, -(b.endSpine ?? b.spine), -b.end) < (b.spine, b.start, -(a.endSpine ?? a.spine), -a.end)
    }

    /// Whether `inner` is kept inside this one: its words are among this one's, and it means something else, such as
    /// the key ideas he found in a passage he marked as a question.
    func holds(_ inner: Highlight) -> Bool {
        guard !wordless, !inner.wordless, meaning != inner.meaning else { return false }
        let from = (spine, start), to = (endSpine ?? spine, end), a = (inner.spine, inner.start), b = (inner.endSpine ?? inner.spine, inner.end)
        return from <= a && b <= to && (from != a || b != to)
    }

    /// This highlight's stretches outside the ones it holds, which are drawn in their own colours, not over this one.
    func around(_ all: [Highlight]) -> [Highlight] {
        var out: [Highlight] = [], from = (spine, start)
        let to = (endSpine ?? spine, end)
        func piece(_ b: (Int, Int)) {
            guard from < b else { return }
            var h = self
            (h.spine, h.start, h.end) = (from.0, from.1, b.1)
            h.endSpine = b.0 == from.0 ? nil : b.0
            out.append(h)
        }
        for h in all.filter(holds).sorted(by: Self.inBook) {
            piece((h.spine, h.start))
            let after = (h.endSpine ?? h.spine, h.end)
            if after > from { from = after }
        }
        piece(to)
        return out
    }
}

nonisolated struct PageSelection: Equatable {
    var text: String
    var start: Int
    var end: Int
    var rect: CGRect
    /// A PDF selection's first and last page; an EPUB selection is always in the open spine file.
    var spine: Int?
    var endSpine: Int?
    var prefix: String?
    var suffix: String?
    /// The figure whose caption these words are, when they came from a figure's menu.
    var figure: String?
    /// The printed page a book's words start on.
    var page: String?
}

struct MarkRef: Identifiable, Hashable { let id: UUID }

/// A Show Me figure's mark on a PDF page, at its centre in the page layer's coordinates.
struct ShowMark: Identifiable, Equatable {
    let id: String
    let title: String
    let at: CGPoint
    /// Its figure is still being made: greyed, and nothing opens.
    var coming = false
}

/// One open book: where the reader is, what the page should look like, and the marks on it.
/// EPUB pages render in a WKWebView driven by `readerScript`; PDFs render in PDFKit.
@Observable
final class ReaderModel {
    let record: BookRecord
    let epub: EPUBBook?
    let pdf: PDFDocument?
    let contents: [ContentsEntry]
    /// A PDF's printed page number for each page index.
    private let pageLabels: [String?]
    /// Leading indent of each contents row, so a section's title lines up with its chapter's title.
    let indents: [Int: CGFloat]

    private(set) var spine = 0
    private(set) var offset = 0
    private(set) var page = 0
    private(set) var pages = 1
    private(set) var pageLabel: String?
    /// The page's foot (a book's paged layouts): how many pages show side by side, the printed page the last words
    /// on screen are on when the right-hand page holds any, and the pages left before the book's next section, when
    /// that is known.
    private(set) var sideBySide = 1
    private(set) var lastPageLabel: String?
    private(set) var pagesLeftInSection: Int?
    /// A book's last printed page number, for "12 of 240".
    let printedPages: String?
    /// The places the slider along a book's foot stops at, in reading order: each printed page, or each of its files
    /// when it prints none.
    let stops: [PageJump]
    private(set) var currentEntry: Int?
    private(set) var marks: [Highlight] = []
    /// Highlights whose words can't be found in the book any more; they stay listed but aren't drawn.
    private(set) var lost: Set<UUID> = []
    private(set) var bookmarks: [Bookmark] = []
    /// Where the words on screen end (EPUB), so a bookmark anywhere on this page counts as this page's.
    private(set) var pageEnd = 0
    @ObservationIgnored private var placeQuote: String?
    @ObservationIgnored private var placePrefix: String?
    private(set) var back: Position?
    private(set) var backLabel: String?

    var settings = ReaderSettings.saved {
        didSet {
            guard settings != oldValue else { return }
            ReaderSettings.saved = settings
            call("settings", settingsJSON)
            if settings.theme != oldValue.theme { drawPDFMarks() }
        }
    }
    /// The Mac is in Dark Mode. The page follows it, unless the theme is Night, which is always dark.
    private(set) var systemDark = NSApp.effectiveAppearance.isDark {
        didSet { if systemDark != oldValue { call("settings", settingsJSON); drawPDFMarks() } }
    }
    @ObservationIgnored private var appearanceWatch: NSKeyValueObservation?
    var dark: Bool { settings.theme == .night || systemDark }
    var paper: Color { settings.theme.background(dark: dark) }
    var selection: PageSelection? {
        // Growing words keep their capsule where it came up; following their middle, it slid at every key.
        didSet { if let s = selection, oldValue.map(PageSelectionKey.init) != PageSelectionKey(s) { capsuleX = s.rect.midX } }
    }
    private(set) var capsuleX: CGFloat = 0
    var openMark: MarkRef? {
        didSet {
            // Its card opens over the page, so a figure opened large makes way for it.
            if openMark != nil, figureOpen { closeFigure() }
            // A note is logged once, when its card closes with words that weren't there when it opened.
            if let old = oldValue, old != openMark, let h = mark(old.id) {
                // Note made a highlight only to hold a note, so closing it with none and nothing asked takes the
                // highlight back: he set the note aside, not the passage.
                if h.id == noting, h.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, talks[h.id] == nil {
                    marks.removeAll { $0.id == h.id }
                    saveMarks()
                    logEvent(.unhighlighted, at: Position(spine: h.spine, offset: h.start), ref: h.id)
                } else if h.note != noteAtOpen {
                    logEvent(.noted, at: Position(spine: h.spine, offset: h.start), ref: h.id, ["note": h.note])
                }
            }
            if oldValue != nil, openMark != oldValue { noting = nil }
            if openMark != oldValue { noteAtOpen = openMark.flatMap { mark($0.id)?.note }; asking = false }
        }
    }
    /// The open card shows Ask instead of the note. Any way the card closes ends it.
    var asking = false
    /// The way the reader turned out of the last chapter, while the next one loads to slide in from that side.
    @ObservationIgnored private var entering: Int?
    /// The scroll layout's next chapter, faded out of the old one, fades in once laid out.
    @ObservationIgnored private var fadingIn = false
    /// Each passage's questions and the book's answers, kept with the book so he can read them again.
    private(set) var talks: [UUID: [AskTurn]] = [:]
    /// The passage whose answer is on its way.
    private(set) var thinking: UUID?
    @ObservationIgnored private var noteAtOpen: String?
    /// The highlight Note just made, over words that had none.
    @ObservationIgnored private var noting: UUID?
    /// The note whose marker was clicked, shown in a card under the marker.
    var footnote: Footnote?
    /// The figure opened large, and whether it has finished growing out of the page.
    private(set) var figure: Figure?
    var figureOpen = false
    private(set) var footnoteRect: CGRect = .zero
    var markRect: CGRect = .zero
    /// The Show Me figures written for this book so far, in reading order.
    private(set) var showMes: [ShowMe] = []
    /// The figure open in the pane beside the page.
    private(set) var showing: ShowMe?
    /// On a PDF, where each figure on the pages in view has its mark: in the page's own margin, level with the
    /// sentence where its mechanism starts. (An EPUB page draws its marks in its text.)
    private(set) var showMarks: [ShowMark] = []
    /// A swipe is sliding pictures of the pages: marks on the page stay out of the way until it lands.
    var sliding = false
    /// The last removed highlight, offered back for five seconds.
    private(set) var removed: Highlight?

    // MARK: Search state
    private(set) var searching = false
    /// Bumped on every ⌘F, so the field takes focus again even when it is already showing.
    private(set) var searchRequest = 0
    var query = "" { didSet { if query != oldValue { runSearch() } } }
    private(set) var hits: [SearchHit] = []
    /// The words searched instead, when what was typed isn't in the book.
    private(set) var correction: String?
    /// The query `hits` answer, so "No Results" waits until the search has run.
    private(set) var searched: String?
    private(set) var pageJump: PageJump?
    private(set) var currentHit: Int?
    @ObservationIgnored private var index: Task<SearchIndex, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var pendingFind: (String, Int)?
    /// Words to light once the file being loaded is up: their offset and text.
    @ObservationIgnored private var pendingSpot: (Int, String)?
    @ObservationIgnored private var spotTask: Task<Void, Never>?
    @ObservationIgnored private var searchJumped = false

    @ObservationIgnored weak var web: WKWebView?
    @ObservationIgnored weak var pdfView: PDFView?
    let scheme: BookSchemeHandler?
    @ObservationIgnored private var loadTarget: Target = .start
    @ObservationIgnored private var loadEntry: Int?
    private let library: Library

    init(record: BookRecord, library: Library = .shared) throws {
        self.record = record
        self.library = library
        let data = try Data(contentsOf: library.fileURL(record))
        switch record.kind {
        case .epub:
            let book = try EPUBBook(data: data)
            epub = book
            pdf = nil
            scheme = BookSchemeHandler(book: book)
            contents = book.contents
            pageLabels = []
            printedPages = book.pageMarkers.joined().last { Int($0.label) != nil }?.label
            let printed = book.pageMarkers.enumerated().flatMap { s, list in
                list.map { PageJump(label: $0.label, spine: s, target: .id($0.id)) }
            }
            stops = !printed.isEmpty ? printed : book.spine.indices.map { PageJump(label: "", spine: $0, target: .start) }
        case .pdf:
            guard let doc = ThemedDocument(data: data) else { throw ImportError.damaged }
            doc.delegate = doc
            epub = nil
            pdf = doc
            scheme = nil
            pageLabels = printedPageLabels(doc)
            printedPages = nil
            stops = []
            contents = Self.outline(of: doc, labels: pageLabels)
        }
        indents = Self.indents(contents)
        if let p = record.position {
            spine = p.spine
            offset = p.offset
            loadTarget = .offset(p.offset)
        }
        marks = ((try? Data(contentsOf: marksURL)).flatMap { try? JSONDecoder().decode([Highlight].self, from: $0) } ?? []).sorted(by: Highlight.inBook)
        // Words saved before the page read them out a paragraph a line still have empty lines between paragraphs.
        for i in marks.indices { marks[i].text.replace(/[ \t]*\n(?:[ \t]*\n)+/, with: "\n") }
        bookmarks = (try? Data(contentsOf: bookmarksURL)).flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) } ?? []
        talks = (try? Data(contentsOf: talksURL)).flatMap { try? JSONDecoder().decode([UUID: [AskTurn]].self, from: $0) } ?? [:]
        holes = (try? Data(contentsOf: holesURL)).flatMap { try? JSONDecoder().decode([RabbitHole].self, from: $0) } ?? []
        nest()
        updateCurrentEntry(nil)
        _ = searchIndex()
        NotificationCenter.default.addObserver(forName: .disceGo, object: record.id, queue: .main) { [weak self] n in
            guard let s = n.userInfo?["spine"] as? Int, let o = n.userInfo?["offset"] as? Int else { return }
            let spot = n.userInfo?["spot"] as? String
            MainActor.assumeIsolated { self?.go(place: Position(spine: s, offset: o), spot: spot) }
        }
        NotificationCenter.default.addObserver(forName: .discePractice, object: record.id, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startPractice() }
        }
        showMes = FigureWriter.figures(FigureWriter.shared.folder, book: record.id)
        // A book with a figure gets the view it opens in now, so the first figure opened needn't wait for it.
        if !showMes.isEmpty { _ = stage }
        // A figure saved for this book shows its mark; Show Me turned on starts writing from here.
        NotificationCenter.default.addObserver(forName: .disceFigures, object: nil, queue: .main) { [weak self] n in
            let book = n.object as? String
            MainActor.assumeIsolated {
                // A book whose window has closed writes no more figures.
                guard let self, !self.closed, book == nil || book == self.record.id else { return }
                self.showMes = FigureWriter.figures(FigureWriter.shared.folder, book: self.record.id)
                if !self.showMes.isEmpty { _ = self.stage }
                // A figure moved to its section's end is found on its page again.
                self.showLines = [:]
                self.placeShowMarks()
                self.call("showMe", self.showMeJSON)
                if book == nil { self.figureEntry = nil; self.writeFiguresAhead() }
            }
        }
        // Practice questions turned on start writing from here.
        NotificationCenter.default.addObserver(forName: .disceConcepts, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                self.conceptFiles = nil
                self.writeConceptsAhead()
            }
        }
        if Practice.pending == record.id { Practice.pending = nil; practicing = true }
        appearanceWatch = NSApp.observe(\.effectiveAppearance) { [weak self] app, _ in
            let dark = app.effectiveAppearance.isDark
            MainActor.assumeIsolated { self?.systemDark = dark }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    var chapterTitle: String {
        guard let c = currentEntry, let e = contents.first(where: { $0.id == c }) else { return record.title }
        // A section's chapter names the place better than the section alone.
        var i = contents.firstIndex(of: e)!
        while i > 0, contents[i].detected { i -= 1 }
        return contents[i].title
    }

    // MARK: - Moving around

    func loadCurrent() { load(spine, loadTarget) }

    func load(_ s: Int, _ target: Target) {
        guard let epub, epub.spine.indices.contains(s) else { return }
        spine = s
        loadTarget = target
        loadEntry = nil
        selection = nil
        openMark = nil
        let path = epub.spine[s].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? epub.spine[s]
        if let url = URL(string: "book://local/" + path) { web?.load(URLRequest(url: url)) }
    }

    func go(entry id: Int) {
        practicing = false; digging = false; focus = nil
        guard let e = contents.first(where: { $0.id == id }), e.id != currentEntry || e.spine != spine else { return }
        // The row clicked is the one selected, at once, as in Preview; the page catches up after.
        chosen = id
        currentEntry = id
        back = Position(spine: spine, offset: pdf == nil ? offset : page)
        backLabel = pageLabel
        jumped = true
        if let pdfView, let pdf, let p = pdf.page(at: e.spine) {
            pdfView.go(to: p)
        } else if e.spine == spine {
            call("goTo", js(e.target), e.id)
        } else {
            load(e.spine, e.target)
            loadEntry = e.id
        }
    }

    /// The slider's stop for the page in front: its printed page, which can be marked in an earlier file when a page
    /// runs on across two. A book without printed pages stops at this file; a page before the first printed one, at
    /// the stop before it.
    var stopIndex: Int? {
        guard let first = stops.first else { return nil }
        if let l = pageLabel, let i = stops.lastIndex(where: { $0.spine <= spine && $0.label == l }) { return i }
        return stops.lastIndex { first.label.isEmpty ? $0.spine <= spine : $0.spine < spine } ?? 0
    }

    /// The chapter a stop falls in, for the slider to name while it's dragged.
    func chapter(of stop: PageJump) -> String? {
        contents.last { !$0.detected && $0.spine <= stop.spine }?.title
    }

    /// Lets go of the slider at a stop: a jump, so Back returns to where he was.
    func go(stop i: Int) {
        guard stops.indices.contains(i), i != stopIndex else { return }
        practicing = false; digging = false; focus = nil
        back = Position(spine: spine, offset: offset)
        backLabel = pageLabel
        jumped = true
        let s = stops[i]
        if s.spine == spine { call("goTo", js(s.target)) } else { load(s.spine, s.target) }
    }

    func goBack() {
        guard let b = back else { return }
        // A jump like any other: over Practice or what he saved, it gives the page back, not moves it unseen.
        practicing = false; digging = false; focus = nil
        back = nil
        jumped = true
        if let pdfView, let p = pdf?.page(at: b.spine) {
            pdfView.go(to: p)
        } else if b.spine == spine {
            call("goTo", js(.offset(b.offset)))
        } else {
            load(b.spine, .offset(b.offset))
        }
    }

    func next() { if let pdf = pdfView as? PagedPDFView { pdf.turn(1) } else { call("next") } }
    func previous() { if let pdf = pdfView as? PagedPDFView { pdf.turn(-1) } else { call("prev") } }

    /// Where he turned on past the last page. The book is finished there, and the page's foot says so until he
    /// leaves that page.
    private(set) var endAt: Position?

    /// A forward turn with no page left: the book is finished, whatever the last page made the progress.
    func reachedEnd() {
        guard endAt == nil else { return }
        library.setFinished(record.id, true)
        endAt = Position(spine: spine, offset: pdf != nil ? 0 : offset)
    }

    /// He only looked at the end: the book goes back among those he's reading.
    func keepReading() {
        library.setFinished(record.id, false)
        endAt = nil
    }

    /// A link inside the book: another file of the spine, maybe a spot in it.
    func follow(_ url: URL) {
        guard let epub else { return }
        let path = String(url.path(percentEncoded: false).dropFirst())
        guard let s = epub.spine.firstIndex(of: path) else { return }
        back = Position(spine: spine, offset: offset)
        backLabel = pageLabel
        jumped = true
        let target = url.fragment.map(Target.id) ?? .start
        if s == spine { call("goTo", js(target)) } else { load(s, target) }
    }

    /// \u201CGo to Note\u201D: the note in its own chapter, with Back to where the marker was.
    func goTo(_ note: Footnote) {
        guard let s = note.spine else { return }
        footnote = nil
        back = Position(spine: spine, offset: offset)
        backLabel = pageLabel
        jumped = true
        if s == spine { call("goTo", js(.id(note.id))) } else { load(s, .id(note.id)) }
    }

    // MARK: - Show Me

    /// The figures on this EPUB file, for the page to draw their marks after the sentences their explanations end on.
    private var showMeJSON: [[String: Any]] {
        guard pdf == nil else { return [] }
        return showMes.filter { $0.mark.spine == spine }.map { ["id": $0.id, "at": $0.mark.offset + $0.mark.length, "title": $0.title] }
            + coming.filter { $0.mark.spine == spine }.map { ["id": $0.id, "at": $0.mark.offset + $0.mark.length, "coming": true] }
    }

    /// The figures being made for this book now, less any already here.
    private var coming: [ShowMeStatus.Coming] {
        (ShowMeStatus.shared.coming[record.id] ?? []).filter { c in !showMes.contains { $0.id == c.id } }
    }

    /// The window's view for Show Me figures, made with the book's first figure and kept while the window is open.
    var stage: FigureStage {
        if let s = madeStage { return s }
        let s = FigureStage(model: self)
        madeStage = s
        return s
    }
    @ObservationIgnored private var madeStage: FigureStage?

    /// How the Show Me pane comes and goes, with the sidebar folding away or back in the same motion. It is the
    /// system's critically damped spring, at about the speed AppKit opens a sidebar, and a little quicker away.
    static let paneIn = Animation.smooth(duration: 0.34)
    static let paneOut = Animation.smooth(duration: 0.28)

    /// Opens a figure in the pane; its mark clicked again puts it away.
    func openShowMe(_ id: String) {
        guard showing?.id != id else { return closeShowMe() }
        guard let s = showMes.first(where: { $0.id == id }) else { return }
        // However he opens it, the notice that it's ready has done its job.
        if ShowMeStatus.shared.asked[record.id] == .ready(id: id) { ShowMeStatus.shared.asked[record.id] = nil }
        selection = nil
        openMark = nil
        footnote = nil
        // The pane narrows the page; when the words reflow, the page they land on is the one with the mark's sentence.
        if pdf == nil, s.mark.spine == spine { call("hold", s.mark.offset) }
        // The figure goes on the view first, and the pane slides in with it already there.
        stage.load(s, theme: figureTheme) { [weak self] in
            guard let self, !self.closed, !self.covered else { return }
            withAnimation(Self.paneIn) { self.showing = s }
        }
    }

    func closeShowMe() {
        guard showing != nil else { return }
        withAnimation(Self.paneOut) { showing = nil }
    }

    /// Each answer to a figure's question goes in the log, where the next figure's level is read from.
    func figureAnswered(first: Bool, right: Bool) {
        guard let s = showing else { return }
        log.add(.figured, book: record.id, at: Position(spine: s.spine, offset: s.offset), ref: s.id,
                data: ["first": first, "right": right, "level": s.level])
    }

    /// The figure's page link: the book's sentence, lit where it is.
    func goToShowMeQuote() {
        guard let s = showing else { return }
        go(place: Position(spine: s.quoteSpine, offset: s.quoteOffset), spot: s.quote)
    }

    /// The figure kit's name for the page's look now.
    var figureTheme: String {
        switch settings.theme {
        case .paper: dark ? "paper-dark" : "paper"
        case .sepia: dark ? "sepia-dark" : "sepia"
        case .night: "night"
        }
    }

    @ObservationIgnored private var showLines: [String: PDFSelection] = [:]

    /// Puts each mark on the PDF pages in view in the page's own margin, halfway between its edge and the text,
    /// level with the last line of the sentence the figure's explanation ends on, where he has just read it. A line in
    /// a two-column page's right column gets its mark in the right margin, so the mark never sits on the left column's
    /// words.
    private func placeShowMarks() {
        let all = showMes.map { (id: $0.id, title: $0.title, mark: $0.mark, coming: false) } + coming.map { (id: $0.id, title: "", mark: $0.mark, coming: true) }
        guard let pdfView, let pdf, !all.isEmpty || !showMarks.isEmpty else { return }
        var out: [ShowMark] = []
        for pg in pdfView.visiblePages {
            let i = pdf.index(for: pg)
            for s in all where s.mark.spine == i {
                // A word or two he selected is too short to look for, so it is taken from its own place.
                let place = Self.selection(s.mark.text, near: s.mark.offset, on: pg)
                    ?? pg.selection(for: NSRange(location: s.mark.offset, length: s.mark.length))
                if showLines[s.id] == nil, let last = place?.selectionsByLine().last {
                    // The whole line the sentence ends on, edge to edge of its column, even when it ends mid-line.
                    let b = last.bounds(for: pg)
                    showLines[s.id] = pg.selectionForLine(at: CGPoint(x: b.midX, y: b.midY)) ?? last
                }
                guard let line = showLines[s.id] else { continue }
                let r = pdfRect(line), edge = pdfRect(pg.bounds(for: pdfView.displayBox), on: pg)
                let x = r.minX > edge.midX ? (r.maxX + edge.maxX) / 2 : (edge.minX + r.minX) / 2
                // Two figures for the same words sit one under the other, not on top of each other.
                var at = CGPoint(x: x, y: r.midY)
                while out.contains(where: { abs($0.at.x - at.x) < 20 && abs($0.at.y - at.y) < 20 }) { at.y += 22 }
                out.append(ShowMark(id: s.id, title: s.title, at: at, coming: s.coming))
            }
        }
        if out != showMarks { showMarks = out }
    }

    /// The figure shrinks back into its place on the page, then goes.
    func closeFigure() {
        withAnimation(.spring(duration: 0.3, bounce: 0)) { figureOpen = false } completion: { [weak self] in
            if self?.figureOpen == false { self?.figure = nil }
        }
    }

    /// How far through the book this page is. Each file of an EPUB counts for its size, so a long chapter weighs more
    /// than a title page; within one, the page he's on of its pages. The last page of the book is 100%.
    private var progress: Double? {
        guard let w = spineWeights, spine < w.count else { return nil }
        let total = w.reduce(0, +)
        guard total > 0 else { return nil }
        let before = w[..<spine].reduce(0, +)
        return (before + w[spine] * Double(page + 1) / Double(max(1, pages))) / total
    }

    @ObservationIgnored private lazy var spineWeights: [Double]? = epub.map { b in
        b.spine.map { Double(b.archive.entries[$0]?.size ?? 0) }
    }

    /// PDFKit turned the page, or a slide is about to land on `index`, which PDFKit hears of only once it stops.
    func pdfPageChanged(to index: Int? = nil) {
        guard let pdfView, let pdf, let i = index ?? pdfView.currentPage.map(pdf.index(for:)) else { return }
        // A page turn closes the figure open on the page before, as on a book's page.
        if i != page { pdfMoved(); figure = nil; figureOpen = false }
        page = i
        spine = page
        if let e = endAt, e.spine != page { endAt = nil }
        pages = pdf.pageCount
        pageLabel = pageLabels[page]
        let before = currentEntry
        updateCurrentEntry(nil)
        noteSectionEnd(from: before)
        moved()
        offerAgain()
        library.setPosition(record.id, Position(spine: page, offset: 0), progress: Double(page + 1) / Double(max(1, pdf.pageCount)))
        placeShowMarks()
    }

    // MARK: - Messages from the page

    func receive(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "ready":
            // The last item says whether the entry is the book's own section, which ends the one before it for the
            // page count at the page's foot, or one Disce found.
            let anchors: [[Any]] = contents.filter { $0.spine == spine }.map { e in
                switch e.target {
                case .id(let v): [e.id, "id", v, !e.detected]
                case .text(let v): [e.id, "text", v, !e.detected]
                default: [e.id, "start", "", !e.detected]
                }
            }
            var start: [String: Any] = ["settings": settingsJSON, "anchors": anchors, "highlights": marksJSON, "bookmarks": bookmarksJSON,
                                        "showMe": showMeJSON, "target": js(loadTarget)]
            if let loadEntry { start["entry"] = loadEntry }
            if let lang = epub?.language { start["lang"] = lang }
            call("start", start)
            if let d = entering {
                entering = nil
                call("enter", d)
            }
            if fadingIn, let web {
                fadingIn = false
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup { c in
                        c.duration = 0.18
                        c.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                        web.animator().alphaValue = 1
                    }
                }
            }
            if let f = pendingFind { pendingFind = nil; call("find", f.0, f.1) }
            if let s = pendingSpot { pendingSpot = nil; call("spot", s.0, s.1) }
        case "place":
            let newPage = m["page"] as? Int ?? 0
            // The card and capsule belong to words on this page; a page turn closes them.
            if newPage != page { openMark = nil; selection = nil; footnote = nil; figure = nil; figureOpen = false }
            offset = m["offset"] as? Int ?? 0
            pageEnd = m["end"] as? Int ?? offset
            placeQuote = m["quote"] as? String
            placePrefix = m["prefix"] as? String
            page = newPage
            pages = m["pages"] as? Int ?? 1
            pageLabel = m["label"] as? String
            sideBySide = m["cols"] as? Int ?? 1
            lastPageLabel = m["last"] as? String
            // A section running on to the end of this file ends there only if the book's next one opens the next
            // file, or this is the last; otherwise it carries on into pages not laid out yet.
            let nextFile = contents.lazy.filter { !$0.detected && $0.spine > self.spine }.map(\.spine).min()
            let endsHere = m["inFile"] as? Bool == true || nextFile == spine + 1
                || (nextFile == nil && spine == (epub?.spine.count ?? 0) - 1)
            pagesLeftInSection = endsHere ? m["left"] as? Int : nil
            let before = currentEntry
            updateCurrentEntry(m["entry"] as? Int)
            noteSectionEnd(from: before)
            moved()
            offerAgain()
            if let e = endAt, e != Position(spine: spine, offset: offset) { endAt = nil }
            library.setPosition(record.id, Position(spine: spine, offset: offset), progress: progress)
            revealPending()
        case "scrolled":
            // In the scroll layout the words slide out from under the capsule and card, so they close, as in a PDF.
            if selection != nil { selection = nil }
            if openMark != nil { openMark = nil }
        case "edge":
            let dir = m["dir"] as? Int ?? 1
            guard let epub, epub.spine.indices.contains(spine + dir) else {
                if dir > 0 { reachedEnd() }
                call("settle")
                return
            }
            let next = { [self] in if dir > 0 { load(spine + 1, .start) } else { load(spine - 1, .end) } }
            // In the paged layouts the next chapter slides in as any page turn does.
            if settings.layout != .scroll, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let web = web as? BookWeb {
                entering = dir
                web.handOff(background: NSColor(paper), then: next)
            } else if settings.layout == .scroll, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let web {
                // In Scroll the chapter gives way to the next as a reflow does: out quickly, in once it's laid out.
                fadingIn = true
                NSAnimationContext.runAnimationGroup { c in
                    c.duration = 0.08
                    web.animator().alphaValue = 0
                } completionHandler: { [weak self] in
                    next()
                    // Should the chapter never say it's ready, the page doesn't stay blank.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if web.alphaValue < 1 { self?.fadingIn = false; web.alphaValue = 1 }
                    }
                }
            } else { next() }
        case "entered":
            (web as? BookWeb)?.slideAway(dir: m["dir"] as? Int ?? 1)
        case "context":
            let id = (m["id"] as? String).flatMap(UUID.init(uuidString:))
            guard let web, let menu = contextMenu(mark: id, at: id == nil ? selection?.rect : rect(m["rect"])) else { return }
            let p = NSPoint(x: m["x"] as? Double ?? 0, y: m["y"] as? Double ?? 0)
            DispatchQueue.main.async {
                menu.popUp(positioning: nil, at: web.isFlipped ? p : NSPoint(x: p.x, y: web.bounds.height - p.y), in: web)
            }
        case "figureContext":
            guard let web, let epub, let src = m["src"] as? String, let url = URL(string: src) else { return }
            let path = String(url.path(percentEncoded: false).dropFirst())
            let menu = figureMenu(figureWords(m, path), image: epub.data(path).flatMap(NSImage.init(data:)))
            let p = NSPoint(x: m["x"] as? Double ?? 0, y: m["y"] as? Double ?? 0)
            DispatchQueue.main.async {
                menu.popUp(positioning: nil, at: web.isFlipped ? p : NSPoint(x: p.x, y: web.bounds.height - p.y), in: web)
            }
        case "select":
            guard let text = m["text"] as? String, let start = m["start"] as? Int, let end = m["end"] as? Int else { return }
            openMark = nil
            moved()
            selection = PageSelection(text: text, start: start, end: end, rect: rect(m["rect"]),
                                      prefix: m["prefix"] as? String, suffix: m["suffix"] as? String, page: m["page"] as? String)
        case "pages":
            // Highlights saved without a printed page, given theirs by the page they are on.
            guard let pairs = m["pages"] as? [[Any]] else { return }
            var changed = false
            for p in pairs {
                guard let s = p.first as? String, let id = UUID(uuidString: s), let label = p.last as? String,
                      let i = marks.firstIndex(where: { $0.id == id }), marks[i].page == nil else { continue }
                marks[i].page = label
                changed = true
            }
            if changed { saveMarks(redraw: false) }
        case "tapHighlight":
            guard let s = m["id"] as? String, let id = UUID(uuidString: s) else { return }
            selection = nil
            markRect = rect(m["rect"])
            openMark = MarkRef(id: id)
        case "note":
            guard let href = m["href"] as? String, let url = URL(string: href) else { return }
            let path = String(url.path(percentEncoded: false).dropFirst())
            guard let epub, let id = url.fragment,
                  let note = epub.footnote(path, id, from: epub.spine[spine], marker: m["marker"] as? String ?? "") else { follow(url); return }
            selection = nil
            openMark = nil
            footnoteRect = rect(m["rect"])
            footnote = note
        case "figure":
            guard let epub, let src = m["src"] as? String, let url = URL(string: src),
                  case let path = String(url.path(percentEncoded: false).dropFirst()),
                  let data = epub.data(path), let image = NSImage(data: data) else { return }
            selection = nil
            openMark = nil
            footnote = nil
            figureOpen = false
            figure = Figure(image: image, caption: m["caption"] as? String ?? "", from: rect(m["rect"]),
                            words: figureWords(m, path))
        case "anchors":
            // The page found saved words at a new offset (or filled in their context for the first time).
            let fixes = m["fixes"] as? [[String: Any]] ?? []
            for f in fixes {
                guard let s = f["id"] as? String, let id = UUID(uuidString: s), let start = f["start"] as? Int else { continue }
                if let i = marks.firstIndex(where: { $0.id == id }) {
                    marks[i].start = start
                    marks[i].end = f["end"] as? Int ?? marks[i].end
                    marks[i].prefix = f["prefix"] as? String
                    marks[i].suffix = f["suffix"] as? String
                } else if let i = bookmarks.firstIndex(where: { $0.id == id }) {
                    bookmarks[i].offset = start
                    bookmarks[i].quote = f["quote"] as? String
                    bookmarks[i].prefix = f["prefix"] as? String
                }
            }
            let missing = (m["lost"] as? [String] ?? []).compactMap(UUID.init)
            if !missing.isEmpty { Reports.shared.note("highlight not found", "epub", page: spine, in: self) }
            lost.formUnion(missing)
            if !fixes.isEmpty { saveMarks(redraw: false); saveBookmarks() }
        case "showMe":
            if let id = m["id"] as? String { openShowMe(id) }
        case "error":
            Reports.shared.note("page script error", "\(m["message"] as? String ?? "?") (line \(m["line"] as? Int ?? 0))", page: spine, in: self)
        case "deselect":
            // A click on the page, away from any words or card, puts away whatever was open on it.
            selection = nil
            openMark = nil
            footnote = nil
            if figure != nil { closeFigure() }
        default:
            break
        }
    }

    /// The entry clicked in Contents: it stays selected while its page is showing, even when a later entry starts
    /// on the same page (a chapter and its first section often do).
    @ObservationIgnored private var chosen: Int?

    private func updateCurrentEntry(_ fromPage: Int?) {
        if let fromPage, fromPage >= 0 { chosen = nil; currentEntry = fromPage; writeFiguresAhead(); return }
        if let c = chosen, contents.first(where: { $0.id == c })?.spine == spine {
            currentEntry = c
        } else {
            chosen = nil
            // The page says it's before every entry in its file (-1), as on a title page ahead of a chapter's
            // heading: he is still in the section an earlier file began, not in the file's last one.
            currentEntry = contents.last(where: { fromPage == nil ? $0.spine <= spine : $0.spine < spine })?.id
        }
        writeConceptsAhead()
        writeFiguresAhead()
    }

    /// The files whose concepts were last asked for, so turning pages inside them asks nothing again.
    @ObservationIgnored private var conceptFiles: Range<Int>?

    /// The files of the chapter being read and the next one: what is written ahead of his reading.
    private func aheadFiles() -> Range<Int>? {
        // Before the first contents entry (the cover), the first chapter is next.
        let i = currentEntry.flatMap { id in contents.firstIndex { $0.id == id } }
        let here = i.flatMap(chapter(at:))
        let count = epub?.spine.count ?? pdf?.pageCount ?? 0
        let from = here.map { contents[$0.start].spine } ?? spine
        let after = contents.indices.dropFirst(here?.end ?? i.map { $0 + 1 } ?? 0)
            .first { contents[$0].number != nil && !contents[$0].detected }
        let last = after.flatMap(chapter(at:)) ?? here
        // A book with no numbered chapters (a paper) is written a few files or pages at a time.
        let upper = last.map { $0.end < contents.count ? contents[$0.end].spine : count } ?? from + (epub != nil ? 4 : 30)
        let files = from..<min(count, max(from + 1, upper))
        return files.isEmpty ? nil : files
    }

    /// Those files cut into sections, read off the main thread when the writer gets to them.
    private func chunks(_ files: Range<Int>) -> @Sendable () -> [Chunk] {
        if let epub { return { Chunk.cut(epub.passages(files)) } }
        let file = library.fileURL(record), title = record.title
        return { PDFDocument(url: file).map { Chunk.cut(pdfPassages($0, title: title, pages: files)) } ?? [] }
    }

    /// Concepts and cold questions for the chapter being read and the next one, written in the background by the
    /// careful model, nearest his place first, once he has turned them on. Each section is written once and saved;
    /// nothing waits on it.
    private func writeConceptsAhead() {
        guard ConceptWriter.on, let files = aheadFiles(), files != conceptFiles else { return }
        conceptFiles = files
        let book = record.id, place = (spine, offset), make = chunks(files)
        Task(priority: .utility) {
            await ConceptWriter.shared.prepare(book: book) {
                let chunks = make()
                let k = chunks.lastIndex { c in c.passages.first.map { ($0.spine, $0.start) <= place } ?? false } ?? 0
                return Array(chunks[k...] + chunks[..<k])
            }
        }
    }

    /// The section whose figures were last asked for, so turning pages inside it asks nothing again. It is `.none`
    /// until the first ask, so a book opened on its cover, before any section (`currentEntry` nil), still asks.
    @ObservationIgnored private var figureEntry: Int?? = .none
    /// Goes with this reader's figure requests, so closing the window stops them.
    @ObservationIgnored private let figureReader = FigureWriter.Closing()

    /// How hard a figure written now should ask.
    private var figureLevel: Int { Self.figureLevel(record.id) }
    static func figureLevel(_ book: String) -> Int {
        let log = EventLog.shared
        let picks = log.events(book: book, kinds: [.figured]).compactMap { e -> Bool? in
            let d = e.data.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
            return d?["first"] as? Bool == true ? d?["right"] as? Bool : nil
        }
        return FigureWriter.level(book: book, answers: log.answers(), picks: picks)
    }

    /// Draws the words he selected or highlighted, whether or not Show Me writes as he reads. The section around them
    /// goes with them, so a few words are enough.
    private func showMe(_ spot: ShowMe.Spot, picture: FigureWriter.Picture? = nil, idea: String? = nil) {
        let files = aheadFiles() ?? spot.spine..<(spot.spine + 1)
        ask(.passage(spot, picture, idea: idea), chunks(min(files.lowerBound, spot.spine)..<max(files.upperBound, spot.spine + 1)))
    }

    private static func spot(_ text: String, spine: Int, start: Int, endSpine: Int?, end: Int) -> ShowMe.Spot {
        let whole = endSpine == nil || endSpine == spine
        return ShowMe.Spot(text: text, spine: spine, offset: start, length: whole ? end - start : (text as NSString).length)
    }
    private static func spot(_ h: Highlight) -> ShowMe.Spot { spot(h.text, spine: h.spine, start: h.start, endSpine: h.endSpine, end: h.end) }

    func showMe(_ s: PageSelection) { showMe(Self.spot(s.text, spine: s.spine ?? spine, start: s.start, endSpine: s.endSpine, end: s.end)) }
    /// A highlight of one of the book's figures stands for the figure, so the model is shown it. `idea` is what Ask
    /// offered to show about it; one already drawn opens.
    func showMe(_ h: Highlight, idea: String? = nil) {
        if let idea, let drawn = offered(idea, on: h) {
            // Already open beside the page: the card just gets out of its way.
            guard showing?.id != drawn else { openMark = nil; return }
            return openShowMe(drawn)
        }
        let picture = h.figure.flatMap { ref in figurePNG(h).map { FigureWriter.Picture(ref: ref, png: $0) } }
        guard picture != nil || !h.wordless else { ShowMeStatus.shared.asked[record.id] = .failed(nil); return }
        showMe(Self.spot(h), picture: picture, idea: idea)
    }

    /// The figure already drawn for something Ask offered to show.
    private func offered(_ idea: String, on h: Highlight) -> String? {
        let id = FigureWriter.key(Self.spot(h), picture: h.figure, idea: idea)
        return showMes.contains { $0.id == id } ? id : nil
    }
    func isDrawing(_ idea: String, on h: Highlight) -> Bool {
        let id = FigureWriter.key(Self.spot(h), picture: h.figure, idea: idea)
        return coming.contains { $0.id == id }
    }

    /// Show Me for one contents entry and the sections under it, and nothing else.
    func showMe(entry id: Int) {
        guard let sections = sections(of: id) else { return }
        ask(.section, sections)
    }

    private func ask(_ what: FigureWriter.Asked, _ chunks: @escaping @Sendable () -> [Chunk]) {
        selection = nil
        openMark = nil
        if figureOpen { closeFigure() }
        call("clearSelection")
        pdfView?.clearSelection()
        ShowMeStatus.shared.asked[record.id] = .drawing
        let request = FigureWriter.Request(book: record.id, level: figureLevel, reader: figureReader, asked: what, chunks: chunks)
        Task(priority: .userInitiated) { await FigureWriter.shared.prepare(request) }
    }

    /// The text of a contents entry and the entries under it, cut into sections.
    private func sections(of id: Int) -> (@Sendable () -> [Chunk])? {
        guard let i = contents.firstIndex(where: { $0.id == id }) else { return nil }
        let e = contents[i], count = epub?.spine.count ?? pdf?.pageCount ?? 0
        let j = contents[(i + 1)...].firstIndex { $0.depth <= e.depth } ?? contents.count
        let next = j < contents.count ? contents[j] : nil
        let files = e.spine..<max(e.spine + 1, min(count, (next?.spine ?? count - 1) + 1))
        let ids = Set(contents[i..<j].map(\.id)), make = chunks(files), epub = self.epub
        return {
            let own = make().filter { c in c.passages.first.map { ids.contains($0.chapterKey) } ?? false }
            guard own.isEmpty, let epub else { return own }
            // A book's section inside its chapter's one file: from its heading to the next entry's.
            func place(_ e: ContentsEntry) -> Int {
                let t = epub.plainText(e.spine)
                switch e.target {
                case .id(let id): return t.ids[id] ?? 0
                case .text(let s): let r = t.text.range(of: s); return r.location == NSNotFound ? 0 : r.location
                default: return 0
                }
            }
            let from = (e.spine, place(e)), to = next.map { ($0.spine, place($0)) } ?? (Int.max, 0)
            return Chunk.cut(epub.passages(files).filter { ($0.spine, $0.start) >= from && ($0.spine, $0.start) < to })
        }
    }

    /// Show Me figures for the sections within reach of his place, once he has turned them on, pitched at his level now.
    private func writeFiguresAhead() {
        guard FigureWriter.on, currentEntry != figureEntry, let files = aheadFiles() else { return }
        figureEntry = currentEntry
        let pdf = self.pdf != nil, place = (spine, pdf ? 0 : offset), make = chunks(files)
        let request = FigureWriter.Request(book: record.id, level: figureLevel, reader: figureReader) {
            let all = make()
            // A PDF place is a page: the section he's in is the last to start on or before it.
            let k = all.lastIndex { c in c.passages.first.map { pdf ? $0.spine <= place.0 : ($0.spine, $0.start) <= place } ?? false } ?? 0
            return Array(FigureWriter.within(all, from: k))
        }
        Task(priority: .utility) { await FigureWriter.shared.prepare(request) }
    }

    // MARK: - Highlights

    /// What he just did, said at the page's foot for a moment: the meaning a highlight was given, or a copy.
    struct Said: Equatable {
        let id = UUID()
        let text: String
        var meaning: Meaning?
    }
    private(set) var said: Said?

    /// Each notice has its own time, so one that follows another closely isn't taken down with it.
    private func say(_ s: Said) {
        said = s
        Task { try? await Task.sleep(for: .seconds(1.4)); if said?.id == s.id { said = nil } }
    }

    /// The meaning last given, which Highlight (⌃⌘H) gives next, as Books' Highlight uses the last colour.
    /// Watched, so the selection bar names it and the Edit menu moves ⌃⌘H to it as soon as it changes.
    var lastMeaning: Meaning = UserDefaults.standard.string(forKey: "lastMeaning").flatMap(Meaning.init(rawValue:)) ?? .key {
        didSet { UserDefaults.standard.set(lastMeaning.rawValue, forKey: "lastMeaning") }
    }

    func mark(_ meaning: Meaning, openNote: Bool = false, ask: Bool = false) {
        guard let s = selection else { return }
        if figureOpen { closeFigure() }
        // Ask marks its words a Question on its own; he didn't pick that colour, so the next highlight keeps his.
        if !ask { lastMeaning = meaning }
        let first = s.spine ?? spine
        var h = Highlight(spine: first, start: s.start, end: s.end, endSpine: s.endSpine == first ? nil : s.endSpine,
                          text: s.text, meaning: meaning, prefix: s.prefix, suffix: s.suffix, figure: s.figure,
                          page: pdf == nil ? s.page ?? pageLabel : nil)
        // Words that run into a highlight join it, as in Books: one highlight over both, in the meaning just
        // picked. It keeps the earliest one's identity, so its Ask conversation and practice stay with it, and
        // every note. Words wholly inside a highlight of another meaning, or around one, don't: each keeps its own.
        let joined = marks.filter { Self.overlap($0, h) && !$0.holds(h) && !h.holds($0) }
        if let keep = joined.first {
            let all = joined + [h]
            let from = all.min { ($0.spine, $0.start) < ($1.spine, $1.start) }!
            let to = all.max { ($0.endSpine ?? $0.spine, $0.end) < ($1.endSpine ?? $1.spine, $1.end) }!
            h.id = keep.id
            h.created = keep.created
            (h.spine, h.start, h.prefix, h.page) = (from.spine, from.start, from.prefix, from.page ?? h.page)
            (h.end, h.suffix) = (to.end, to.suffix)
            let last = to.endSpine ?? to.spine
            h.endSpine = last == h.spine ? nil : last
            h.note = joined.map(\.note).filter { !$0.isEmpty }.joined(separator: "\n")
            h.figure = s.figure ?? joined.lazy.compactMap(\.figure).first
            for o in joined.dropFirst() { talks[h.id, default: []] += talks.removeValue(forKey: o.id) ?? [] }
            if joined.count > 1 { saveTalks() }
            h.text = longest(all)
            if let sel = pdfSelection(h) { h.text = pdfText(sel) }
        }
        // A joined highlight is found again on the page by its words, so in a book it waits for the page to read
        // out the joined words first.
        let lay = { [self] (h: Highlight) in
            marks.removeAll { m in joined.contains { $0.id == m.id } }
            marks.append(h)
            saveMarks()
        }
        if !joined.isEmpty, pdf == nil, let web {
            web.evaluateJavaScript("window.disce && disce.words(\(h.start), \(h.end))") { r, _ in
                var h = h
                if let t = r as? String, !t.isEmpty { h.text = t }
                lay(h)
            }
        } else { lay(h) }
        Sound.mark.play()
        logEvent(.highlighted, at: Position(spine: h.spine, offset: h.start), ref: h.id, ["meaning": meaning.rawValue, "text": h.text])
        selection = nil
        call("clearSelection")
        pdfView?.clearSelection()
        // The highlight says what it told the tutor, for a moment, unless a card opens on it and says so itself.
        if !openNote && !ask { say(Said(text: meaning.name, meaning: meaning)) }
        if openNote || ask {
            markRect = s.rect
            openMark = MarkRef(id: h.id)
            asking = ask
            if openNote, joined.isEmpty { noting = h.id }
        }
    }

    /// Two highlights share words: one starts before the other ends, in reading order. A figure highlighted itself
    /// shares none, so it is only ever the same as itself.
    static func overlap(_ a: Highlight, _ b: Highlight) -> Bool {
        a.wordless || b.wordless ? a.spine == b.spine && a.figure == b.figure :
        (a.spine, a.start) < (b.endSpine ?? b.spine, b.end) && (b.spine, b.start) < (a.endSpine ?? a.spine, a.end)
    }
    private func longest(_ all: [Highlight]) -> String { all.map(\.text).max { $0.count < $1.count } ?? "" }

    // MARK: - Ask

    /// Asks the book about the open card's passage. His question shows at once; the answer follows, resting on the
    /// book's words around it. False when it can't be asked yet, such as while another passage's answer is on its way.
    @discardableResult func ask(_ depth: Depth, _ question: String) -> Bool {
        guard let ref = openMark, let h = mark(ref.id), thinking == nil else { return false }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return false }
        // Tried again, a question that failed is asked in its own place.
        if let last = talks[h.id]?.last, last.failed, last.question == q, last.depth == depth { talks[h.id]?.removeLast() }
        let before = talks[h.id] ?? []
        talks[h.id, default: []].append(AskTurn(depth: depth, question: q))
        thinking = h.id
        let around = context(h)
        let outline = outline(at: h.spine)
        let index = searchIndex()
        let figure = figurePNG(h)
        Task {
            // The rest of the book, found on this Mac: what he has read before the text around his passage, and where
            // a later chapter takes the question up.
            var earlier: [Passage] = [], ahead: Passage?
            if let first = around.first, let last = around.last {
                let own = around.last { ($0.spine, $0.start) <= (h.spine, h.start) } ?? first
                (earlier, ahead) = await index.value.related(
                    to: h.wordless ? q : q + " " + h.text, from: Position(spine: first.spine, offset: first.start),
                    to: Position(spine: last.spine, offset: last.start), chapterKey: own.chapterKey, most: Grounding.askEarlier)
            }
            var t = await Gateway.shared.ask(depth, question: q, selected: h.wordless ? "" : h.text, around: around, earlier: earlier,
                                             outline: outline, before: before, figure: figure)
            t?.ahead = ahead.map { Signpost(chapter: $0.chapter, spine: $0.spine, offset: $0.start, page: $0.page) }
            thinking = nil
            guard var turns = talks[h.id], !turns.isEmpty else { return }
            // The answer fills in the question waiting for it, as the same turn: a new one put in its place came in after
            // the card had scrolled, and the question stayed low with the answer under the fold.
            var answered = t ?? AskTurn(depth: depth, question: q, failed: true)
            answered.id = turns[turns.count - 1].id
            turns[turns.count - 1] = answered
            talks[h.id] = turns
            saveTalks()
            guard let t else { return }
            let config = await Gateway.shared.config
            logEvent(.asked, at: Position(spine: h.spine, offset: h.start), ref: h.id,
                     ["depth": t.depth.rawValue, "question": q, "answer": t.answer, "quotes": t.cites.map(\.quote),
                      "beyond": t.beyond, "show": t.show ?? "", "earlier": earlier.map(Gateway.place), "ahead": t.ahead?.chapter ?? "",
                      "model": config.quick, "retention": config.retention])
        }
        return true
    }

    /// What he understood, in his own words, added to the passage's note. The conversation stays open.
    func keep(_ understood: String) {
        guard let ref = openMark, let h = mark(ref.id) else { return }
        let words = understood.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        setNote(h.id, h.note.isEmpty ? words : h.note + "\n" + words)
    }

    /// Goes to the book's words an answer rests on, and lights them there.
    func go(_ cite: Cite) {
        openMark = nil
        go(place: Position(spine: cite.spine, offset: cite.offset), spot: cite.quote)
    }

    /// Goes to where a later chapter takes his question up.
    func go(_ ahead: Signpost) {
        openMark = nil
        go(place: Position(spine: ahead.spine, offset: ahead.offset))
    }

    /// The book's chapters, one a line, the one holding `spine` marked with >: its shape, for Ask. A long contents
    /// keeps the chapters nearest that one.
    private func outline(at spine: Int) -> String {
        let top = contents.map(\.depth).min()
        let chapters = contents.filter { $0.depth == top && !SearchIndex.isApparatus($0.title) }
        guard chapters.count > 1 else { return "" }
        let here = chapters.lastIndex { $0.spine <= spine } ?? 0
        func line(_ i: Int) -> String {
            (i == here ? "> " : "  ") + (chapters[i].number.map { "\($0). " } ?? "") + chapters[i].title
        }
        var lo = here, hi = here, size = line(here).count
        while true {
            let grew = size
            if hi + 1 < chapters.count, size + line(hi + 1).count < Grounding.askOutline { hi += 1; size += line(hi).count + 1 }
            if lo > 0, size + line(lo - 1).count < Grounding.askOutline { lo -= 1; size += line(lo).count + 1 }
            if size == grew { break }
        }
        return (lo...hi).map(line).joined(separator: "\n")
    }

    /// The book around a passage, all Ask sends: the paragraphs of its own chapter file nearest it, or for a PDF the
    /// pages nearest its page.
    private func context(_ h: Highlight) -> [Passage] {
        if let epub {
            let all = epub.passages(h.spine..<(h.spine + 1))
            return Grounding.around(all, at: all.lastIndex { $0.start <= h.start } ?? 0)
        }
        guard let pdf else { return [] }
        let all = pdfPassages(pdf, title: record.title, pages: max(0, h.spine - 2)..<(h.spine + 3))
        return Grounding.around(all, at: all.firstIndex { $0.spine >= h.spine } ?? 0)
    }

    func mark(_ id: UUID) -> Highlight? { marks.first { $0.id == id } }

    func recolor(_ id: UUID, _ meaning: Meaning) {
        guard let i = marks.firstIndex(where: { $0.id == id }) else { return }
        guard marks[i].meaning != meaning else { return }
        marks[i].meaning = meaning
        saveMarks()
        Sound.latch.play()
        logEvent(.recolored, at: Position(spine: marks[i].spine, offset: marks[i].start), ref: id, ["meaning": meaning.rawValue])
    }

    func setNote(_ id: UUID, _ note: String) {
        guard let i = marks.firstIndex(where: { $0.id == id }), marks[i].note != note else { return }
        // The page marks a highlight with a note, so it is drawn again only when the first word arrives or the last goes.
        let marker = marks[i].note.isEmpty != note.isEmpty
        marks[i].note = note
        saveMarks(redraw: false)
        guard marker else { return }
        call("highlights", marksJSON)
        drawPDFMarks()
        if !note.isEmpty { bringInNoteMark(id) } else if noteArrival?.id == id { noteArrival = nil }
    }

    /// A note's mark growing into a PDF page's margin. The page paints its marks itself, whole, so this one is drawn
    /// over the page while it grows and the page paints it once it has.
    struct NoteArrival: Equatable {
        let id: UUID
        let rect: CGRect
        let color: Color
    }
    private(set) var noteArrival: NoteArrival?

    private func bringInNoteMark(_ id: UUID) {
        guard let mark = pdfMarks[id]?.last as? MarkAnnotation, mark.shape == .marker, let page = mark.page else { return }
        let arrival = NoteArrival(id: id, rect: pdfRect(mark.bounds, on: page), color: Color(nsColor: mark.color))
        mark.waits = true
        noteArrival = arrival
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            mark.waits = false
            (pdfView as? PagedPDFView)?.repaint()
            // PDFKit paints a moment later; the two lie on each other until it has.
            try? await Task.sleep(for: .milliseconds(250))
            if noteArrival == arrival { noteArrival = nil }
        }
    }

    /// The page a highlight is on, as the list shows it: a PDF page's own label, or the printed page a book's words
    /// were on, as the page's foot shows them.
    func page(of h: Highlight) -> String? {
        guard pdf != nil else { return h.page }
        return pageLabels.indices.contains(h.spine) ? pageLabels[h.spine] : nil
    }

    func remove(_ id: UUID) {
        removed = mark(id)
        if let h = removed { logEvent(.unhighlighted, at: Position(spine: h.spine, offset: h.start), ref: id) }
        marks.removeAll { $0.id == id }
        openMark = nil
        saveMarks()
        let gone = removed?.id
        Task { try? await Task.sleep(for: .seconds(5)); if removed?.id == gone { removed = nil } }
        // Edit › Undo (⌘Z) brings it back too, after the notice has gone.
        if let h = removed { offerUndo("Remove Highlight") { $0.restore(h) } }
    }

    /// Puts `undo` on Edit › Undo (⌘Z). The page and the sidebar each answer ⌘Z with their own undo manager (a web
    /// view keeps one of its own), so it goes on each.
    private func offerUndo(_ name: String, _ undo: @escaping (ReaderModel) -> Void) {
        guard let page = (web ?? pdfView) else { return }
        let managers = [page.undoManager, page.window?.undoManager].compactMap { $0 }
        for (i, m) in managers.enumerated() where !managers[..<i].contains(where: { $0 === m }) {
            m.registerUndo(withTarget: self, handler: undo)
            m.setActionName(name)
        }
    }

    func undoRemove() {
        if let h = removed { restore(h) }
    }

    private func restore(_ h: Highlight) {
        if removed?.id == h.id { removed = nil }
        guard !marks.contains(where: { $0.id == h.id }) else { return }
        marks.append(h)
        saveMarks()
        logEvent(.highlighted, at: Position(spine: h.spine, offset: h.start), ref: h.id, ["meaning": h.meaning.rawValue, "text": h.text])
    }

    /// Goes to a highlight's words and opens its card there.
    func go(mark h: Highlight) {
        practicing = false; digging = false; focus = nil
        back = Position(spine: spine, offset: offset)
        backLabel = pageLabel
        jumped = true
        if let pdfView {
            if h.wordless {
                guard let page = pdf?.page(at: h.spine), let area = Self.pdfArea(h) else { return }
                pdfView.go(to: area.insetBy(dx: 0, dy: -20), on: page)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    markRect = pdfRect(area, on: page)
                    openMark = MarkRef(id: h.id)
                }
                return
            }
            guard let sel = pdfSelection(h) else { return }
            pdfView.go(to: sel)
            // Once the page has moved, so the card grows out of the words where they now are.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                markRect = pdfMarks[h.id]?.first.map(pdfRect) ?? pdfRect(sel)
                openMark = MarkRef(id: h.id)
            }
            return
        }
        pendingMark = h.id
        let t = Target.anchor(h.id.uuidString, h.start)
        if h.spine == spine { call("goTo", js(t)); revealPending() } else { load(h.spine, t) }
    }

    // MARK: - Bookmarks

    var currentBookmark: Bookmark? {
        bookmarks.first { b in
            guard b.spine == spine else { return false }
            return pdf != nil || (b.offset >= offset && b.offset < max(pageEnd, offset + 1))
        }
    }

    /// ⌘D and the ribbon: marks this page, or unmarks it.
    func toggleBookmark() {
        if let b = currentBookmark { return removeBookmark(b.id) }
        let b = Bookmark(spine: spine, offset: pdf == nil ? offset : 0, page: pageLabel, chapter: chapterTitle,
                         quote: pdf == nil ? placeQuote : nil, prefix: pdf == nil ? placePrefix : nil)
        bookmarks.append(b)
        Sound.pin.play()
        logEvent(.bookmarked, at: Position(spine: b.spine, offset: b.offset), ref: b.id)
        bookmarks.sort { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
        saveBookmarks()
    }

    /// Removes a bookmark, with ⌘Z to put it back: one on a page far from here is otherwise lost to a slip.
    func removeBookmark(_ id: UUID) {
        guard let b = bookmarks.first(where: { $0.id == id }) else { return }
        logEvent(.unbookmarked, at: Position(spine: b.spine, offset: b.offset), ref: id)
        bookmarks.removeAll { $0.id == id }
        saveBookmarks()
        offerUndo("Remove Bookmark") { m in
            guard !m.bookmarks.contains(where: { $0.id == b.id }) else { return }
            m.bookmarks.append(b)
            m.bookmarks.sort { ($0.spine, $0.offset) < ($1.spine, $1.offset) }
            m.saveBookmarks()
            m.logEvent(.bookmarked, at: Position(spine: b.spine, offset: b.offset), ref: b.id)
        }
    }

    func go(bookmark b: Bookmark) {
        practicing = false; digging = false; focus = nil; openMark = nil
        back = Position(spine: spine, offset: pdf == nil ? offset : page)
        backLabel = pageLabel
        jumped = true
        if let pdfView, let p = pdf?.page(at: b.spine) {
            pdfView.go(to: p)
        } else if b.spine == spine {
            call("goTo", js(.anchor(b.id.uuidString, b.offset)))
        } else {
            load(b.spine, .anchor(b.id.uuidString, b.offset))
        }
    }

    /// Goes to a place from outside the book, such as a practice card's \u{201C}Open in Book\u{201D}. With `spot` (the
    /// card's words, from its citation), those words light up there for a moment.
    func go(place p: Position, spot: String? = nil) {
        back = Position(spine: spine, offset: pdf == nil ? offset : page)
        backLabel = pageLabel
        jumped = true
        if let pdfView, let pg = pdf?.page(at: p.spine) {
            guard let spot, let sel = Self.selection(spot, near: p.offset, on: pg) else { pdfView.go(to: pg); return }
            pdfView.go(to: sel)
            spotlight(sel, in: pdfView)
        } else if let spot {
            if p.spine == spine { call("spot", p.offset, spot) } else { load(p.spine, .offset(p.offset)); pendingSpot = (p.offset, spot) }
        } else if p.spine == spine {
            call("goTo", js(.offset(p.offset)))
        } else {
            load(p.spine, .offset(p.offset))
        }
    }

    @ObservationIgnored private var pendingMark: UUID?
    private func revealPending() {
        guard let id = pendingMark else { return }
        pendingMark = nil
        // The page reports where the words landed, so the card grows out of them.
        call("reveal", id.uuidString)
    }

    // MARK: - Search

    func beginSearch() {
        if !searching { searchJumped = false }
        searching = true
        searchRequest += 1
    }

    func endSearch() {
        searching = false
        query = ""
    }

    /// The book's saved full-text index, opened off the main thread when the book opens
    /// (and built first, for a book imported before indexes were saved).
    private func searchIndex() -> Task<SearchIndex, Never> {
        if let index { return index }
        let url = library.indexURL(record)
        let t: Task<SearchIndex, Never>
        if let epub {
            t = Task.detached(priority: .userInitiated) { SearchIndex(at: url) { epub.passages() } }
        } else {
            let file = library.fileURL(record), title = record.title
            t = Task.detached(priority: .userInitiated) {
                SearchIndex(at: url) { PDFDocument(url: file).map { pdfPassages($0, title: title) } ?? [] }
            }
        }
        index = t
        return t
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        currentHit = nil
        searchTask?.cancel()
        call("clearFind")
        pdfView?.highlightedSelections = nil
        if let epub {
            pageJump = epub.pageJump(q)
        } else if pdf != nil {
            pageJump = pageLabels.indices.first { !q.isEmpty && pageLabels[$0]?.lowercased() == q.lowercased() }
                .map { PageJump(label: pageLabels[$0] ?? q, spine: $0, target: .start) }
        }
        guard q.count >= 2 else { hits = []; correction = nil; searched = q; return }
        let raw = query, index = searchIndex()
        searchTask = Task {
            let r = await index.value.search(raw)
            guard !Task.isCancelled, raw == query else { return }
            hits = r.hits
            correction = r.correction
            searched = q
        }
    }

    /// The first jump of a search remembers where you were reading, so Back returns there.
    private func markSearchStart() {
        guard !searchJumped else { return }
        searchJumped = true
        logEvent(.searched, ["query": query.trimmingCharacters(in: .whitespaces)])
        back = Position(spine: spine, offset: pdf == nil ? offset : page)
        backLabel = pageLabel
        jumped = true
    }

    /// A card's words on a PDF page: found word for word near the card's offset, or, when the PDF breaks a word
    /// across lines differently from the card, its first words.
    private static func selection(_ words: String, near offset: Int, on page: PDFPage) -> PDFSelection? {
        guard let text = page.string else { return nil }
        if let r = Grounding.locate(words, in: text) { return page.selection(for: r) }
        let head = words.split(separator: " ").prefix(6).joined(separator: " ")
        guard let r = Grounding.locate(head, in: text) else { return nil }
        let end = min((text as NSString).length, r.location + (words as NSString).length)
        return page.selection(for: NSRange(location: r.location, length: end - r.location))
    }

    /// The same yellow wash as in an EPUB: in, held, then faded out in steps, since PDFKit draws it without animating.
    private func spotlight(_ sel: PDFSelection, in view: PDFView) {
        spotTask?.cancel()
        spotTask = Task { @MainActor [weak view] in
            func wash(_ a: Double) {
                sel.color = NSColor(srgbRed: 1, green: 204 / 255, blue: 0, alpha: a)
                view?.highlightedSelections = a > 0 ? [sel] : nil
            }
            for k in 1...4 { wash(0.4 * Double(k) / 4); try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(1400))
            for k in stride(from: 11, through: 0, by: -1) {
                guard !Task.isCancelled else { return }
                wash(0.4 * Double(k) / 12); try? await Task.sleep(for: .milliseconds(75))
            }
        }
    }

    func go(hit h: SearchHit) {
        practicing = false; digging = false; focus = nil
        markSearchStart()
        jumped = true
        currentHit = h.id
        if let pdfView {
            if let sel = pdf?.page(at: h.spine)?.selection(for: h.range) {
                // The same orange as the find mark in an EPUB, not the grey of a text selection.
                sel.color = NSColor(srgbRed: 1, green: 149 / 255, blue: 0, alpha: 0.45)
                pdfView.highlightedSelections = [sel]
                pdfView.go(to: sel)
            }
            return
        }
        guard let pattern = EPUBBook.searchPattern(h.match) else { return }
        if h.spine == spine {
            call("find", pattern, h.occurrence)
        } else {
            load(h.spine, .start)
            pendingFind = (pattern, h.occurrence)
        }
    }

    /// ⌘G and ⇧⌘G, or Return in the field: the next or previous match, wrapping round.
    func nextHit(_ d: Int) {
        guard !hits.isEmpty else { if let pageJump { go(jump: pageJump) }; return }
        let i = currentHit.flatMap { c in hits.firstIndex { $0.id == c } }.map { ($0 + d + hits.count) % hits.count } ?? 0
        go(hit: hits[i])
    }

    func go(jump j: PageJump) {
        practicing = false; digging = false; focus = nil
        markSearchStart()
        jumped = true
        if let pdfView, let p = pdf?.page(at: j.spine) {
            pdfView.go(to: p)
        } else if j.spine == spine {
            call("goTo", js(j.target))
        } else {
            load(j.spine, j.target)
        }
    }

    // MARK: - Reading time and the event log

    @ObservationIgnored private let log = EventLog.shared
    @ObservationIgnored private var clock = ReadingClock()
    @ObservationIgnored private var spellFrom: Position?
    @ObservationIgnored private var spellTo: Position?
    @ObservationIgnored private var windowActive = false
    /// Looks every few seconds for him at the Mac while the book is in front, so a long page still counts.
    @ObservationIgnored private var presence: Timer?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var opened = false
    /// The next page report comes from a jump (contents, search, a link, Back), not from reading on.
    /// True at first, so opening a book never counts as finishing a section.
    @ObservationIgnored private var jumped = true {
        // A jump ends the spell of reading where he was: the pages between here and there weren't read, and
        // practice asks only about what was. The next page report starts a new spell at the place jumped to.
        didSet {
            if jumped, !oldValue, windowActive, !closed, let s = clock.stop(.now) { logSpell(s) }
            // What comes after a jump is a new stretch: the pages skipped weren't read.
            if jumped, !oldValue { stretchFrom = nil; stretchSeconds = 0 }
        }
    }

    private var here: Position { Position(spine: spine, offset: pdf == nil ? offset : 0) }

    private func logEvent(_ kind: EventLog.Kind, at p: Position? = nil, ref: UUID? = nil, _ data: [String: Any] = [:]) {
        log.add(kind, book: record.id, at: p ?? here, ref: ref?.uuidString, data: data)
    }

    /// The page moved, or he touched the Mac at `t`: the reading clock ticks, and a spell that ended while the
    /// reader was away is logged.
    private func moved(at t: Date = .now) {
        // Practice over the page isn't reading it: otherwise sitting in practice would count as reading the page
        // beneath, and a chapter set aside would seem read again.
        guard windowActive, !closed, !covered else { return }
        if let s = clock.tick(t) { logSpell(s) }
        if clock.spell?.seconds == 0 { spellFrom = here }
        spellTo = here
        if stretchFrom == nil { stretchFrom = here }
    }

    /// The time since his last mouse, trackpad or key event anywhere on the Mac. Only the number is read.
    private static var sinceInput: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Ends the spell under way here and starts the next, so what was just read is in the log and judged on its own.
    private func settle() {
        guard windowActive, !closed, let s = clock.stop(.now) else { return }
        logSpell(s)
        moved()
    }

    private func logSpell(_ s: ReadingClock.Spell) {
        guard s.seconds >= 1, let from = spellFrom, let to = spellTo else { return }
        let spell = spell(from, to, s)
        // Only reading counts towards a check: pages turned faster than anyone reads them don't.
        if Reading.read(spell, pdf: pdf != nil) { stretchSeconds += s.seconds }
        var data: [String: Any] = ["to": [to.spine, to.offset]]
        if let chars = spell.chars { data["chars"] = chars }
        // Kept only once it's in the log, and as the log now gives it back, so what's kept and what's reloaded agree.
        if log.add(.read, book: record.id, at: from, seconds: s.seconds.rounded(), data: data, time: s.start) {
            rereads?.read(Reading.Spell(from: from, to: to, seconds: s.seconds.rounded(), at: s.start, chars: spell.chars))
        }
        offerAgain()
    }

    /// A spell as practice judges it. A PDF's carries the characters on its pages, so its pace is read against the
    /// words there, as a book's is, not against a page count.
    private func spell(_ from: Position, _ to: Position, _ s: ReadingClock.Spell) -> Reading.Spell {
        let chars = pdf.map { doc in (from.spine...max(from.spine, to.spine)).reduce(0) { $0 + (doc.page(at: $1)?.string?.count ?? 0) } }
        return Reading.Spell(from: from, to: to, seconds: s.seconds, at: s.start, chars: chars)
    }

    /// The window came to the front (the clock starts, as the page in view is being read) or went to the back.
    func setActive(_ on: Bool) {
        guard on != windowActive, !closed else { return }
        if on {
            // Opened means read: a window macOS restores behind others isn't logged until it comes to the front.
            if !opened { opened = true; lookBack(); logEvent(.opened) }
            windowActive = true
            moved()
            // Back at the book after the connection failed: Show Me goes on from here.
            if ShowMeStatus.shared.stop.map({ $0.passing && $0.at.timeIntervalSinceNow < -60 }) == true { figureEntry = .none; writeFiguresAhead() }
            presence = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    let idle = Self.sinceInput
                    // Seen at the Mac since the last look: he was there then, whether or not the page moved.
                    if idle < 10 { self?.moved(at: .now - idle) }
                }
            }
        } else {
            presence?.invalidate()
            presence = nil
            if let s = clock.stop(.now) { logSpell(s) }
            windowActive = false
        }
    }

    /// The window closed or the app quit.
    func close() {
        guard !closed else { return }
        // At once, not through the writer, which may be busy with this book's work.
        figureReader.close()
        ShowMeStatus.shared.asked[record.id] = nil
        madeStage?.end()
        setActive(false)
        if opened { logEvent(.closed) }
        closed = true
    }

    /// Reading on from one contents entry into the very next one finishes the first.
    private func noteSectionEnd(from before: Int?) {
        defer { jumped = false }
        if !jumped, !holes.isEmpty, let i = contents.firstIndex(where: { $0.id == before }),
           let j = contents.firstIndex(where: { $0.id == currentEntry }), let done = RabbitHole.finished(i, j, depths: contents.map(\.depth)) {
            holesTitle = contents[done].title
            holesDue = true
        }
        guard !jumped, let before, let now = currentEntry, now != before,
              let i = contents.firstIndex(where: { $0.id == before }), i + 1 < contents.count, contents[i + 1].id == now else { return }
        logEvent(.finishedSection, ["entry": before, "title": contents[i].title])
        // What was just read goes in the log now, so the checks below judge it with the rest.
        settle()
        // Reading on past a chapter's last page brings practice in over the book, opening on that chapter's check,
        // once per chapter, if it has ideas to check and he really read most of them (dueCheck says).
        if let r = chapter(at: i), r.end == i + 1, dueCheck()?.entry == contents[r.start].id { return startPractice() }
        // Any other section read to its end: a one-question check on it is offered, not forced, at most every ten
        // minutes and only after two minutes of real reading. A shorter section joins the next one's check.
        if let from = stretchFrom, Date.now.timeIntervalSince(lastCheck) >= Self.checkGap,
           stretchSeconds >= Self.checkReading {
            offer(Practice.Stretch(from: from, to: here, pdf: pdf != nil))
        }
    }

    // MARK: - Section checks

    static let checkGap: TimeInterval = 600
    static let checkReading: TimeInterval = 120
    /// Where the reading since the last check began, and how long he has really read since.
    @ObservationIgnored private var stretchFrom: Position?
    @ObservationIgnored private var stretchSeconds: TimeInterval = 0
    @ObservationIgnored private var lastCheck = Date.distantPast
    /// The chapters set aside here with questions still to ask again, and which he has reread: read from the log
    /// once, then kept up as he reads, so turning a page reads no events.
    @ObservationIgnored private var rereads: EventLog.Rereads?
    /// A stretch just read that has ideas to ask about: a quiet invitation at the page's foot.
    private(set) var invite: Practice.Stretch?
    /// The stretch practice is open on; nil for the day's practice.
    private(set) var focus: Practice.Stretch?

    private func offer(_ s: Practice.Stretch) {
        // The questions he went back to the book for stay offered over a check on what he just read.
        guard !covered, invite?.again != true, ConceptWriter.concepts(ConceptWriter.shared.folder, book: record.id)
            .contains(where: { s.contains(Position(spine: $0.spine, offset: $0.offset)) }) else { return }
        withAnimation(.smooth(duration: 0.3)) { invite = s }
    }

    /// A chapter here was set aside, and real reading since has passed over passages he missed there: the page's foot
    /// offers to ask those questions again. Put off, they come first in his next practice. An offer stays until he
    /// takes it or puts it off: its questions are asked only in this book's practice, which takes it down.
    /// Modeled in tla/ReadAgainOffer.tla.
    private func offerAgain() {
        guard !covered, invite?.again != true, Date.now.timeIntervalSince(lastCheck) >= Self.checkGap else { return }
        // Read again from the log only when an answer or a chapter set aside has been logged since, in any book.
        if rereads?.practiced != log.practiced { rereads = EventLog.Rereads(log, book: record.id, pdf: pdf != nil) }
        guard let rereads, !rereads.asides.isEmpty else { return }
        let due = rereads.due(nil)
        // The questions come once he has read past the passage, not when he stops: a passage the spell under way has
        // just passed over sends the spell to the log first, judged on its own, and logging it makes the offer. An
        // offer on the spell unlogged could find nothing to ask: paging on fast after it would make the whole spell
        // a skim, and practice reads what's reread from the log.
        if let s = clock.spell, let from = spellFrom, let to = spellTo, rereads.due(spell(from, to, s)).count > due.count {
            return settle()
        }
        guard let from = due.first, let to = due.last else { return }
        withAnimation(.smooth(duration: 0.3)) { invite = Practice.Stretch(from: from, to: to, pdf: pdf != nil, again: true) }
    }

    /// Back after a day away, partway through a section: one question on what he read last, before reading on.
    private func lookBack() {
        guard let last = log.reads(book: record.id).last, Date.now.timeIntervalSince(last.at) >= 86_400 else { return }
        offer(Practice.Stretch(from: last.from, to: last.to, pdf: pdf != nil, latest: true))
    }

    /// Later: the stretch stays his, and waits for the chapter's end or the next day.
    func declineCheck() {
        lastCheck = .now
        withAnimation(.smooth(duration: 0.25)) { invite = nil }
    }

    func acceptCheck() {
        guard let s = invite else { return }
        // The spell so far goes in the log first, so practice counts the stretch as read.
        if let spell = clock.stop(.now) { logSpell(spell) }
        lastCheck = .now
        stretchFrom = nil
        stretchSeconds = 0
        invite = nil
        focus = s
        startPractice()
    }

    // MARK: - Saved for later

    /// What he saved to look into and hasn't yet, oldest first.
    private(set) var holes: [RabbitHole] = []
    /// He has read to a section's end since: the page's foot offers them until he takes it or puts it off.
    private(set) var holesDue = false
    /// What he just finished.
    private(set) var holesTitle = ""
    /// He is among them, over the page.
    private(set) var digging = false
    /// Words were just saved: the page's foot says so for a moment.
    private(set) var savedLater = 0
    /// Something is over the page, so he isn't reading it.
    var covered: Bool { practicing || digging }
    /// A check on what he just read comes first: it is about the book.
    var offersHoles: Bool { holesDue && !holes.isEmpty && !covered && invite == nil }

    func saveForLater(_ s: PageSelection) {
        let first = s.spine ?? spine
        saveForLater(Highlight(spine: first, start: s.start, end: s.end, endSpine: s.endSpine == first ? nil : s.endSpine, text: s.text,
                               meaning: .key, prefix: s.prefix, suffix: s.suffix, figure: s.figure, page: pdf == nil ? s.page ?? pageLabel : nil))
        selection = nil
        call("clearSelection")
        pdfView?.clearSelection()
    }

    /// Saves the words and nothing more: no card opens, no mark stays on the page to pull him back, and nothing is
    /// asked of a model until he comes back to them.
    func saveForLater(_ h: Highlight) {
        openMark = nil
        savedLater += 1
        guard !holes.contains(where: { ($0.at.spine, $0.at.start, $0.at.end) == (h.spine, h.start, h.end) }) else { return }
        holes.append(RabbitHole(at: h))
        saveHoles()
    }

    func openHoles() {
        guard !covered, !holes.isEmpty else { return }
        if holesTitle.isEmpty || endAt != nil { holesTitle = record.title }
        if let s = clock.stop(.now) { logSpell(s) }
        selection = nil
        openMark = nil
        showing = nil
        digging = true
        // The question each leaves open, written now that he has come to them; his saved words stand until it is.
        guard ModelConfig.hasKey else { return }
        for h in holes where h.question == nil {
            let around = context(h.at)
            Task {
                guard let q = await Gateway.shared.wonder(h.at.text, around: around), let i = holes.firstIndex(where: { $0.id == h.id }) else { return }
                withAnimation(.easeOut(duration: 0.2)) { holes[i].question = q }
                saveHoles()
            }
        }
    }

    /// Back to the page, or put off: what's left waits for the next section's end.
    func closeHoles() {
        let was = digging
        digging = false
        holesDue = false
        if was { moved() }
    }

    func forget(_ id: UUID) {
        holes.removeAll { $0.id == id }
        saveHoles()
    }

    /// His guess at one, or what he asks after it.
    func look(into id: UUID, _ words: String) {
        guard let i = holes.firstIndex(where: { $0.id == id }) else { return }
        // Tried again, what failed is asked in its own place.
        if holes[i].turns.last?.failed == true { holes[i].turns.removeLast() }
        let hole = holes[i], around = context(hole.at)
        let asked = AskTurn(depth: .question, question: words)
        holes[i].turns.append(asked)
        Task {
            var t = await Gateway.shared.dig(hole, words, around: around)
            t.id = asked.id
            guard let i = holes.firstIndex(where: { $0.id == id }), !holes[i].turns.isEmpty else { return }
            holes[i].turns[holes[i].turns.count - 1] = t
            saveHoles()
        }
    }

    /// What he found, in his words, becomes the note on the words that sent him looking, and practice on the chapter
    /// can use it as it does any note.
    func keepFound(_ id: UUID, _ found: String) {
        guard let h = holes.first(where: { $0.id == id })?.at else { return }
        if let on = mark(h.id) ?? marks.first(where: { Self.overlap($0, h) && !$0.holds(h) && !h.holds($0) }) {
            setNote(on.id, on.note.isEmpty ? found : on.note + "\n" + found)
        } else {
            marks.append(h)
            saveMarks()
            logEvent(.highlighted, at: Position(spine: h.spine, offset: h.start), ref: h.id, ["meaning": h.meaning.rawValue, "text": h.text])
            setNote(h.id, found)
        }
        forget(id)
    }

    // MARK: - Practice

    @ObservationIgnored private lazy var boxes: [BoxedIdea] = epub?.boxes() ?? []

    /// The chapter (a numbered contents entry) holding contents row `i`, and the row where it ends.
    private func chapter(at i: Int) -> (start: Int, end: Int)? {
        guard contents.indices.contains(i), let s = contents[...i].lastIndex(where: { $0.number != nil && !$0.detected }) else { return nil }
        let d = contents[s].depth
        return (s, contents[(s + 1)...].firstIndex { !$0.detected && $0.depth <= d } ?? contents.count)
    }

    /// Whether a spine falls in the chapter running from contents row `r.start` to `r.end`.
    private func inside(_ r: (start: Int, end: Int)) -> (Int) -> Bool {
        let a = contents[r.start].spine
        let b = r.end < contents.count ? contents[r.end].spine : Int.max
        return { s in s >= a && (b > a ? s < b : s == a) }
    }

    /// The chapter's own key ideas: the author's boxed principles and the words marked Key Idea in it.
    private func ideas(_ r: (start: Int, end: Int)) -> [Card] {
        let inside = inside(r)
        return Deck.cards(book: record.id, boxes: boxes.filter { inside($0.spine) },
                          highlights: marks.filter { inside($0.spine) && $0.meaning == .key }) { _ in "" }
    }

    /// Of a chapter's ideas, at least this share must be in pages he really read before its check is asked:
    /// a chapter paged through to its end isn't one he can recall.
    static let checkRead = 0.75

    /// The chapter he most recently read to its end and hasn't checked yet, if it has ideas and he really read most
    /// of them: practice opens on it. It has something to check when it has key ideas to tick off, or two ideas
    /// he read to put together.
    func dueCheck() -> ChapterCheck? {
        let concepts = ConceptWriter.concepts(ConceptWriter.shared.folder, book: record.id)
        let read = Reading(log.reads(book: record.id), pdf: pdf != nil)
        let events = log.events(book: record.id, kinds: [.recalled, .finishedSection])
        func entry(_ e: EventLog.Event) -> Int? {
            guard let d = e.data?.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            return o["entry"] as? Int
        }
        let checked = Set(events.filter { $0.kind == EventLog.Kind.recalled.rawValue }.compactMap(entry))
        for e in events.reversed() where e.kind == EventLog.Kind.finishedSection.rawValue {
            guard let id = entry(e), let i = contents.firstIndex(where: { $0.id == id }), let r = chapter(at: i), r.end == i + 1,
                  !checked.contains(contents[r.start].id) else { continue }
            let ideas = ideas(r), inside = inside(r)
            // What practice asks about in the chapter: its concepts, its Key Ideas, and the boxes no concept states.
            let all = Deck.concepts(book: record.id, concepts.filter { inside($0.spine) }, besides: ideas)
            let had = all.filter { read.has($0.position) }
            if !all.isEmpty, Double(had.count) >= Self.checkRead * Double(all.count), !ideas.isEmpty || had.count >= 2 {
                return ChapterCheck(entry: contents[r.start].id, title: contents[r.start].title, ideas: ideas, read: had)
            }
        }
        return nil
    }

    /// The day's practice, over this book's own window. It opens on a chapter's check when one is due.
    private(set) var practicing = false

    /// The chapter or section practice was asked to go over; nil for the day's practice.
    private(set) var drill: Practice.Drill?

    /// Practice on one contents entry, now.
    func practise(entry id: Int) {
        guard !practicing, let d = drill(for: id) else { return }
        startPractice(d)
    }

    /// The chapter he is in, else the section.
    var chapterEntry: Int? {
        guard let i = currentEntry.flatMap({ id in contents.firstIndex { $0.id == id } }) else { return nil }
        return contents[chapter(at: i)?.start ?? i].id
    }

    func drill(for id: Int) -> Practice.Drill? {
        guard let i = contents.firstIndex(where: { $0.id == id }), let sections = sections(of: id) else { return nil }
        let j = contents[(i + 1)...].firstIndex { $0.depth <= contents[i].depth }
        let last = j.map { max(contents[i].spine, contents[$0].spine) } ?? Int.max
        // What he asked, said and noted there: questions put to him now go for what he was unsure of.
        var his: [String] = []
        for h in marks where h.spine >= contents[i].spine && h.spine <= last {
            let words = squash(h.text).prefix(160)
            if h.meaning == .question { his.append("Marked as a question: \(words)") }
            for t in talks[h.id] ?? [] where [.question, .check].contains(t.depth) && !t.failed {
                his.append("\(t.depth == .check ? "Said he understood" : "Asked"), about \u{201C}\(words)\u{201D}: \(squash(t.question).prefix(300))")
            }
            if !h.note.isEmpty { his.append("Noted on \u{201C}\(words)\u{201D}: \(squash(h.note).prefix(300))") }
        }
        return Practice.Drill(entry: id, title: contents[i].title, his: String(his.joined(separator: "\n").suffix(2_500)), chunks: sections)
    }

    func startPractice(_ drill: Practice.Drill? = nil) {
        guard !covered else { return }
        self.drill = drill
        // The reading so far goes in the log; the clock waits until the page is back.
        if let s = clock.stop(.now) { logSpell(s) }
        invite = nil
        Practice.pending = nil
        selection = nil
        openMark = nil
        showing = nil
        practicing = true
    }

    func closePractice() { practicing = false; focus = nil; moved() }

    /// The page falls back behind a takeover as it frosts over, and comes forward again as it clears.
    var receded = false

    /// The numbered chapter a place falls in, for grouping its ideas.
    func chapterTitle(at p: Position) -> String {
        contents.last { $0.number != nil && !$0.detected && $0.spine <= p.spine }?.title
            ?? contents.last { !$0.detected && $0.spine <= p.spine }?.title ?? record.title
    }

    /// A chapter's check, finished: the recall is logged, with the connecting case he answered, and each idea is
    /// rated by whether his words had it. The case moves no idea: it is about the two together.
    func recordCheck(_ c: ChapterCheck, words: String, got: Set<String>, connected: Connected? = nil) {
        var data: [String: Any] = ["entry": c.entry, "title": c.title, "text": words, "ideas": c.ideas.count, "got": got.count]
        if let connected { data["connect"] = connected.logged }
        logEvent(.recalled, data)
        // He ticks whether his own words had each idea, not whether he had the book's terms.
        for card in c.ideas { Practice.shared.record(card, got.contains(card.id) ? .partly : .missed) }
    }

    // MARK: - Look Up and Copy

    func lookUp(_ text: String, at r: CGRect) {
        logEvent(.lookedUp, ["text": text])
        if let web {
            web.showDefinition(for: NSAttributedString(string: text), at: NSPoint(x: r.minX, y: r.maxY))
        } else if let v = pdfView {
            v.showDefinition(for: NSAttributedString(string: text), at: NSPoint(x: r.minX, y: v.isFlipped ? r.maxY : v.bounds.height - r.maxY))
        }
    }

    // MARK: - PDF highlights and selection

    /// Each highlight's marks on the PDF's pages, kept so a redraw can take them off again. They live only in the
    /// open document; the file on disk is never written.
    @ObservationIgnored private var pdfMarks: [UUID: [PDFAnnotation]] = [:]

    func pdfSelection(_ h: Highlight) -> PDFSelection? {
        guard let pdf, let a = pdf.page(at: h.spine), let b = pdf.page(at: h.endSpine ?? h.spine), h.end > h.start || a != b else { return nil }
        return pdf.selection(from: a, atCharacterIndex: h.start, to: b, atCharacterIndex: max(h.end - 1, 0))
    }

    /// A selection's box in the page layer's coordinates (top-left origin, the same box as the PDF view).
    func pdfRect(_ sel: PDFSelection) -> CGRect {
        guard let v = pdfView else { return .zero }
        let r = sel.pages.map { v.convert(sel.bounds(for: $0), from: $0) }.reduce(CGRect.null) { $0.union($1) }
        guard !r.isNull else { return .zero }
        return v.isFlipped ? r : CGRect(x: r.minX, y: v.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    /// One drawn line of a highlight, in the page layer's coordinates.
    func pdfRect(_ a: PDFAnnotation) -> CGRect {
        guard let page = a.page else { return .zero }
        return pdfRect(a.bounds, on: page)
    }

    /// A box on a page, in the page layer's coordinates.
    func pdfRect(_ r: CGRect, on page: PDFPage) -> CGRect {
        guard let v = pdfView else { return .zero }
        let r = v.convert(r, from: page)
        return v.isFlipped ? r : CGRect(x: r.minX, y: v.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    /// The figure under a point on a PDF page (`PDFFigures`), with its caption, drawn as the page shows them: a
    /// drawing sharp as large as the screen, a photo or screenshot at twice its size, past which it would blur. The
    /// caption comes as printed: a PDF's text for one can lose its numbers and symbols to the font
    /// (\u{201C}Figure 1.1\u{201D} reads back as \u{201C}Fig63e .\u{201D}).
    private func pdfFigure(at p: NSPoint) -> Figure? {
        guard let v = pdfView, let page = v.page(for: p, nearest: false),
              case let at = v.convert(p, to: page),
              let f = PDFFigures.find(on: page).first(where: { $0.area.contains(at) }) else { return nil }
        return pdfFigure(f, on: page)
    }

    /// Where a figure highlighted in a PDF is on its page.
    private static func pdfArea(_ h: Highlight) -> CGRect? {
        guard let ref = h.figure, ref.hasPrefix("pdf ") else { return nil }
        let n = ref.split(separator: " ").dropFirst().compactMap { Double($0) }
        return n.count == 4 ? CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) : nil
    }

    /// What a highlight of a PDF's figure lies on: its caption, or with none its own place, just after the words
    /// printed above it.
    private func figureWords(_ f: PDFFigure, on page: PDFPage) -> PageSelection {
        let i = pdf?.index(for: page) ?? 0, r = f.area
        var s = PageSelection(text: "Figure", start: 0, end: 0, rect: pdfRect(r, on: page), spine: i, endSpine: i,
                              prefix: "", suffix: "", figure: "pdf \(r.minX) \(r.minY) \(r.width) \(r.height)")
        func range(_ box: CGRect) -> (sel: PDFSelection, from: Int, to: Int)? {
            guard let sel = page.selection(for: box), case let n = sel.numberOfTextRanges(on: page), n > 0 else { return nil }
            return (sel, sel.range(at: 0, on: page).location, NSMaxRange(sel.range(at: n - 1, on: page)))
        }
        if !f.captionArea.isNull, let c = range(f.captionArea), case let text = pdfProse(c.sel.string ?? ""), !text.isEmpty {
            let string = page.string ?? ""
            (s.text, s.start, s.end) = (text, c.from, c.to)
            (s.prefix, s.suffix) = (string.around(c.from).before, string.around(c.to).after)
        } else {
            let crop = page.bounds(for: .cropBox)
            s.start = range(CGRect(x: crop.minX, y: r.maxY, width: crop.width, height: max(0, crop.maxY - r.maxY)))?.to ?? 0
            s.end = s.start
        }
        return s
    }

    /// The same for a book's figure, as the page script found it.
    private func figureWords(_ m: [String: Any], _ path: String) -> PageSelection {
        let start = m["start"] as? Int ?? 0, end = m["end"] as? Int ?? start
        let text = m["text"] as? String ?? "", alt = m["alt"] as? String ?? ""
        return PageSelection(text: end > start ? text : alt.isEmpty ? "Figure" : alt, start: start, end: end, rect: rect(m["rect"]),
                             prefix: m["prefix"] as? String ?? "", suffix: m["suffix"] as? String ?? "", figure: path,
                             page: m["page"] as? String)
    }

    private func pdfFigure(_ f: PDFFigure, on page: PDFPage) -> Figure? {
        guard let v = pdfView else { return nil }
        let crop = page.bounds(for: .cropBox)
        let area = f.area.union(f.captionArea.insetBy(dx: -3, dy: -3)).intersection(crop)
        let from = pdfRect(area, on: page)
        guard area.width > 0, area.height > 0, from.width > 0 else { return nil }
        // A photo is one picture over most of the figure; a drawing can be made of little ones, as a chessboard's
        // squares are in some books, and stays a drawing.
        let photo = PDFFigures.pictures(on: page).map { r in
            let o = r.intersection(f.area)
            return o.isNull ? 0 : o.width * o.height
        }.max() ?? 0
        let scalable = photo < f.area.width * f.area.height * 0.5
        let screen = v.window?.screen?.frame.size ?? CGSize(width: 1512, height: 982)
        let fill = scalable ? min(screen.width / area.width, screen.height / area.height) : 0
        let wanted = max(fill, from.width / area.width * 2) * (v.window?.backingScaleFactor ?? 2)
        let scale = min(wanted, (40_000_000 / (area.width * area.height)).squareRoot())
        let w = Int((area.width * scale).rounded(.up)), h = Int((area.height * scale).rounded(.up))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // The area fills the picture to its last pixel, or a sliver of the white beneath shows along two edges.
        ctx.scaleBy(x: CGFloat(w) / area.width, y: CGFloat(h) / area.height)
        // A page draws itself from its visible area's corner, which needn't be the PDF's own (some books' front
        // matter starts at 45, 45), so the figure is placed from there.
        let drawn = area.offsetBy(dx: -crop.minX, dy: -crop.minY)
        ctx.translateBy(x: -drawn.minX, y: -drawn.minY)
        ctx.clip(to: drawn)
        // A themed page tints what it draws, so the figure opens in the colours it has on the page.
        page.draw(with: .cropBox, to: ctx)
        guard let image = ctx.makeImage() else { return nil }
        return Figure(image: NSImage(cgImage: image, size: from.size), caption: "", from: from, scalable: scalable,
                      words: figureWords(f, on: page))
    }

    /// Draws every highlight as a PDF highlight, one per line, in the same tints the EPUB page uses.
    func drawPDFMarks() {
        guard pdf != nil else { return }
        // PDFKit repaints a page for an annotation it shows, and it shows none of these: without this, a new
        // highlight stayed invisible, and a removed one stayed drawn, until the page happened to be drawn again.
        defer { (pdfView as? PagedPDFView)?.repaint() }
        for a in pdfMarks.values.joined() { a.page?.removeAnnotation(a) }
        pdfMarks = [:]
        var moved = false
        // Every highlight is found on its page before any is drawn: one is drawn around those inside it.
        var found = Set<UUID>()
        for i in marks.indices where !marks[i].wordless {
            guard let h = pdfPlace(marks[i]) else { continue }
            found.insert(h.id)
            if h != marks[i] { marks[i] = h; moved = true }
        }
        for i in marks.indices {
            if case let h = marks[i], h.wordless {
                // A figure highlighted itself is framed: a tint over the drawing would change its colours.
                guard let page = pdf?.page(at: h.spine), let area = Self.pdfArea(h) else { lost.insert(h.id); continue }
                var drawn = [MarkAnnotation(area, color: h.meaning.inkColor(settings.theme, dark: dark), shape: .frame)]
                if !h.note.isEmpty { drawn.append(noteMark(h, beside: area, top: area.maxY - 8, on: page)) }
                drawn.forEach(page.addAnnotation)
                pdfMarks[h.id] = drawn
                continue
            }
            let h = marks[i]
            guard found.contains(h.id), pdfSelection(h) != nil else {
                lost.insert(marks[i].id)
                Reports.shared.note("highlight not found", "pdf", page: marks[i].spine, in: self)
                continue
            }
            var drawn: [PDFAnnotation] = []
            for part in h.around(marks).compactMap(pdfSelection) {
                let lines = pdfLines(part).flatMap { line in line.pages.map { (page: $0, box: line.bounds(for: $0)) } }
                for (line, box) in zip(lines, pdfBands(lines.map { (ObjectIdentifier($0.page), $0.box) })) {
                    let a = MarkAnnotation(box, color: h.meaning.inkColor(settings.theme, dark: dark))
                    line.page.addAnnotation(a)
                    drawn.append(a)
                }
            }
            // A highlight with a note is marked in the margin right of the page's text, level with its first line,
            // as Books marks a note.
            if !h.note.isEmpty, let first = drawn.first, let page = first.page {
                let a = noteMark(h, beside: first.bounds, top: first.bounds.midY, on: page)
                page.addAnnotation(a)
                drawn.append(a)
            }
            pdfMarks[h.id] = drawn
        }
        if moved { saveMarks(redraw: false) }
    }

    /// A note's marker, right of the page's text and of `box`, its middle at `top`.
    private func noteMark(_ h: Highlight, beside box: CGRect, top: CGFloat, on page: PDFPage) -> MarkAnnotation {
        let d: CGFloat = 13
        let right = page.selection(for: page.bounds(for: .cropBox))?.bounds(for: page).maxX ?? box.maxX
        return MarkAnnotation(CGRect(x: max(right, box.maxX) + 8, y: top - d / 2, width: d, height: d),
                              color: h.meaning.nsColor, shape: .marker)
    }

    /// A PDF highlight where its words are now: as saved (with its context filled in if it had none), found again
    /// on its page or the two either side, or nil when they are nowhere near.
    private func pdfPlace(_ h: Highlight) -> Highlight? {
        guard let pdf else { return nil }
        if let sel = pdfSelection(h), case let words = bareText(h.text), case let all = bareText(pdfProse(sel.string ?? "")),
           all == words || h.endSpine != nil && bareText(pdfText(sel)) == words {
            var f = h
            // One over a page break saved before its page number was left out still has the number in its words.
            if all == words, h.endSpine != nil, case let text = pdfText(sel), bareText(text) != words { f.text = text }
            guard h.prefix == nil, let a = pdf.page(at: h.spine)?.string, let b = pdf.page(at: h.endSpine ?? h.spine)?.string else { return f }
            f.prefix = a.around(h.start).before
            f.suffix = b.around(h.end).after
            return f
        }
        for p in [h.spine, h.spine - 1, h.spine + 1, h.spine - 2, h.spine + 2] where p >= 0 && p < pdf.pageCount {
            guard let text = pdf.page(at: p)?.string,
                  let r = relocate(h.text, prefix: h.prefix, suffix: h.suffix, near: p == h.spine ? h.start : 0, in: text) else { continue }
            var f = h
            f.spine = p
            f.endSpine = nil
            f.start = r.location
            f.end = NSMaxRange(r)
            f.prefix = text.around(f.start).before
            f.suffix = text.around(f.end).after
            return f
        }
        return nil
    }

    /// The mouse came up on a PDF page: words selected show the capsule; a click on a highlight opens its card, and
    /// one on a figure opens the figure.
    func pdfMouseUp(at p: NSPoint) {
        guard let v = pdfView else { return }
        if let picked = v.currentSelection, take(picked) { return }
        selection = nil
        guard let (id, r) = pdfMark(at: p) else {
            openMark = nil
            if let f = pdfFigure(at: p) { figureOpen = false; figure = f }
            return
        }
        // The card hangs from the line clicked, which matters when a highlight runs over two pages.
        markRect = r
        openMark = MarkRef(id: id)
    }

    /// Words selected on a PDF page become the selection the capsule and menu act on, widened to whole words.
    private func take(_ picked: PDFSelection) -> Bool {
        guard let v = pdfView, let pdf, let sel = wholeWords(picked, in: pdf),
              case let text = pdfText(sel), !text.isEmpty,
              let first = sel.pages.first, let last = sel.pages.last, sel.numberOfTextRanges(on: last) > 0 else { return false }
        let a = sel.range(at: 0, on: first), b = sel.range(at: sel.numberOfTextRanges(on: last) - 1, on: last)
        openMark = nil
        pdfX = nil
        if sel !== v.currentSelection { v.setCurrentSelection(sel, animate: false) }
        // From the top of the words' first page: run on to the facing page, they'd reach up to its first line, and the
        // capsule would hop there.
        var rect = pdfRect(sel)
        let top = pdfRect(sel.bounds(for: first), on: first).minY
        rect = CGRect(x: rect.minX, y: top, width: rect.width, height: max(0, rect.maxY - top))
        selection = PageSelection(text: text, start: a.location, end: NSMaxRange(b), rect: rect,
                                  spine: pdf.index(for: first), endSpine: pdf.index(for: last),
                                  prefix: (first.string ?? "").around(a.location).before,
                                  suffix: (last.string ?? "").around(NSMaxRange(b)).after)
        return true
    }

    /// Where across the page ⇧↑ and ⇧↓ keep to, until the words are selected any other way.
    private var pdfX: CGFloat?

    /// ⇧ and an arrow grow or shrink the words selected on a PDF page from their far end, a word or a line at a time,
    /// as everywhere on a Mac. PDFKit leaves the keys to its own view, which only scrolls with them.
    func pdfExtend(_ key: UInt16) -> Bool {
        guard (123...126).contains(key), let v = pdfView, let sel = v.currentSelection,
              let page = sel.pages.last, sel.numberOfTextRanges(on: page) > 0 else { return false }
        guard let grown = pdfGrown(sel, by: key, x: pdfX), let last = grown.words.pages.last else { return true }
        // Turned a page at a time, words can't run on to a page that isn't showing.
        if settings.layout != .scroll, !v.visiblePages.contains(last) { return true }
        // Scrolled, the far end stays in view, clear of the capsule when that hangs below it. Scrolling closes the
        // capsule, but these are still the same words.
        let was = selection
        let r = grown.words.range(at: grown.words.numberOfTextRanges(on: last) - 1, on: last)
        if let doc = v.documentView, r.length > 0 {
            let end = doc.convert(v.convert(pdfBox(NSRange(location: NSMaxRange(r) - 1, length: 1), on: last), from: last), from: v)
            let shown = doc.visibleRect, room: CGFloat = settings.layout == .scroll ? 60 : 0
            if end.minY - room < shown.minY || end.maxY + room > shown.maxY { doc.scrollToVisible(end.insetBy(dx: 0, dy: -60)) }
        }
        selection = was
        _ = take(grown.words)
        pdfX = grown.x
        return true
    }

    /// A right click in a code listing on a PDF page, with nothing selected, selects the whole listing, as in a book.
    func pdfSelectListing(at p: NSPoint) -> Bool {
        guard let v = pdfView, let page = v.page(for: p, nearest: false),
              let sel = codeListing(on: page, at: v.convert(p, to: page)) else { return false }
        v.setCurrentSelection(sel, animate: false)
        return take(sel)
    }

    /// Whether the words selected are under a point in the PDF view.
    func pdfSelected(at p: NSPoint) -> Bool {
        guard let v = pdfView, let sel = v.currentSelection, let page = v.page(for: p, nearest: false) else { return false }
        let at = v.convert(p, to: page)
        return sel.selectionsByLine().contains { $0.pages.contains(page) && $0.bounds(for: page).contains(at) }
    }

    /// The highlight under a point in the PDF view, and the line of it there.
    func pdfMark(at p: NSPoint) -> (UUID, CGRect)? {
        guard let v = pdfView, let page = v.page(for: p, nearest: false) else { return nil }
        // Looked up here: PDFKit doesn't find annotations it doesn't show, and it shows none of these.
        let q = v.convert(p, to: page)
        for (id, drawn) in pdfMarks {
            // A note's mark is small, so it takes a click a little way outside it too.
            let hit = drawn.first { a in
                let shape = (a as? MarkAnnotation)?.shape
                // A framed figure stays a figure to the mouse: a click opens it large, a right click its own menu.
                if shape == .frame { return false }
                let slack: CGFloat = shape == .marker ? -6 : 0
                return a.page === page && a.bounds.insetBy(dx: slack, dy: slack).contains(q)
            }
            if let hit { return (id, pdfRect(hit)) }
        }
        return nil
    }

    /// The right-click menu: a highlight's (its meaning, note, Ask, Look Up, Copy, Remove) or the selected words'
    /// (the four meanings, Note, Ask, Look Up, Copy). Anywhere else there is none: the rest is in the View menu.
    func contextMenu(mark id: UUID?, at r: CGRect?) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(_ title: String, _ symbol: String? = nil, on: Bool = false, _ run: @escaping @MainActor () -> Void) {
            menu.addItem(MenuAction(title, symbol: symbol, on: on, run))
        }
        func meanings(_ pick: @escaping @MainActor (Meaning) -> Void, current: Meaning?) {
            menu.addItem(MeaningPalette.item(current: current, pick))
        }
        let text: String
        if let id, let h = mark(id) {
            text = h.text
            let at = r ?? markRect
            meanings({ [self] m in recolor(id, m) }, current: h.meaning)
            menu.addItem(.separator())
            item(h.note.isEmpty ? "Add Note" : "Edit Note", "note.text") { [self] in markRect = at; asking = false; openMark = MarkRef(id: id) }
            item("Ask", "text.bubble") { [self] in markRect = at; asking = true; openMark = MarkRef(id: id) }
            item("Show Me", "play.circle") { [self] in showMe(h) }
            if !h.wordless { item("Save for Later", "clock") { [self] in saveForLater(h) } }
        } else if let s = selection {
            text = s.text
            meanings({ [self] m in mark(m) }, current: nil)
            menu.addItem(.separator())
            item("Add Note", "note.text") { [self] in mark(lastMeaning, openNote: true) }
            item("Ask", "text.bubble") { [self] in mark(.question, ask: true) }
            item("Show Me", "play.circle") { [self] in showMe(s) }
            item("Save for Later", "clock") { [self] in saveForLater(s) }
        } else { return nil }
        // A figure highlighted itself has no words to look up or copy.
        if id.flatMap(mark)?.wordless != true {
            menu.addItem(.separator())
            let rect = r ?? .zero
            item("Look Up \u{201C}\(text.prefix(24))\(text.count > 24 ? "\u{2026}" : "")\u{201D}", "character.book.closed") { [self] in lookUp(text, at: rect) }
            item("Copy", "doc.on.doc") { [self] in copy(text, cite: false) }
            item("Copy with Citation", "quote.opening") { [self] in copy(text, cite: true) }
        }
        if let id, mark(id) != nil {
            menu.addItem(.separator())
            item("Remove Highlight", "trash") { [self] in remove(id) }
        }
        return menu
    }

    /// A figure's right-click menu, on the page or opened large. A figure is highlighted by its caption, the words that
    /// name it, so it is in the list, keeps its notes and its Ask conversation, and is found again, as any highlight
    /// is; one with no caption is highlighted itself. Ask also shows the model the figure. Already highlighted, the
    /// menu is that highlight's.
    func figureMenu(_ words: PageSelection, image: NSImage?) -> NSMenu {
        var menu = NSMenu()
        let probe = Highlight(spine: words.spine ?? spine, start: words.start, end: words.end, text: words.text, meaning: .key,
                              figure: words.figure)
        if let i = marks.firstIndex(where: { Self.overlap($0, probe) }) {
            if marks[i].figure == nil { marks[i].figure = words.figure; saveMarks(redraw: false) }
            menu = contextMenu(mark: marks[i].id, at: words.rect) ?? menu
        } else {
            menu.autoenablesItems = false
            menu.addItem(MeaningPalette.item(current: nil) { [self] m in selection = words; mark(m) })
            menu.addItem(.separator())
            menu.addItem(MenuAction("Add Note", symbol: "note.text") { [self] in selection = words; mark(lastMeaning, openNote: true) })
            menu.addItem(MenuAction("Ask About Figure", symbol: "text.bubble") { [self] in selection = words; mark(.question, ask: true) })
            menu.addItem(MenuAction("Show Me", symbol: "play.circle") { [self] in showMe(probe) })
        }
        if let image {
            menu.addItem(.separator())
            menu.addItem(MenuAction("Copy Image", symbol: "photo.on.rectangle") { [self] in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([image])
                say(Said(text: "Copied"))
            })
        }
        return menu
    }

    /// The menu for the PDF figure under a point, or nil when there is no figure there.
    func pdfFigureMenu(at p: NSPoint) -> NSMenu? {
        pdfFigure(at: p).map { figureMenu($0.words, image: $0.image) }
    }

    /// The menu for the figure opened large, or nil when none is.
    var openFigureMenu: NSMenu? {
        figureOpen ? figure.map { figureMenu($0.words, image: $0.image) } : nil
    }

    /// The picture a figure highlight stands for, as Ask sends it: a PNG no longer than 1,568 pixels a side, the
    /// most the models look at before shrinking it themselves.
    func figurePNG(_ h: Highlight) -> Data? {
        guard let ref = h.figure else { return nil }
        var image: NSImage?
        if let epub, !ref.hasPrefix("pdf ") {
            image = epub.data(ref).flatMap(NSImage.init(data:))
        } else if let pdf, let page = pdf.page(at: h.spine) {
            guard let saved = Self.pdfArea(h) else { return nil }
            if let f = PDFFigures.find(on: page).first(where: { $0.area.intersects(saved) }) { image = pdfFigure(f, on: page)?.image }
        }
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let k = min(1, 1568 / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * k)), h = max(1, Int(Double(cg.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// A selection widened to whole words, as a drag that starts or ends inside a word means the whole word.
    private func wholeWords(_ sel: PDFSelection, in pdf: PDFDocument) -> PDFSelection? {
        guard let first = sel.pages.first, let last = sel.pages.last, sel.numberOfTextRanges(on: first) > 0,
              sel.numberOfTextRanges(on: last) > 0, let a = first.string as NSString?, let b = last.string as NSString? else { return sel }
        let word = CharacterSet.alphanumerics
        func isWord(_ s: NSString, _ i: Int) -> Bool {
            i >= 0 && i < s.length && UnicodeScalar(s.character(at: i)).map(word.contains) == true
        }
        var start = sel.range(at: 0, on: first).location
        var end = NSMaxRange(sel.range(at: sel.numberOfTextRanges(on: last) - 1, on: last))  // exclusive
        // A drag that begins or ends on the space between words doesn't take the space.
        func isSpace(_ s: NSString, _ i: Int) -> Bool {
            i >= 0 && i < s.length && UnicodeScalar(s.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) == true
        }
        while isSpace(a, start), first != last || start < end - 1 { start += 1 }
        while isSpace(b, end - 1), first != last || end - 1 > start { end -= 1 }
        if isWord(a, start) { while isWord(a, start - 1) { start -= 1 } }
        if isWord(b, end - 1) { while isWord(b, end) { end += 1 } }
        guard end > 0 else { return sel }
        return pdf.selection(from: first, atCharacterIndex: start, to: last, atCharacterIndex: end - 1) ?? sel
    }

    /// How far a PDF is zoomed past fitting the window: 1 fits it, the Aa size buttons step it up and back.
    private(set) var pdfZoom: Double = 1
    static let pdfZooms: [Double] = [1, 1.25, 1.5, 2, 2.5, 3, 4]

    /// A PDF's type can't be resized, so the Aa size buttons zoom its pages instead.
    func zoomPDF(_ d: Int) {
        guard let v = pdfView else { return }
        let zooms = Self.pdfZooms
        let i = d > 0 ? zooms.firstIndex { $0 > pdfZoom + 0.01 } ?? zooms.count - 1
                      : zooms.lastIndex { $0 < pdfZoom - 0.01 } ?? 0
        if zooms[i] == 1 { v.autoScales = true } else { v.autoScales = false; v.scaleFactor = v.scaleFactorForSizeToFit * zooms[i] }
        pdfZoom = zooms[i]
    }

    /// Scrolling or zooming moves the words out from under the capsule and card, so they close.
    func pdfMoved() {
        if let v = pdfView, v.scaleFactorForSizeToFit > 0 {
            let z = v.autoScales ? 1 : v.scaleFactor / v.scaleFactorForSizeToFit
            if abs(z - pdfZoom) > 0.01 { pdfZoom = z }
        }
        moved()
        if selection != nil { selection = nil }
        if openMark != nil { openMark = nil }
        placeShowMarks()
    }

    /// How many times he has copied from a menu: the ⋯ it came from turns to a tick for a moment each time.
    private(set) var copies = 0

    /// Copies from a menu. With nothing on the page to show the tick, the foot says it; and it always says what a
    /// citation added, which he can't see until he pastes.
    func copy(_ text: String, cite: Bool) {
        var s = text
        if cite {
            let page = pageLabel.map { ", p. \($0)" } ?? ""
            s = "\u{201C}\(text)\u{201D} (\([record.author, record.title].filter { !$0.isEmpty }.joined(separator: ", "))\(page))"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copies += 1
        if cite {
            say(Said(text: pageLabel.map { "Copied with page \($0)" } ?? "Copied with its source"))
        } else if selection == nil, openMark == nil {
            say(Said(text: "Copied"))
        }
    }

    // MARK: - Plumbing

    private var marksURL: URL {
        let dir = library.root.appending(path: "Marks")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "\(record.id).json")
    }

    private var bookmarksURL: URL { marksURL.deletingPathExtension().appendingPathExtension("bookmarks.json") }
    private var talksURL: URL { marksURL.deletingPathExtension().appendingPathExtension("talks.json") }

    private var holesURL: URL { marksURL.deletingPathExtension().appendingPathExtension("holes.json") }
    /// A guess still waiting for its answer is saved once the answer comes.
    private func saveHoles() {
        let done = holes.map { h in var h = h; h.turns.removeAll { $0.answer.isEmpty && !$0.failed }; return h }
        if let data = try? JSONEncoder().encode(done) { try? data.write(to: holesURL, options: .atomic) }
    }

    /// Every finished exchange; a question still waiting for its answer is saved once the answer comes.
    private func saveTalks() {
        let done = talks.mapValues { $0.filter { !$0.answer.isEmpty || $0.failed } }.filter { !$0.value.isEmpty }
        if let data = try? JSONEncoder().encode(done) { try? data.write(to: talksURL, options: .atomic) }
    }

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) { try? data.write(to: bookmarksURL, options: .atomic) }
    }

    /// The highlights kept inside another, which the sidebar lists under it.
    private(set) var nested: Set<UUID> = []
    private func nest() { nested = Set(marks.filter { h in marks.contains { $0.holds(h) } }.map(\.id)) }

    private func saveMarks(redraw: Bool = true) {
        marks.sort(by: Highlight.inBook)
        nest()
        if let data = try? JSONEncoder().encode(marks) { try? data.write(to: marksURL, options: .atomic) }
        if redraw { call("highlights", marksJSON); drawPDFMarks() }
    }

    private var marksJSON: [[String: Any]] {
        marks.filter { $0.spine == spine }.map {
            ["id": $0.id.uuidString, "start": $0.start, "end": $0.end, "color": $0.meaning.rawValue, "text": $0.text,
             "prefix": $0.prefix ?? NSNull(), "suffix": $0.suffix ?? NSNull(), "note": !$0.note.isEmpty,
             "page": $0.page ?? NSNull(), "figure": ($0.wordless ? $0.figure : nil) ?? NSNull()]
        }
    }

    private var bookmarksJSON: [[String: Any]] {
        bookmarks.filter { $0.spine == spine }.map {
            ["id": $0.id.uuidString, "start": $0.offset, "text": $0.quote ?? NSNull(), "prefix": $0.prefix ?? NSNull()]
        }
    }

    private var settingsJSON: [String: Any] {
        let c = settings.theme.css(dark: dark)
        return ["layout": settings.layout.rawValue, "size": settings.size, "serif": settings.serif, "lh": settings.lineHeight,
                "bg": c.bg, "fg": c.fg, "link": c.link, "dark": dark,
                "marks": Dictionary(uniqueKeysWithValues: Meaning.allCases.map { m in
                    let (hex, a) = m.ink(settings.theme, dark: dark)
                    return (m.rawValue, "rgba(\(hex >> 16 & 0xFF),\(hex >> 8 & 0xFF),\(hex & 0xFF),\(a))")
                }),
                "dots": Dictionary(uniqueKeysWithValues: Meaning.allCases.map { ($0.rawValue, String(format: "#%06x", $0.hex)) }),
                // On a dark page the selection is white, as Books' is; a light page keeps the system's blue.
                "sel": dark ? "rgba(255,255,255,.25)" : "rgba(10,132,255,.26)"]
    }

    private func js(_ t: Target) -> [String: Any] {
        switch t {
        case .start: ["kind": "start"]
        case .end: ["kind": "end"]
        case .id(let v): ["kind": "id", "value": v]
        case .text(let v): ["kind": "text", "value": v]
        case .offset(let o): ["kind": "offset", "value": o]
        case .anchor(let id, let o): ["kind": "anchor", "value": id, "offset": o]
        }
    }

    private func call(_ fn: String, _ arg: Any? = nil, _ arg2: Any? = nil) {
        guard let web else { return }
        var args = ""
        if let arg, let data = try? JSONSerialization.data(withJSONObject: [arg] + (arg2.map { [$0] } ?? [])) {
            args = "...\(String(decoding: data, as: UTF8.self))"
        }
        web.evaluateJavaScript("window.disce && disce.\(fn)(\(args))")
    }

    private func rect(_ v: Any?) -> CGRect {
        guard let a = v as? [Double], a.count == 4 else { return .zero }
        return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
    }

    nonisolated static func outline(of doc: PDFDocument, labels: [String?]) -> [ContentsEntry] {
        var out: [ContentsEntry] = []
        func walk(_ o: PDFOutline, _ depth: Int) {
            for i in 0..<o.numberOfChildren {
                guard let c = o.child(at: i) else { continue }
                if let page = c.destination?.page {
                    let (number, title) = EPUBBook.splitNumber(c.label ?? "")
                    out.append(ContentsEntry(id: out.count, depth: depth, number: number, title: title,
                                             spine: doc.index(for: page), target: .start, page: labels[doc.index(for: page)]))
                }
                walk(c, depth + 1)
            }
        }
        if let root = doc.outlineRoot { walk(root, 0) }
        for i in out.indices where i + 1 < out.count { out[i].hasChildren = out[i + 1].depth > out[i].depth }
        return out
    }

    /// Children of a numbered chapter line up with its title; children of another row step in 14pt;
    /// chapters inside an unnumbered top-level part (\u{201C}Part One\u{201D}) stay flush, as Books shows them.
    static func indents(_ entries: [ContentsEntry]) -> [Int: CGFloat] {
        var out: [Int: CGFloat] = [:]
        var stack: [(depth: Int, child: CGFloat)] = []
        for e in entries {
            while let last = stack.last, last.depth >= e.depth { stack.removeLast() }
            let x = stack.last?.child ?? 0
            out[e.id] = x
            let child: CGFloat = e.number != nil ? x + 22 : (e.depth == 0 ? x : x + 14)
            stack.append((e.depth, child))
        }
        return out
    }
}

/// Serves the book's files to the web view at book://local/<path>, straight from the EPUB in memory.
final class BookSchemeHandler: NSObject, WKURLSchemeHandler {
    let book: EPUBBook
    init(book: EPUBBook) { self.book = book }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String(url.path(percentEncoded: false).dropFirst())
        guard let data = book.data(path) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let types = ["xhtml": "application/xhtml+xml", "html": "text/html", "htm": "text/html", "css": "text/css",
                     "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "svg": "image/svg+xml",
                     "otf": "font/otf", "ttf": "font/ttf", "woff": "font/woff", "woff2": "font/woff2", "js": "text/javascript"]
        let ext = (path as NSString).pathExtension.lowercased()
        task.didReceive(URLResponse(url: url, mimeType: types[ext] ?? "application/octet-stream",
                                    expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

// MARK: - Anchoring saved words

/// A PDF passage as one run of prose: printed line breaks become spaces, and a word hyphenated at a line end is
/// joined again.
nonisolated func pdfProse(_ raw: String) -> String {
    raw.replacing(/(\p{L})-\s*\n\s*(\p{Ll})/, with: { "\($0.1)\($0.2)" })
        .replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
}

/// A PDF selection's words as the book means them: code line for line, each line indented as far as it sits on the
/// page (a PDF rarely keeps the spaces that indent a line, and Python's meaning is in them); anything else as prose.
/// Code is told by its typewriter face, from the page itself: every word is as wide per letter as every other,
/// where prose's “ill” and “mom” differ by a third or more. PDFKit's own font names can't say, since it reports
/// most books' text as Helvetica.
nonisolated func pdfText(_ sel: PDFSelection) -> String {
    let kept = pdfLines(sel)
    let prose = pdfProse(kept.count == sel.selectionsByLine().count ? sel.string ?? "" : kept.compactMap(\.string).joined(separator: "\n"))
    var lines: [(x: CGFloat, text: String, lead: Int, widths: [CGFloat])] = []
    for line in kept {
        guard let page = line.pages.first else { continue }
        let raw = (line.string ?? "").trimmingCharacters(in: .newlines)
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { continue }
        lines.append((line.bounds(for: page).minX, text, raw.prefix { $0 == " " }.count, letterWidths(line, on: page)))
    }
    let even = lines.filter { l in
        guard let lo = l.widths.min(), let hi = l.widths.max(), hi > 0 else { return false }
        return (hi - lo) / hi < 0.05
    }
    let code = even.flatMap(\.widths).count, all = lines.flatMap(\.widths).count
    guard lines.count > 1, code >= 3, Double(code) >= Double(all) * 0.6, let left = lines.map(\.x).min() else { return prose }
    let pitch = even.flatMap(\.widths).sorted()[code / 2]
    return lines.map { l in
        let measured = Int(((l.x - left) / pitch).rounded())
        return String(repeating: " ", count: measured > 0 ? measured : l.lead) + l.text
    }.joined(separator: "\n")
}

/// A PDF selection's lines, less the page number printed where its words run on over a page's end: going on to the
/// next page takes the rest of the page, its number at the foot or head included, and that number was highlighted
/// and quoted along with the words.
nonisolated func pdfLines(_ sel: PDFSelection) -> [PDFSelection] {
    let lines = sel.selectionsByLine()
    guard let first = sel.pages.first, let last = sel.pages.last, first != last else { return lines }
    return lines.indices.filter { i in
        guard let page = lines[i].pages.first,
              case let t = (lines[i].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
              t.count <= 4, t.allSatisfy(\.isNumber) || t == page.label else { return true }
        let opens = page != first && (i == 0 || lines[i - 1].pages.first != page)
        let closes = page != last && (i == lines.count - 1 || lines[i + 1].pages.first != page)
        return !opens && !closes
    }.map { lines[$0] }
}

/// The bands a PDF highlight's lines are drawn as, from PDFKit's boxes for them in reading order, each with its page.
/// PDFKit makes a line's box taller than the lines are apart, so one line's band reached into the next, doubling
/// the colour where they met, and the first line's reached up over the words above, which weren't highlighted. Lines
/// one above the other on a page now meet halfway, and the first and last give up as much at their outer edge.
nonisolated func pdfBands<Page: Equatable>(_ lines: [(page: Page, box: CGRect)]) -> [CGRect] {
    var boxes = lines.map(\.box)
    // How much each line gave up to the line above it and to the one below (PDF space: y grows up the page).
    var top = [CGFloat](repeating: 0, count: boxes.count), bottom = top
    for i in boxes.indices.dropFirst() where lines[i].page == lines[i - 1].page {
        let a = boxes[i - 1], b = boxes[i]
        let over = b.maxY - a.minY
        guard over > 0, b.midY < a.midY, a.minX < b.maxX, b.minX < a.maxX else { continue }
        bottom[i - 1] = over / 2
        top[i] = over / 2
    }
    for i in boxes.indices {
        // A line with no neighbour on one side gives up there what it gave up on the other.
        let t = top[i] > 0 || bottom[i] == 0 ? top[i] : bottom[i]
        let b = bottom[i] > 0 || top[i] == 0 ? bottom[i] : top[i]
        boxes[i] = CGRect(x: boxes[i].minX, y: boxes[i].minY + b, width: boxes[i].width, height: max(1, boxes[i].height - t - b))
    }
    return boxes
}

/// The words selected in a PDF grown or shrunk from their far end by an arrow key (123 to 126), a word or a line at a
/// time and on over the page's end, or nil when the key can't move it: at the book's last line, say. `x` is where up
/// and down keep to across the page, so lines too short to reach it don't pull the ones after them in; pass back the
/// one returned while the keys stay up and down.
nonisolated func pdfGrown(_ sel: PDFSelection, by key: UInt16, x: CGFloat? = nil) -> (words: PDFSelection, x: CGFloat?)? {
    guard let first = sel.pages.first, var page = sel.pages.last, let pdf = page.document,
          sel.numberOfTextRanges(on: first) > 0, case let n = sel.numberOfTextRanges(on: page), n > 0,
          var text = page.string as NSString?, text.length > 0 else { return nil }
    let start = sel.range(at: 0, on: first).location
    // PDFKit's ranges and its page's text don't always agree on length; past the text, nothing can be looked at.
    var end = min(text.length, NSMaxRange(sel.range(at: n - 1, on: page)))
    guard start != NSNotFound, end > 0 else { return nil }
    func space(_ i: Int) -> Bool { UnicodeScalar(text.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) == true }
    // At a line's end PDFKit counts the line break in, and ⇧← would only take that off, for whole words to put back.
    while end > 1, space(end - 1) { end -= 1 }
    let step = key == 124 || key == 125 ? 1 : -1
    /// On to the next page that way with words on it, no further back than the first selected.
    func turn() -> Bool {
        var i = pdf.index(for: page) + step
        while i >= pdf.index(for: first), i < pdf.pageCount {
            if let p = pdf.page(at: i), let s = p.string, s.contains(where: { !$0.isWhitespace }) {
                page = p
                text = s as NSString
                return true
            }
            i += step
        }
        return false
    }
    var keep: CGFloat?
    switch key {
    case 124:
        // On to the end of the next word: a step of one character lands on a space, which whole words drop again.
        while end < text.length, space(end) { end += 1 }
        if end == text.length {
            guard turn() else { return nil }
            end = 0
            while space(end) { end += 1 }
        }
        while end < text.length, !space(end) { end += 1 }
    case 123:
        // Back past the last word to the end of the one before it, never past the first.
        var i = end - 1
        while i > 0, !space(i) { i -= 1 }
        while i > 0, space(i - 1) { i -= 1 }
        if first == page {
            guard i > start else { return nil }
        } else if i == 0 {
            guard turn() else { return nil }
            i = text.length
            while space(i - 1) { i -= 1 }
        }
        end = i
    case 125, 126:
        // The nearest letter on the line below or above, which is its last when the line is short.
        let at = x ?? pdfBox(NSRange(location: end - 1, length: 1), on: page).midX
        keep = at
        var line = pdfLine(on: page, past: end - 1, by: step)
        if line.isEmpty, turn() { line = pdfLine(on: page, past: nil, by: step) }
        func away(_ b: CGRect) -> CGFloat { max(b.minX - at, at - b.maxX, 0) }
        let i = line.min { away($0.box) < away($1.box) }?.index
        // Up from the line it starts on leaves the first word.
        guard let to = i ?? (key == 126 && first == page ? start : nil) else { return nil }
        end = (first == page ? max(start, to) : to) + 1
    default: return nil
    }
    return pdf.selection(from: first, atCharacterIndex: start, to: page, atCharacterIndex: end - 1).map { ($0, keep) }
}

/// Where letters of a page's text are printed. PDFKit's own `characterBounds` leaves the line breaks out of its count,
/// so it answers for a letter further on with every line down the page.
nonisolated func pdfBox(_ r: NSRange, on page: PDFPage) -> CGRect {
    page.selection(for: r)?.bounds(for: page) ?? .null
}

/// The letters of the line below (`step` 1) or above (-1) the one a letter is on, or of the page's first or last line
/// for none. Read in the text's order, so a column's foot leads to the next column's head. Text PDFKit breaks where
/// a gap falls, as between a table's cells, is one line when it stands level.
private nonisolated func pdfLine(on page: PDFPage, past letter: Int?, by step: Int) -> [(index: Int, box: CGRect)] {
    guard let text = page.string as NSString? else { return [] }
    func level(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.midY - b.midY) < max(a.height, b.height) / 2 }
    func blank(_ r: NSRange) -> Bool { text.substring(with: r).allSatisfy(\.isWhitespace) }
    var at = step > 0 ? 0 : text.length - 1, from = CGRect.null
    if let letter {
        let r = text.lineRange(for: NSRange(location: letter, length: 0))
        from = pdfBox(r, on: page)
        at = step > 0 ? NSMaxRange(r) : r.location - 1
    }
    var line: [NSRange] = [], box = CGRect.null
    while at >= 0, at < text.length {
        let r = text.lineRange(for: NSRange(location: at, length: 0))
        at = step > 0 ? NSMaxRange(r) : r.location - 1
        if blank(r) { continue }
        let b = pdfBox(r, on: page)
        if !from.isNull, level(b, from) { continue }
        if !line.isEmpty, !level(b, box) { break }
        line.append(r)
        box = box.union(b)
    }
    return line.flatMap { $0.location..<NSMaxRange($0) }.map { NSRange(location: $0, length: 1) }.filter { !blank($0) }
        .map { ($0.location, pdfBox($0, on: page)) }
}

/// The code listing a point on a PDF page falls in: the line there, when it is set in a typewriter face, and the
/// lines above and below it at the same letter width, across at most one blank line. A line with no word of two
/// letters, such as a closing brace, joins the listing round it. Nil anywhere else, and for a lone line of one word,
/// which a heading in an even face could be.
nonisolated func codeListing(on page: PDFPage, at point: CGPoint) -> PDFSelection? {
    guard let all = page.selection(for: page.bounds(for: .cropBox)) else { return nil }
    let lines = all.selectionsByLine().filter { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    let boxes = lines.map { $0.bounds(for: page) }
    guard let i = boxes.firstIndex(where: { $0.minY - 2 <= point.y && point.y <= $0.maxY + 2 && point.x >= $0.minX - 24 }) else { return nil }
    let widths = lines.map { letterWidths($0, on: page) }
    func pitch(_ w: [CGFloat]) -> CGFloat? {
        guard let lo = w.min(), let hi = w.max(), hi > 0, (hi - lo) / hi < 0.05 else { return nil }
        return w.sorted()[w.count / 2]
    }
    guard let p = pitch(widths[i]) else { return nil }
    func joins(_ k: Int, _ near: Int) -> Bool {
        guard lines.indices.contains(k),
              abs(boxes[k].midY - boxes[near].midY) <= max(boxes[k].height, boxes[near].height) * 3 else { return false }
        if widths[k].isEmpty { return true }
        guard let q = pitch(widths[k]) else { return false }
        return abs(q - p) / p < 0.05
    }
    var lo = i, hi = i
    while joins(lo - 1, lo) { lo -= 1 }
    while joins(hi + 1, hi) { hi += 1 }
    guard widths[lo...hi].joined().count >= 2 else { return nil }
    guard let sel = lines[lo].copy() as? PDFSelection else { return nil }
    for k in lo...hi where k > lo { sel.add(lines[k]) }
    return sel
}

/// The width per letter of each word of two letters or more on one line of a PDF page.
private nonisolated func letterWidths(_ line: PDFSelection, on page: PDFPage) -> [CGFloat] {
    guard line.numberOfTextRanges(on: page) > 0, let s = page.string as NSString? else { return [] }
    let r = line.range(at: 0, on: page), end = min(NSMaxRange(r), s.length)
    var out: [CGFloat] = [], start = -1
    for i in r.location...end {
        if i < end, !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(s.character(at: i)) ?? " ") {
            if start < 0 { start = i }
            continue
        }
        if start >= 0, i - start >= 2, let w = page.selection(for: NSRange(location: start, length: i - start)) {
            out.append(w.bounds(for: page).width / CGFloat(i - start))
        }
        start = -1
    }
    return out
}

/// Text with every space, line break and soft hyphen taken out, so two layouts of the same words compare equal.
nonisolated func bareText(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{AD}" }))
}

extension String {
    /// The 32 characters (UTF-16, as PDFKit and the page script count them) either side of an offset.
    nonisolated func around(_ i: Int) -> (before: String, after: String) {
        let ns = self as NSString, i = min(max(0, i), ns.length)
        let a = max(0, i - 32), b = min(ns.length, i + 32)
        return (ns.substring(with: NSRange(location: a, length: i - a)), ns.substring(with: NSRange(location: i, length: b - i)))
    }
}

/// Where saved words sit in a page's text now. Every copy of the words counts, whatever spaces, line breaks or
/// line-end hyphens fall between their letters; the copy whose surroundings match the saved context best wins,
/// then the one nearest where they were. Nil when the words aren't there at all.
nonisolated func relocate(_ text: String, prefix: String?, suffix: String?, near: Int, in page: String) -> NSRange? {
    let want = bareText(text)
    guard !want.isEmpty else { return nil }
    let pattern = want.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "(?:-?[\\s\\u00AD]+)?")
    guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = page as NSString
    let pre = Array(bareText(prefix ?? "").reversed()), suf = Array(bareText(suffix ?? ""))
    func shared(_ x: [Character], _ y: [Character]) -> Int {
        var k = 0
        while k < min(x.count, y.count), x[k] == y[k] { k += 1 }
        return k
    }
    var best: NSRange?, score = -Double.infinity
    for m in re.matches(in: page, range: NSRange(location: 0, length: ns.length)) {
        let r = m.range, from = max(0, r.location - 64), to = min(ns.length, NSMaxRange(r) + 64)
        let before = Array(bareText(ns.substring(with: NSRange(location: from, length: r.location - from))).reversed())
        let after = Array(bareText(ns.substring(with: NSRange(location: NSMaxRange(r), length: to - NSMaxRange(r)))))
        let s = Double(shared(before, pre) + shared(after, suf)) - Double(abs(r.location - near)) / 100_000
        if s > score { score = s; best = r }
    }
    return best
}

/// A menu item that runs a closure. The item keeps its runner, which is the item's target.
func MenuAction(_ title: String, symbol: String? = nil, on: Bool = false, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
    let runner = MenuRunner(run)
    let item = NSMenuItem(title: title, action: #selector(MenuRunner.fire), keyEquivalent: "")
    item.target = runner
    item.representedObject = runner
    if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    item.state = on ? .on : .off
    return item
}

final class MenuRunner: NSObject {
    private let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func fire() { run() }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSImage {
    /// A meaning's ink as a small disc with a hairline edge, so the yellow holds its shape on a light menu; checked,
    /// it carries the checkmark itself, as the system's colour palettes do.
    static func dot(_ m: Meaning, size: CGFloat = 16, checked: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let disc = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
            m.nsColor.setFill()
            disc.fill()
            NSColor.black.withAlphaComponent(0.14).setStroke()
            disc.lineWidth = 0.5
            disc.stroke()
            if checked, let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size * 0.5, weight: .bold)
                    .applying(.init(paletteColors: [NSColor.black.withAlphaComponent(0.62)]))) {
                let s = check.size
                check.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
        image.accessibilityDescription = m.name
        return image
    }
}

/// The four meanings as a row of ink dots at the head of the right-click menu, as Books leads its menu with its
/// colours: a highlight's own meaning checked, and the one under the pointer named beside the row, since in Disce
/// each colour means something and the colour alone doesn't say what.
final class MeaningPalette: NSView {
    private let current: Meaning?
    private let pick: @MainActor (Meaning) -> Void
    private let name = NSTextField(labelWithString: "")

    static func item(current: Meaning?, _ pick: @escaping @MainActor (Meaning) -> Void) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = MeaningPalette(current: current, pick: pick)
        return item
    }

    private init(current: Meaning?, pick: @escaping @MainActor (Meaning) -> Void) {
        self.current = current
        self.pick = pick
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 30))
        autoresizingMask = [.width]
        // The first dot's centre sits over the items' text edge, below it.
        var x: CGFloat = 9
        for (i, m) in Meaning.allCases.enumerated() {
            let b = NSButton(image: .dot(m, checked: m == current), target: self, action: #selector(choose(_:)))
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.tag = i
            b.frame = NSRect(x: x, y: 2, width: 26, height: 26)
            b.setAccessibilityLabel(m.name)
            addSubview(b)
            addTrackingArea(NSTrackingArea(rect: b.frame, options: [.mouseEnteredAndExited, .activeAlways], owner: self,
                                           userInfo: ["meaning": m.rawValue]))
            x += 26
        }
        name.font = .systemFont(ofSize: 12)
        name.textColor = .secondaryLabelColor
        name.frame = NSRect(x: x + 6, y: 7, width: 90, height: 16)
        name.stringValue = current?.name ?? ""
        addSubview(name)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseEntered(with event: NSEvent) {
        guard let raw = event.trackingArea?.userInfo?["meaning"] as? String, let m = Meaning(rawValue: raw) else { return }
        name.stringValue = m.name
    }

    override func mouseExited(with event: NSEvent) { name.stringValue = current?.name ?? "" }

    @objc private func choose(_ sender: NSButton) {
        let m = Meaning.allCases[sender.tag], pick = pick
        enclosingMenuItem?.menu?.cancelTracking()
        Task { @MainActor in pick(m) }
    }
}
