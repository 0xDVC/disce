import AppKit
import BookKit
import Observation
import PDFKit
import SwiftUI
import WebKit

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
    private let printedPages: String?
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
    /// The word the page keeps as the place (`lastOffset` in its script): on a spread, a chapter gone to on the right
    /// page, not the facing page's first word. It's the place saved, and where a bookmark goes; `placeQuote` starts at it.
    @ObservationIgnored private var keptOffset = 0
    @ObservationIgnored private var placeQuote: String?
    @ObservationIgnored private var placePrefix: String?
    private(set) var back: Position?
    private(set) var backLabel: String?
    /// The way back, named by the page it returns to.
    var backName: String { backLabel.map { "Back to Page \($0)" } ?? "Back" }

    var settings = ReaderSettings.saved {
        willSet { if newValue.theme != settings.theme || newValue.layout != settings.layout { crossfade() } }
        didSet {
            guard settings != oldValue else { return }
            ReaderSettings.saved = settings
            call("settings", settingsJSON)
            if settings.theme != oldValue.theme { drawPDFMarks() }
        }
    }
    /// The Mac is in Dark Mode. The page follows it, unless the theme is Night, which is always dark.
    private(set) var systemDark = NSApp.effectiveAppearance.isDark {
        willSet { if newValue != systemDark { crossfade() } }
        didSet { if systemDark != oldValue { call("settings", settingsJSON); drawPDFMarks() } }
    }
    @ObservationIgnored private var appearanceWatch: NSKeyValueObservation?
    /* ─────────────────────────────────────────────────────────
     * A NEW THEME OR LAYOUT, OR THE MAC TURNING DARK
     *
     *    0ms   the click: the new look is laid out under a picture of the old one
     *   80ms   the window fades to it; the paper under the sidebar's glass changes along
     *  480ms   done
     * ───────────────────────────────────────────────────────── */
    /// The wait gives PDFKit time to draw the new page, which it does in pieces, in the background: a fade begun at
    /// once showed the page hold its old colours, then drop to the new ones a third of the way in.
    static let fade = (wait: 0.08, length: 0.4)
    /// The paper under the sidebar's glass: the glass is drawn live by the system, outside the window's fade, and
    /// takes its tint from what's beneath. Cut over, the sidebar went half dark on the click, before the page moved.
    static let paperFade = Animation.easeInOut(duration: fade.length).delay(fade.wait)

    /// A new theme or layout fades in over the whole window at once, as in Books. Cut over, the window and the
    /// margins changed first and a PDF's pages a moment later: a sepia page stood in a black window, then a white one.
    private func crossfade() {
        guard let layer = (web ?? pdfView)?.window?.contentView?.layer else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.beginTime = CACurrentMediaTime() + Self.fade.wait
        fade.fillMode = .backwards
        fade.duration = Self.fade.length
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "settings")
    }
    var dark: Bool { settings.theme == .night || systemDark }
    var paper: Color { settings.theme.background(dark: dark) }
    /// The words selected, which the page holds lit for the ask field beside them.
    var selection: PageSelection? {
        didSet {
            guard pdf == nil, selection?.start != oldValue?.start || selection?.end != oldValue?.end else { return }
            if let s = selection { call("keepLit", s.start, s.end) } else { call("letGo") }
        }
    }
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
                    logEvent(.unhighlighted, at: h.position, ref: h.id)
                } else if h.note != noteAtOpen {
                    logEvent(.noted, at: h.position, ref: h.id, ["note": h.note])
                }
            }
            if oldValue != nil, openMark != oldValue { noting = nil }
            if openMark != oldValue { noteAtOpen = openMark.flatMap { mark($0.id)?.note }; asking = false; showAskDots() }
        }
    }
    /// The open card shows Ask instead of the note. Any way the card closes ends it.
    var asking = false { didSet { if asking != oldValue { showAskDots() } } }

    /// What the margin ask is about: words selected and not yet kept, or a highlight.
    enum AskTarget: Equatable { case words(PageSelectionKey), mark(UUID) }
    /// The margin ask's one piece of glass: a field beside the words, his first question on its way, or the exchange.
    enum AskStage: Equatable { case hidden, field(AskTarget), thinking(UUID), answer(UUID) }

    var askStage: AskStage {
        if asking, let ref = openMark {
            let turns = talks[ref.id] ?? []
            if turns.isEmpty { return .field(.mark(ref.id)) }
            if turns.count == 1, turns[0].answer.isEmpty, !turns[0].failed { return .thinking(ref.id) }
            return .answer(ref.id)
        }
        // A note's card is its own.
        if openMark == nil, let s = selection { return .field(.words(PageSelectionKey(s))) }
        return .hidden
    }

    /// Stands in for the gateway's answer when set: the tests', or the sample answers the design is reviewed with.
    @ObservationIgnored var reply: ((Depth, String) async -> AskTurn?)?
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
    /// The figure on its way to opening large, and the book's drawings drawn so far, by their path in it.
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var drawings: [String: NSImage] = [:]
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
    @ObservationIgnored private var showMarks: [ShowMark] = []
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
    private let kept: BookNotes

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
            contents = pdfContents(doc, labels: pageLabels)
        }
        indents = Self.indents(contents)
        if let p = record.position {
            spine = p.spine
            offset = p.offset
            loadTarget = .offset(p.offset)
        }
        kept = BookNotes(in: library.notesFolder, book: record.id)
        marks = (kept.load(.highlights) ?? []).sorted(by: Highlight.inBook)
        // Words saved before the page read them out a paragraph a line still have empty lines between paragraphs.
        for i in marks.indices { marks[i].text.replace(/[ \t]*\n(?:[ \t]*\n)+/, with: "\n") }
        bookmarks = kept.load(.bookmarks) ?? []
        talks = kept.load(.talks) ?? [:]
        holes = kept.load(.holes) ?? []
        nest()
        updateCurrentEntry(nil)
        _ = searchIndex()
        showMes = FigureWriter.figures(FigureWriter.shared.folder, book: record.id)
        // A book with a figure gets the view it opens in now, so the first figure opened needn't wait for it.
        if !showMes.isEmpty { _ = stage }
        if Practice.pending == record.id { Practice.pending = nil; practicing = true }
        listen()
        #if DEBUG
        // The margin ask's design is reviewed with sample answers, without a key.
        if let sample = ProcessInfo.processInfo.environment["DISCE_ASK_SAMPLE"], ["1", "worst"].contains(sample) {
            reply = { [weak self] depth, q in await self?.sampleAnswer(depth, q, worst: sample == "worst") }
        }
        #endif
    }

    #if DEBUG
    /// A made-up answer after 1.9 s, quoting the first eight words of the passage asked about, as a real one quotes.
    /// A question with "fail" in it fails the first time, for Try Again. A question or a check has something from
    /// beyond the book, and Explain It offers a figure, so every part of the answer can be seen.
    /// `worst` gives the longest real answers have: page links from three chapters with long names, a long pointer
    /// ahead, a long aside from beyond the book, a long figure idea and an address that can't wrap.
    private func sampleAnswer(_ depth: Depth, _ q: String, worst: Bool = false) async -> AskTurn? {
        try? await Task.sleep(for: .seconds(1.9))
        guard let id = thinking, let h = mark(id) else { return nil }
        if q.localizedCaseInsensitiveContains("fail"), !sampleFailed.contains(q) {
            sampleFailed.insert(q)
            return AskTurn(depth: depth, question: q, failed: true, trouble: "This Mac is offline.")
        }
        let quote = h.text.split(whereSeparator: \.isWhitespace).prefix(8).joined(separator: " ")
        if worst {
            let chapters = ["Chapter 3 \u{00B7} The Surprising Persistence of Exponential Backoff in Distributed Consensus",
                            "Chapter 11 \u{00B7} Benachrichtigungseinstellungen und Zustellgarantien", "Appendix B"]
            return AskTurn(depth: depth, question: q,
                           answer: "Each token\u{2019}s weights add up to one, so when there are thousands of them most must be tiny: \u{201C}\(quote)\u{201D}. The full derivation is at https://example.com/papers/attention-is-all-you-need/appendix-b/scaled-dot-product-derivation?version=v7#equation-4 if you want it, but the book\u{2019}s point is only that the sum is fixed.",
                           cites: chapters.enumerated().map { i, c in Cite(quote: quote, spine: h.spine, offset: h.start, page: "\(212 + i * 97)", chapter: c) },
                           beyond: "Practitioners sometimes call this attention dilution. With very long contexts, models are trained with tricks such as attention sinks or sparse patterns so that the few tokens that matter aren\u{2019}t drowned out by thousands of near-zero weights, but the book doesn\u{2019}t cover them.",
                           ahead: Signpost(chapter: "Chapter 14 \u{00B7} Long Contexts, Sliding Windows and Why Memory Grows Quadratically", spine: h.spine, offset: h.start, page: "301"),
                           show: "how a fixed total spreads thinner across ten, a hundred and ten thousand tokens")
        }
        let lead = switch depth {
        case .hint: "Look at what the passage leaves to you, and ask what follows from it."
        case .simpler: "Take a small case first, one you could hold in your head."
        default: "This is a sample answer, so the design can be judged without a key."
        }
        return AskTurn(depth: depth, question: q,
                       answer: lead + " It rests on the book\u{2019}s own words, \u{201C}\(quote)\u{201D}, and says no more than they do.",
                       cites: [Cite(quote: quote, spine: h.spine, offset: h.start, page: h.page)],
                       beyond: [.question, .check].contains(depth) ? "Outside the book, this is a sample of what general knowledge would add, kept apart from its answer." : "",
                       show: depth == .explain ? "how the weights spread as the text grows" : nil)
    }
    @ObservationIgnored private var sampleFailed: Set<String> = []
    #endif

    /// Follows what the library, the writers and the Mac announce while the window is open.
    private func listen() {
        NotificationCenter.default.addObserver(forName: .disceGo, object: record.id, queue: .main) { [weak self] n in
            guard let s = n.userInfo?["spine"] as? Int, let o = n.userInfo?["offset"] as? Int else { return }
            let spot = n.userInfo?["spot"] as? String
            MainActor.assumeIsolated { self?.go(place: Position(spine: s, offset: o), spot: spot) }
        }
        NotificationCenter.default.addObserver(forName: .discePractice, object: record.id, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startPractice() }
        }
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
        appearanceWatch = NSApp.observe(\.effectiveAppearance) { [weak self] app, _ in
            MainActor.assumeIsolated { self?.systemDark = app.effectiveAppearance.isDark }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    /// A printed page given the book's length, as in "12 of 240". A page in Roman numerals comes before the count.
    func numbered(_ label: String) -> String {
        Int(label) != nil ? printedPages.map { "\(label) of \($0)" } ?? label : label
    }

    /// The contents row an entry is on.
    private func row(_ entry: Int?) -> Int? { contents.firstIndex { $0.id == entry } }

    var chapterTitle: String {
        guard var i = row(currentEntry) else { return record.title }
        // A section's chapter names the place better than the section alone.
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
        uncover()
        guard let e = contents.first(where: { $0.id == id }), e.id != currentEntry || e.spine != spine else { return }
        // The row clicked is the one selected, at once, as in Preview; the page catches up after.
        chosen = id
        currentEntry = id
        rememberForBack()
        show(e.spine, e.target, entry: e.id)
    }

    /// Practice, or what he saved, gives the page back.
    private func uncover() {
        practicing = false
        digging = false
        focus = nil
    }

    /// A PDF's own link is about to move the page.
    func followingLink() { rememberForBack() }

    /// Keeps the page he is on for Back, just before a jump away from it.
    private func rememberForBack() {
        back = Position(spine: spine, offset: pdf == nil ? offset : page)
        backLabel = pageLabel
        jumped = true
    }

    /// Puts a place in front: a PDF's page, a spot in the open file, or one in another file, once it has loaded.
    /// `entry` is the contents entry that is the place, when one is.
    private func show(_ s: Int, _ target: Target, entry: Int? = nil) {
        if let pdfView, let p = pdf?.page(at: s) {
            pdfView.go(to: p)
        } else if s == spine {
            call("goTo", js(target), entry)
        } else {
            load(s, target)
            loadEntry = entry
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
        uncover()
        rememberForBack()
        let s = stops[i]
        show(s.spine, s.target)
    }

    func goBack() {
        guard let b = back else { return }
        // A jump like any other: over Practice or what he saved, it gives the page back, not moves it unseen.
        uncover()
        back = nil
        jumped = true
        show(b.spine, .offset(b.offset))
    }

    func next() { if let pdf = pdfView as? PagedPDFView { pdf.turn(1) } else { call("next") } }
    func previous() { if let pdf = pdfView as? PagedPDFView { pdf.turn(-1) } else { call("prev") } }

    /// Where he turned on past the last page. Until he leaves that page, its foot says the book is finished, or, when
    /// he only skimmed there, offers to mark it.
    private(set) var endAt: Position?
    var finished: Bool { library.record(record.id)?.finished != nil }

    /// The file the book's own text ends in, before any license added after it.
    private var storyEnd: Int { epub?.storyEnd ?? 0 }

    /// A forward turn with no page left. The book is finished if he read most of it; the last page alone says only
    /// where he is.
    func reachedEnd() {
        guard endAt == nil else { return }
        let at = here
        Task {
            await finishIfRead()
            if here == at { endAt = at }
        }
    }

    /// Marks the book finished once he has really read as much of it as a chapter's check asks of a chapter.
    private func finishIfRead() async {
        guard !finished else { return }
        // What he has just read goes in the log, to be counted with the rest.
        settle()
        let spells = log.reads(book: record.id), isPDF = pdf != nil
        guard !spells.isEmpty else { return }
        let passages = await searchIndex().value.passages
        let share = await Task.detached { Reading.share(of: passages, spells, pdf: isPDF) }.value
        if share >= Self.checkRead { library.setFinished(record.id, true) }
    }

    /// He says it's finished, however much of it he read here.
    func markFinished() { library.setFinished(record.id, true) }

    /// He only looked at the end: the book goes back among those he's reading.
    func keepReading() {
        library.setFinished(record.id, false)
        endAt = nil
    }

    /// A link inside the book: another file of the spine, maybe a spot in it.
    func follow(_ url: URL) {
        guard let epub else { return }
        let path = url.bookPath
        guard let s = epub.spine.firstIndex(of: path) else { return }
        rememberForBack()
        show(s, url.fragment.map(Target.id) ?? .start)
    }

    /// \u201CGo to Note\u201D: the note in its own chapter, with Back to where the marker was.
    func goTo(_ note: Footnote) {
        guard let s = note.spine else { return }
        footnote = nil
        rememberForBack()
        show(s, .id(note.id))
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
                let r = line.bounds(for: pg), edge = pg.bounds(for: pdfView.displayBox)
                let x = r.minX > edge.midX ? (r.maxX + edge.maxX) / 2 : (edge.minX + r.minX) / 2
                // Two figures for the same words sit one under the other, not on top of each other.
                var at = CGPoint(x: x, y: r.midY)
                while out.contains(where: { $0.page == i && abs($0.at.x - at.x) < 16 && abs($0.at.y - at.y) < 16 }) { at.y -= 18 }
                out.append(ShowMark(id: s.id, title: s.title, page: i, at: at, coming: s.coming))
            }
        }
        showMarks = out
        (pdfView as? PagedPDFView)?.showMarks(out, paper: paper) { [weak self] in self?.openShowMe($0) }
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
        b.spine.map { Double(b.size($0)) }
    }

    /// PDFKit turned the page, or a slide is about to land on `index`, which PDFKit hears of only once it stops.
    func pdfPageChanged(to index: Int? = nil) {
        guard let pdfView, let pdf, let i = index ?? pdfView.currentPage.map(pdf.index(for:)) else { return }
        // A page turn closes the figure open on the page before, as on a book's page.
        if i != page { pdfMoved(); figure = nil; figureOpen = false }
        let readOn = !jumped && i > page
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
        // Two pages side by side: the last spread can start a page before the end.
        if readOn, page + ((pdfView as? PagedPDFView)?.perSpread ?? 1) >= pdf.pageCount { Task { await finishIfRead() } }
        placeShowMarks()
    }

    // MARK: - Messages from the page

    func receive(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "ready": pageReady()
        case "place": placed(m)
        case "scrolled":
            clearLight()
            // In the scroll layout the words slide out from under the capsule and card, so they close, as in a PDF.
            if selection != nil { selection = nil }
            if openMark != nil { openMark = nil }
        case "edge": turnPast(m["dir"] as? Int ?? 1)
        case "entered":
            (web as? BookWeb)?.slideAway(dir: m["dir"] as? Int ?? 1)
        case "context":
            let id = (m["id"] as? String).flatMap(UUID.init(uuidString:))
            guard let web, let menu = contextMenu(mark: id, at: id == nil ? selection?.rect : rect(m["rect"])) else { return }
            popUp(menu, m, in: web)
        case "figureContext": figureContext(m)
        case "select": selected(m)
        case "pages": fillPrintedPages(m)
        case "tapHighlight":
            guard let s = m["id"] as? String, let id = UUID(uuidString: s) else { return }
            selection = nil
            markRect = rect(m["rect"])
            openMark = MarkRef(id: id)
        case "note": openNote(m)
        case "tapAsk":
            guard let s = m["id"] as? String, let id = UUID(uuidString: s) else { return }
            openAsk(id, at: rect(m["rect"]))
        case "figure": openFigure(m)
        case "anchors": reanchor(m)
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

    /// The file is laid out enough to take its marks, its settings and the place to open at.
    private func pageReady() {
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
        if spine >= storyEnd { start["last"] = true }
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
    }

    /// The page in front changed, or was laid out again.
    private func placed(_ m: [String: Any]) {
        let newPage = m["page"] as? Int ?? 0
        let samePage = newPage == page
        let was = library.record(record.id)?.position
        // The card and capsule belong to words on this page; a page turn closes them.
        if newPage != page { openMark = nil; selection = nil; footnote = nil; figure = nil; figureOpen = false }
        offset = m["offset"] as? Int ?? 0
        pageEnd = m["end"] as? Int ?? offset
        keptOffset = m["kept"] as? Int ?? offset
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
        let readOn = !jumped && was.map { $0 < Position(spine: spine, offset: keptOffset) } ?? false
        let before = currentEntry
        updateCurrentEntry(m["entry"] as? Int)
        noteSectionEnd(from: before)
        moved()
        offerAgain()
        if let e = endAt, e != Position(spine: spine, offset: offset) { endAt = nil }
        library.setPosition(record.id, Position(spine: spine, offset: keptOffset), progress: progress)
        if readOn, m["atEnd"] as? Bool == true, spine >= storyEnd {
            // Scroll has no page to turn past: its last words are the end.
            if settings.layout == .scroll { reachedEnd() } else { Task { await finishIfRead() } }
        }
        revealPending()
        clearLight()
        if samePage, askStage != .hidden { Task { await followAskWords(); await lightReading() } }
    }

    /// A turn past the first or last page of the file: on to the chapter that way.
    private func turnPast(_ dir: Int) {
        // The story's last page is the book's end, though a license may follow it: a turn past it says so, and the
        // next turn goes on.
        let past = dir > 0 && spine == storyEnd && endAt == nil
        guard let epub, epub.spine.indices.contains(spine + dir), !past else {
            if dir > 0 { reachedEnd() }
            call("settle")
            return
        }
        let next: @MainActor () -> Void = { [self] in if dir > 0 { load(spine + 1, .start) } else { load(spine - 1, .end) } }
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
                MainActor.assumeIsolated { next() }
                // Should the chapter never say it's ready, the page doesn't stay blank.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if web.alphaValue < 1 { self?.fadingIn = false; web.alphaValue = 1 }
                }
            }
        } else { next() }
    }

    /// A right click on a figure.
    private func figureContext(_ m: [String: Any]) {
        guard let web, let epub, let src = m["src"] as? String, let url = URL(string: src) else { return }
        let path = url.bookPath
        let words = figureWords(m, path), at = spine
        Task {
            let image = await picture(path, in: epub)
            guard spine == at else { return }
            popUp(figureMenu(words, image: image), m, in: web)
        }
    }

    private func selected(_ m: [String: Any]) {
        guard let text = m["text"] as? String, let start = m["start"] as? Int, let end = m["end"] as? Int else { return }
        openMark = nil
        moved()
        selection = PageSelection(text: text, start: start, end: end, rect: rect(m["rect"]),
                                  prefix: m["prefix"] as? String, suffix: m["suffix"] as? String, page: m["page"] as? String)
    }

    /// Highlights saved without a printed page, given theirs by the page they are on.
    private func fillPrintedPages(_ m: [String: Any]) {
        guard let pairs = m["pages"] as? [[Any]] else { return }
        var changed = false
        for p in pairs {
            guard let s = p.first as? String, let id = UUID(uuidString: s), let label = p.last as? String,
                  let i = marks.firstIndex(where: { $0.id == id }), marks[i].page == nil else { continue }
            marks[i].page = label
            changed = true
        }
        if changed { saveMarks(redraw: false) }
    }

    /// A note's marker clicked: the note in a card, or its place when it isn't one.
    private func openNote(_ m: [String: Any]) {
        guard let href = m["href"] as? String, let url = URL(string: href) else { return }
        let path = url.bookPath
        guard let epub, let id = url.fragment,
              let note = epub.footnote(path, id, from: epub.spine[spine], marker: m["marker"] as? String ?? "") else { follow(url); return }
        selection = nil
        openMark = nil
        footnoteRect = rect(m["rect"])
        footnote = note
    }

    private func openFigure(_ m: [String: Any]) {
        guard let epub, let src = m["src"] as? String, let url = URL(string: src),
              case let path = url.bookPath else { return }
        selection = nil
        openMark = nil
        footnote = nil
        let caption = m["caption"] as? String ?? "", from = rect(m["rect"]), words = figureWords(m, path)
        let lines = m["lines"] as? Bool == true, place = (spine, page)
        opening?.cancel()
        opening = Task {
            // The page may have turned, or another figure been clicked, while a drawing was being drawn.
            guard let image = await picture(path, in: epub), !Task.isCancelled, place == (spine, page) else { return }
            figureOpen = false
            figure = Figure(image: image, caption: caption, from: from, scalable: lines,
                            drawing: BookDrawing.isDrawing(path) ? (lines ? .lines : .other) : nil, words: words)
        }
    }

    /// The page found saved words at a new offset (or filled in their context for the first time).
    private func reanchor(_ m: [String: Any]) {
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
    }

    /// Opens a menu where the page says the pointer is.
    private func popUp(_ menu: NSMenu, _ m: [String: Any], in web: WKWebView) {
        let p = NSPoint(x: m["x"] as? Double ?? 0, y: m["y"] as? Double ?? 0)
        DispatchQueue.main.async {
            menu.popUp(positioning: nil, at: web.isFlipped ? p : NSPoint(x: p.x, y: web.bounds.height - p.y), in: web)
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
        let i = row(currentEntry)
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
            let d = e.fields
            return d["first"] as? Bool == true ? d["right"] as? Bool : nil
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
        guard let ref = h.figure else { return showMe(Self.spot(h), idea: idea) }
        Task {
            let picture = await figurePNG(h).map { FigureWriter.Picture(ref: ref, png: $0) }
            guard picture != nil || !h.wordless else { ShowMeStatus.shared.asked[record.id] = .failed(nil); return }
            showMe(Self.spot(h), picture: picture, idea: idea)
        }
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
        openMark = nil
        if figureOpen { closeFigure() }
        clearSelection()
        ShowMeStatus.shared.asked[record.id] = .drawing
        let request = FigureWriter.Request(book: record.id, level: figureLevel, reader: figureReader, asked: what, chunks: chunks)
        Task(priority: .userInitiated) { await FigureWriter.shared.prepare(request) }
    }

    /// The text of a contents entry and the entries under it, cut into sections.
    private func sections(of id: Int) -> (@Sendable () -> [Chunk])? {
        guard let i = row(id) else { return nil }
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

    private func clearSelection() {
        selection = nil
        call("clearSelection")
        pdfView?.clearSelection()
    }

    /// Selected words as a highlight of them, not yet kept.
    private func highlight(_ s: PageSelection, _ meaning: Meaning) -> Highlight {
        let first = s.spine ?? spine
        return Highlight(spine: first, start: s.start, end: s.end, endSpine: s.endSpine == first ? nil : s.endSpine,
                         text: s.text, meaning: meaning, prefix: s.prefix, suffix: s.suffix, figure: s.figure,
                         page: pdf == nil ? s.page ?? pageLabel : nil)
    }

    /// `then` runs once the highlight is kept and its card open, with its identity: for words joined to an older
    /// highlight in a book, that's after the page has read out the joined words.
    func mark(_ meaning: Meaning, openNote: Bool = false, ask: Bool = false, then: ((UUID) -> Void)? = nil) {
        guard let s = selection else { return }
        if figureOpen { closeFigure() }
        // Ask marks its words a Question on its own; he didn't pick that colour, so the next highlight keeps his.
        if !ask { lastMeaning = meaning }
        var h = highlight(s, meaning)
        // Words that run into a highlight join it, as in Books: one highlight over both, in the meaning just
        // picked. It keeps the earliest one's identity, so its Ask conversation and practice stay with it, and
        // every note. Words wholly inside a highlight of another meaning, or around one, don't: each keeps its own.
        let joined = marks.filter { Self.overlap($0, h) && !$0.holds(h) && !h.holds($0) }
        if let keep = joined.first {
            let all = joined + [h]
            let from = all.min { ($0.spine, $0.start) < ($1.spine, $1.start) }!
            let to = all.max { ($0.lastSpine, $0.end) < ($1.lastSpine, $1.end) }!
            h.id = keep.id
            h.created = keep.created
            (h.spine, h.start, h.prefix, h.page) = (from.spine, from.start, from.prefix, from.page ?? h.page)
            (h.end, h.suffix) = (to.end, to.suffix)
            h.endSpine = to.lastSpine == h.spine ? nil : to.lastSpine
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
        let waits = !joined.isEmpty && pdf == nil && web != nil
        if waits, let web {
            web.evaluateJavaScript("window.disce && disce.words(\(h.start), \(h.end))") { r, _ in
                var h = h
                if let t = r as? String, !t.isEmpty { h.text = t }
                lay(h)
                then?(h.id)
            }
        } else { lay(h) }
        Sound.mark.play()
        logHighlighted(h)
        clearSelection()
        // The highlight says what it told the tutor, for a moment, unless a card opens on it and says so itself.
        if !openNote && !ask { say(Said(text: meaning.name, meaning: meaning)) }
        if openNote || ask {
            markRect = s.rect
            openMark = MarkRef(id: h.id)
            asking = ask
            if openNote, joined.isEmpty { noting = h.id }
        }
        if !waits { then?(h.id) }
    }

    /// Two highlights share words: one starts before the other ends, in reading order. A figure highlighted itself
    /// shares none, so it is only ever the same as itself.
    static func overlap(_ a: Highlight, _ b: Highlight) -> Bool {
        a.wordless || b.wordless ? a.spine == b.spine && a.figure == b.figure :
        (a.spine, a.start) < (b.lastSpine, b.end) && (b.spine, b.start) < (a.lastSpine, a.end)
    }
    private func longest(_ all: [Highlight]) -> String { all.map(\.text).max { $0.count < $1.count } ?? "" }

    // MARK: - Ask

    /// Asks the book about the open card's passage. His question shows at once; the answer follows, resting on the
    /// book's words around it. False when it can't be asked yet, such as while another passage's answer is on its way.
    @discardableResult func ask(_ depth: Depth, _ question: String) -> Bool {
        guard let ref = openMark else { return false }
        return ask(depth, question, about: ref.id)
    }

    /// Selected words asked about: kept as a question only now, with the question sent, so words he only selected,
    /// or asked nothing about, leave no highlight. False, changing nothing, when there are no words or question, or
    /// another passage's answer is still on its way.
    @discardableResult func askSelected(_ depth: Depth, _ question: String) -> Bool {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selection != nil, !q.isEmpty, thinking == nil else { return false }
        mark(.question, ask: true) { [weak self] id in self?.ask(depth, q, about: id) }
        return true
    }

    /// Where the glass goes in a page layer of `size`, for the words selected or the open passage.
    func askPlace(in size: CGSize) -> AskPlace? {
        let words: CGRect, last: Int?
        if asking, let ref = openMark, let h = mark(ref.id) { words = markRect; last = h.lastSpine }
        else if openMark == nil, let s = selection { words = s.rect; last = s.endSpine ?? s.spine }
        else { return nil }
        guard !words.isEmpty else { return nil }
        if let pdf {
            // The column is the page's own text, as for a note's marker, on the page the words end on.
            var column = 0...size.width
            if let page = last.flatMap(pdf.page(at:)), let text = page.selection(for: page.bounds(for: .cropBox))?.bounds(for: page) {
                let r = pdfRect(text, on: page)
                if r.width > 0 { column = r.minX...r.maxX }
            }
            return AskPlace(size: size, top: PageArea.bar, words: words, column: column)
        }
        let paged = settings.layout != .scroll
        return AskPlace(size: size, top: paged ? 0 : PageArea.bar, words: words,
                        column: AskPlace.bookColumn(words: words, width: size.width, layout: settings.layout, type: settings.size))
    }

    /// The middle of a passage's question dot, which the glass folds into; nil when it isn't on this page.
    func askDot(_ id: UUID, in size: CGSize) -> CGPoint? {
        guard let h = mark(id) else { return nil }
        if pdf != nil {
            let dot = pdfMarks[id]?.first { ($0 as? MarkAnnotation)?.shape == .asked }
            return dot.map { let r = pdfRect($0); return CGPoint(x: r.midX, y: r.midY) }
        }
        guard h.spine == spine, openMark?.id == id, let place = askPlace(in: size) else { return nil }
        let words = place.words, line = min(words.height, settings.size * 1.2)
        return CGPoint(x: place.column.upperBound + (settings.layout == .scroll ? 17.5 : 13.5),
                       y: words.minY + line / 2 + (h.note.isEmpty ? 0 : 18))
    }

    /// The lines of the open passage, else of the words selected, on screen in the page layer's coordinates.
    func askLines() async -> [CGRect] {
        if pdf != nil {
            guard let v = pdfView else { return [] }
            let lines: [CGRect] = if let id = openMark?.id {
                (pdfMarks[id] ?? []).compactMap { ($0 as? MarkAnnotation)?.shape == .line ? pdfRect($0) : nil }
            } else {
                v.currentSelection?.selectionsByLine().map(pdfRect) ?? []
            }
            return Self.lines(lines, in: CGRect(origin: .zero, size: v.bounds.size))
        }
        return await scriptLines("askLines", openMark?.id.uuidString ?? NSNull())
    }

    /// Where the words an answer quotes stand on screen; none when they aren't in view. Never moves the page.
    func quoteLines(_ cite: Cite) async -> [CGRect] {
        if let pdf {
            // Found as a page link finds them, in the page's words with its formulas back in place.
            guard let v = pdfView, let page = pdf.page(at: cite.spine), v.visiblePages.contains(page),
                  let sel = Self.selection(cite.quote, near: cite.offset, on: page) else { return [] }
            return Self.lines(sel.selectionsByLine().map(pdfRect), in: CGRect(origin: .zero, size: v.bounds.size))
        }
        guard cite.spine == spine else { return [] }
        return await scriptLines("quoteLines", cite.offset, cite.quote)
    }

    private func scriptLines(_ fn: String, _ args: Any...) async -> [CGRect] {
        guard let web, let data = try? JSONSerialization.data(withJSONObject: args) else { return [] }
        let v = try? await web.evaluateJavaScript("window.disce ? disce.\(fn)(...\(String(decoding: data, as: UTF8.self))) : []")
        return (v as? [[Double]] ?? []).compactMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
    }

    /// Light on the page: the passage while its first question is answered, and the words a page link under an
    /// answer rests on while it is pointed at. Both are in the page layer's coordinates.
    private(set) var readingLines: [CGRect] = []
    private(set) var litLines: [CGRect] = []
    private(set) var quoteLit = false
    @ObservationIgnored private var pointedAt: Cite?

    /// The passage lit while his first question about it is answered; nothing at any other stage.
    func lightReading() async {
        guard case .thinking = askStage else { readingLines = []; return }
        let lines = await askLines()
        if case .thinking = askStage { readingLines = lines }
    }

    /// A page link pointed at, or let go: its words light where they stand, if they're in view. A reply that comes
    /// after the pointer has left is dropped.
    func light(_ cite: Cite, _ on: Bool) async {
        guard on else {
            if pointedAt == cite { pointedAt = nil; quoteLit = false }
            return
        }
        pointedAt = cite
        let lines = await quoteLines(cite)
        guard pointedAt == cite, !lines.isEmpty else { return }
        litLines = lines
        quoteLit = true
    }

    /// The words moved under the light: a page turned, scrolled or laid out again.
    private func clearLight() {
        readingLines = []
        litLines = []
        quoteLit = false
        pointedAt = nil
    }

    /// Lines in view, a line's pieces joined into one box.
    nonisolated static func lines(_ boxes: [CGRect], in view: CGRect) -> [CGRect] {
        var out: [CGRect] = []
        for b in boxes where b.width > 1 && b.intersects(view) {
            if let i = out.firstIndex(where: { abs($0.minY - b.minY) < 4 && b.minX <= $0.maxX + 30 && b.maxX >= $0.minX - 30 }) {
                out[i] = out[i].union(b)
            } else { out.append(b) }
        }
        return out
    }

    /// The page laid out again with the glass open, as when the window or sidebar changes size: the glass follows its
    /// words to where they are now, keeping to the column the last of them is in.
    private func followAskWords() async {
        let lines = await askLines()
        guard let last = lines.last, askStage != .hidden else { return }
        let width = web?.bounds.width ?? 0
        let column = settings.layout == .scroll ? CGFloat.infinity : (width + 64) / CGFloat(max(1, sideBySide))
        func on(_ r: CGRect) -> Int { column.isFinite ? Int((r.midX / column).rounded(.down)) : 0 }
        let words = lines.filter { on($0) == on(last) }.reduce(CGRect.null) { $0.union($1) }
        if asking, openMark != nil { markRect = words } else if var s = selection { s.rect = words; selection = s }
    }

    /// A new value puts the caret in the margin ask's field.
    private(set) var askFocus = 0

    /// Typing over the page, or Ask chosen, goes to the field: a figure open large gives way first.
    func focusAsk() {
        if figure != nil { closeFigure() }
        askFocus += 1
    }

    /// The glass put away: an open exchange folds into its dot, and words only selected are let go.
    func putAwayAsk() {
        if asking { openMark = nil } else { clearSelection() }
    }

    @discardableResult private func ask(_ depth: Depth, _ question: String, about id: UUID) -> Bool {
        guard let h = mark(id), thinking == nil else { return false }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return false }
        // Tried again, a question that failed is asked in its own place.
        if let last = talks[h.id]?.last, last.failed, last.question == q, last.depth == depth { talks[h.id]?.removeLast() }
        let before = talks[h.id] ?? []
        talks[h.id, default: []].append(AskTurn(depth: depth, question: q))
        thinking = h.id
        // Its dot is drawn now, so the glass has somewhere to fold into however soon it closes.
        if before.isEmpty { call("highlights", marksJSON); drawPDFMarks() }
        let around = context(h)
        let outline = outline(at: h.spine)
        let index = searchIndex()
        Task {
            let figure = await figurePNG(h)
            // The rest of the book, found on this Mac: what he has read before the text around his passage, and where
            // a later chapter takes the question up.
            var earlier: [Passage] = [], ahead: Passage?
            if let first = around.first, let last = around.last {
                let own = around.last { ($0.spine, $0.start) <= (h.spine, h.start) } ?? first
                (earlier, ahead) = await index.value.related(
                    to: h.wordless ? q : q + " " + h.text, from: Position(spine: first.spine, offset: first.start),
                    to: Position(spine: last.spine, offset: last.start), chapterKey: own.chapterKey, most: Grounding.askEarlier)
            }
            var t = if let reply { await reply(depth, q) } else {
                await Gateway.shared.ask(depth, question: q, selected: h.wordless ? "" : h.text, around: around, earlier: earlier,
                                         outline: outline, before: before, figure: figure)
            }
            if let ahead { t?.ahead = Signpost(chapter: ahead.chapter, spine: ahead.spine, offset: ahead.start, page: ahead.page) }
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
            logEvent(.asked, at: h.position, ref: h.id,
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
        logEvent(.recolored, at: marks[i].position, ref: id, ["meaning": meaning.rawValue])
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
    /// Where each block of a file starts, by file, as the sidebar reads them for every highlight.
    @ObservationIgnored private var blockStarts: [Int: [Int]] = [:]

    /// How far a highlight's paragraph reaches before and after its words, so its sidebar row stays in it.
    func paragraph(of h: Highlight) -> (before: Int, after: Int)? {
        guard let epub, epub.spine.indices.contains(h.spine), !h.wordless else { return nil }
        if blockStarts[h.spine] == nil { blockStarts[h.spine] = epub.plainText(h.spine).blocks }
        guard let blocks = blockStarts[h.spine], let start = blocks.last(where: { $0 <= h.start }) else { return nil }
        let next = blocks.first { $0 >= h.end && $0 > start } ?? Int.max
        return (h.start - start, next == Int.max ? Int.max : next - h.end)
    }

    func page(of h: Highlight) -> String? {
        guard pdf != nil else { return h.page }
        return pageLabels.indices.contains(h.spine) ? pageLabels[h.spine] : nil
    }

    func remove(_ id: UUID) {
        removed = mark(id)
        if let h = removed { logEvent(.unhighlighted, at: h.position, ref: id) }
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
        logHighlighted(h)
    }

    /// Goes to a highlight's words and opens its card there.
    func go(mark h: Highlight) {
        uncover()
        rememberForBack()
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
        let b = Bookmark(spine: spine, offset: pdf == nil ? keptOffset : 0, page: pageLabel, chapter: chapterTitle,
                         quote: pdf == nil ? placeQuote : nil, prefix: pdf == nil ? placePrefix : nil)
        bookmarks.append(b)
        Sound.pin.play()
        logEvent(.bookmarked, at: b.position, ref: b.id)
        bookmarks.sort { $0.position < $1.position }
        saveBookmarks()
    }

    /// Removes a bookmark, with ⌘Z to put it back: one on a page far from here is otherwise lost to a slip.
    func removeBookmark(_ id: UUID) {
        guard let b = bookmarks.first(where: { $0.id == id }) else { return }
        logEvent(.unbookmarked, at: b.position, ref: id)
        bookmarks.removeAll { $0.id == id }
        saveBookmarks()
        offerUndo("Remove Bookmark") { m in
            guard !m.bookmarks.contains(where: { $0.id == b.id }) else { return }
            m.bookmarks.append(b)
            m.bookmarks.sort { $0.position < $1.position }
            m.saveBookmarks()
            m.logEvent(.bookmarked, at: b.position, ref: b.id)
        }
    }

    func go(bookmark b: Bookmark) {
        uncover()
        openMark = nil
        rememberForBack()
        show(b.spine, .anchor(b.id.uuidString, b.offset))
    }

    /// Goes to a place from outside the book, such as a practice card's \u{201C}Open in Book\u{201D}. With `spot` (the
    /// card's words, from its citation), those words light up there for a moment.
    func go(place p: Position, spot: String? = nil) {
        rememberForBack()
        if let pdfView, let pg = pdf?.page(at: p.spine) {
            guard let spot, let sel = Self.selection(spot, near: p.offset, on: pg) else { pdfView.go(to: pg); return }
            pdfView.go(to: sel)
            spotlight(sel, in: pdfView)
        } else if let spot {
            if p.spine == spine { call("spot", p.offset, spot) } else { load(p.spine, .offset(p.offset)); pendingSpot = (p.offset, spot) }
        } else {
            show(p.spine, .offset(p.offset))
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
        rememberForBack()
    }

    /// A card's words on a PDF page: found word for word near the card's offset, or, when the PDF breaks a word
    /// across lines differently from the card, its first words.
    private static func selection(_ words: String, near offset: Int, on page: PDFPage) -> PDFSelection? {
        let read = PDFReading(page), text = read.text
        if let r = Grounding.locate(words, in: text) { return read.selection(for: r) }
        let head = words.split(separator: " ").prefix(6).joined(separator: " ")
        guard let r = Grounding.locate(head, in: text) else { return nil }
        let end = min((text as NSString).length, r.location + (words as NSString).length)
        return read.selection(for: NSRange(location: r.location, length: end - r.location))
    }

    /// The same yellow wash as in an EPUB: in, held, then faded out in steps, since PDFKit draws it without animating.
    private func spotlight(_ sel: PDFSelection, in view: PDFView) {
        spotTask?.cancel()
        spotTask = Task { @MainActor [weak view] in
            @MainActor func wash(_ a: Double) {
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
        uncover()
        markSearchStart()
        jumped = true
        currentHit = h.id
        if let pdfView {
            if let sel = pdf?.page(at: h.spine).flatMap({ PDFReading($0).selection(for: h.range) }) {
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
        uncover()
        markSearchStart()
        jumped = true
        show(j.spine, j.target)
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
            if jumped, !oldValue, windowActive, !closed { endSpell() }
            // What comes after a jump is a new stretch: the pages skipped weren't read.
            if jumped, !oldValue { stretchFrom = nil; stretchSeconds = 0 }
        }
    }

    private var here: Position { Position(spine: spine, offset: pdf == nil ? offset : 0) }

    private func logEvent(_ kind: EventLog.Kind, at p: Position? = nil, ref: UUID? = nil, _ data: [String: Any] = [:]) {
        log.add(kind, book: record.id, at: p ?? here, ref: ref?.uuidString, data: data)
    }

    private func logHighlighted(_ h: Highlight) {
        logEvent(.highlighted, at: h.position, ref: h.id, ["meaning": h.meaning.rawValue, "text": h.text])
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

    /// Stops the clock, and logs what he had read by then.
    private func endSpell() {
        if let s = clock.stop(.now) { logSpell(s) }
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
            endSpell()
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
        if !jumped, !holes.isEmpty, let i = row(before),
           let j = row(currentEntry), let done = RabbitHole.finished(i, j, depths: contents.map(\.depth)) {
            holesTitle = contents[done].title
            holesDue = true
        }
        guard !jumped, let before, let now = currentEntry, now != before,
              let i = row(before), i + 1 < contents.count, contents[i + 1].id == now else { return }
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
        endSpell()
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
        saveForLater(highlight(s, .key))
        clearSelection()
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
        endSpell()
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
            logHighlighted(h)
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
        func entry(_ e: EventLog.Event) -> Int? { e.fields["entry"] as? Int }
        let checked = Set(events.filter { $0.kind == EventLog.Kind.recalled.rawValue }.compactMap(entry))
        for e in events.reversed() where e.kind == EventLog.Kind.finishedSection.rawValue {
            guard let id = entry(e), let i = row(id), let r = chapter(at: i), r.end == i + 1,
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
        guard let i = row(currentEntry) else { return nil }
        return contents[chapter(at: i)?.start ?? i].id
    }

    func drill(for id: Int) -> Practice.Drill? {
        guard let i = row(id), let sections = sections(of: id) else { return nil }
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
        endSpell()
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
    /// Which chapter each place in a file belongs to, by file: worked out once, as the end of Practice names each
    /// chapter's row for every card.
    @ObservationIgnored private var chapterOf: [Int: (Int) -> ContentsEntry?] = [:]

    /// The chapter a place is in, as its practice card names it. A book can keep several chapters in one file (SICP
    /// keeps all of 1.1 in one), and the file's last one named every idea in it.
    func chapterTitle(at p: Position) -> String {
        if let epub, epub.spine.indices.contains(p.spine) {
            if chapterOf[p.spine] == nil { chapterOf[p.spine] = epub.chapters(p.spine, epub.plainText(p.spine)) }
            if let e = chapterOf[p.spine]?(p.offset) { return e.title }
        }
        return contents.last { $0.number != nil && !$0.detected && $0.spine <= p.spine }?.title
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
        guard let pdf, let a = pdf.page(at: h.spine), let b = pdf.page(at: h.lastSpine), h.end > h.start || a != b else { return nil }
        return pdf.selection(from: a, atCharacterIndex: h.start, to: b, atCharacterIndex: max(h.end - 1, 0))
    }

    /// A selection's box in the page layer's coordinates (top-left origin, the same box as the PDF view).
    func pdfRect(_ sel: PDFSelection) -> CGRect {
        guard let v = pdfView else { return .zero }
        let r = sel.pages.map { v.convert(sel.bounds(for: $0), from: $0) }.reduce(CGRect.null) { $0.union($1) }
        return r.isNull ? .zero : v.fromTop(r)
    }

    /// One drawn line of a highlight, in the page layer's coordinates.
    func pdfRect(_ a: PDFAnnotation) -> CGRect {
        guard let page = a.page else { return .zero }
        return pdfRect(a.bounds, on: page)
    }

    /// A box on a page, in the page layer's coordinates.
    func pdfRect(_ r: CGRect, on page: PDFPage) -> CGRect {
        guard let v = pdfView else { return .zero }
        return v.fromTop(v.convert(r, from: page))
    }

    /// The figure under a point on a PDF page (`PDFFigures`), with its caption, drawn as the page shows them: a
    /// drawing sharp as large as the screen, a photo or screenshot at twice its size, past which it would blur. The
    /// caption comes as printed: a PDF's text for one can lose its numbers and symbols to the font
    /// (\u{201C}Figure 1.1\u{201D} reads back as \u{201C}Fig63e .\u{201D}).
    private func pdfFigure(at p: NSPoint) -> Figure? {
        guard let (f, page) = pdfFigureFound(at: p) else { return nil }
        return pdfFigure(f, on: page)
    }

    /// Whether a point on the PDF's pages is inside one of its figures, where a press opens the figure and doesn't
    /// start selecting words.
    func pdfOnFigure(_ p: NSPoint) -> Bool { pdfFigureFound(at: p) != nil }

    private func pdfFigureFound(at p: NSPoint) -> (PDFFigure, PDFPage)? {
        guard let v = pdfView, let page = v.page(for: p, nearest: false), case let at = v.convert(p, to: page),
              let f = pdfFigures(on: page).first(where: { $0.area.contains(at) }) else { return nil }
        return (f, page)
    }

    /// A page's figures, found once: finding them draws the page, too slow to do on every press.
    @ObservationIgnored private var figuresFound: [Int: [PDFFigure]] = [:]
    private func pdfFigures(on page: PDFPage) -> [PDFFigure] {
        guard let i = pdf?.index(for: page) else { return PDFFigures.find(on: page) }
        if let found = figuresFound[i] { return found }
        let found = PDFFigures.find(on: page)
        figuresFound[i] = found
        return found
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
        guard let ctx = CGContext.white(width: w, height: h) else { return nil }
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
        // The marks' play glyphs are cut out in the paper's colour, which a new theme changes.
        defer { (pdfView as? PagedPDFView)?.repaint(); placeShowMarks() }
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
                for (page, box) in pdfBands(pdfPieces(part).map { ($0.page, $0.box, $0.ink) }) {
                    let a = MarkAnnotation(box, color: h.meaning.inkColor(settings.theme, dark: dark))
                    page.addAnnotation(a)
                    drawn.append(a)
                }
            }
            // A passage asked about has a dot in the margin, under its note's marker when it has one. Drawn before
            // the marker, which a new note's arrival looks for last.
            if talks[h.id]?.isEmpty == false, let first = drawn.first, let page = first.page {
                let a = askMark(h, beside: first.bounds, top: first.bounds.midY - (h.note.isEmpty ? 0 : 16), on: page)
                page.addAnnotation(a)
                drawn.append(a)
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

    /// A passage's question dot, in the margin where its note's marker goes, its middle at `top`.
    private func askMark(_ h: Highlight, beside box: CGRect, top: CGFloat, on page: PDFPage) -> MarkAnnotation {
        let d: CGFloat = 11, note = noteMark(h, beside: box, top: top, on: page).bounds
        let a = MarkAnnotation(CGRect(x: note.midX - d / 2, y: top - d / 2, width: d, height: d), color: Meaning.question.nsColor, shape: .asked)
        a.waits = asking && openMark?.id == h.id
        return a
    }

    /// The open passage's dot goes while its glass is open, which folds into it as it closes.
    private func showAskDots() {
        let open = asking ? openMark?.id : nil
        call("askOpen", open?.uuidString ?? NSNull())
        guard pdf != nil else { return }
        var changed = false
        for (id, drawn) in pdfMarks {
            for case let a as MarkAnnotation in drawn where a.shape == .asked && a.waits != (id == open) {
                a.waits = id == open
                changed = true
            }
        }
        if changed { (pdfView as? PagedPDFView)?.repaint() }
    }

    /// A passage's question dot clicked: its conversation opens, beside the words.
    func openAsk(_ id: UUID, at r: CGRect) {
        clearSelection()
        markRect = r
        openMark = MarkRef(id: id)
        // After the mark: opening one resets this.
        asking = true
    }

    /// Whether the letters either side of a PDF highlight are the ones it was saved between: the same place in the same
    /// file, whatever is made of the words there now.
    private func inContext(_ h: Highlight) -> Bool {
        guard let before = h.prefix, let after = h.suffix, !before.isEmpty, !after.isEmpty,
              let a = pdf?.page(at: h.spine)?.string, let b = pdf?.page(at: h.lastSpine)?.string else { return false }
        return a.around(h.start).before == before && b.around(h.end).after == after
    }

    /// A PDF highlight where its words are now: as saved (with its context filled in if it had none), found again
    /// on its page or the two either side, or nil when they are nowhere near.
    private func pdfPlace(_ h: Highlight) -> Highlight? {
        guard let pdf else { return nil }
        if let sel = pdfSelection(h), case let words = bareText(h.text), case let all = bareText(pdfProse(sel.string ?? "")) == words,
           all || bareText(pdfText(sel)) == words || inContext(h) {
            var f = h
            // Saved before a page break's page number was left out, or before the page's formulas were put in. Most
            // highlights are neither, and a book opens without reading them all again.
            if !all || h.endSpine != nil || sel.pages.contains(where: { !pdfStrays($0).isEmpty }),
               case let text = pdfText(sel), bareText(text) != words { f.text = text }
            guard h.prefix == nil, let a = pdf.page(at: h.spine)?.string, let b = pdf.page(at: h.lastSpine)?.string else { return f }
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
    /// The mouse came up over the pages: words selected, a mark or a figure clicked, or a drag that started on a
    /// figure (`opens` false), which only puts away what was open.
    func pdfMouseUp(at p: NSPoint, opens: Bool = true) {
        guard let v = pdfView else { return }
        if let picked = v.currentSelection, take(picked) { return }
        selection = nil
        guard opens, let (id, r, shape) = pdfMark(at: p) else {
            openMark = nil
            if opens, let f = pdfFigure(at: p) { figureOpen = false; figure = f }
            return
        }
        if shape == .asked { return openAsk(id, at: r) }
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
    func pdfMark(at p: NSPoint) -> (UUID, CGRect, MarkAnnotation.Shape)? {
        guard let v = pdfView, let page = v.page(for: p, nearest: false) else { return nil }
        // Looked up here: PDFKit doesn't find annotations it doesn't show, and it shows none of these.
        let q = v.convert(p, to: page)
        for (id, drawn) in pdfMarks {
            // A note's mark is small, so it takes a click a little way outside it too.
            let hit = drawn.first { a in
                let shape = (a as? MarkAnnotation)?.shape
                // A framed figure stays a figure to the mouse: a click opens it large, a right click its own menu.
                if shape == .frame { return false }
                let slack: CGFloat = shape == .marker || shape == .asked ? -6 : 0
                return a.page === page && a.bounds.insetBy(dx: slack, dy: slack).contains(q)
            }
            if let hit, let shape = (hit as? MarkAnnotation)?.shape {
                // A dot opens the conversation beside the passage's own lines, not beside the dot.
                if shape == .asked, let line = drawn.first(where: { ($0 as? MarkAnnotation)?.shape == .line }) {
                    return (id, pdfRect(line), shape)
                }
                return (id, pdfRect(hit), shape)
            }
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
            item("Ask", "text.bubble") { [self] in markRect = at; asking = true; openMark = MarkRef(id: id); focusAsk() }
            item("Show Me", "play.circle") { [self] in showMe(h) }
            if !h.wordless { item("Save for Later", "clock") { [self] in saveForLater(h) } }
        } else if let s = selection {
            text = s.text
            meanings({ [self] m in mark(m) }, current: nil)
            menu.addItem(.separator())
            item("Add Note", "note.text") { [self] in mark(lastMeaning, openNote: true) }
            // Asking saves nothing until a question is sent: the glass beside the words takes it.
            item("Ask", "text.bubble") { [self] in focusAsk() }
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
            menu.addItem(MenuAction("Ask About Figure", symbol: "text.bubble") { [self] in selection = words; focusAsk() })
            menu.addItem(MenuAction("Show Me", symbol: "play.circle") { [self] in showMe(probe) })
        }
        if let image {
            menu.addItem(.separator())
            menu.addItem(MenuAction("Copy Image", symbol: "photo.on.rectangle") { [self] in
                NSPasteboard.general.clearContents()
                // A drawing has no ground and no pixels of its own, so it is copied on white, large enough to read.
                let flat = image.isDrawing ? Self.png(image).flatMap(NSImage.init(data:)) : nil
                NSPasteboard.general.writeObjects([flat ?? image])
                say(Said(text: "Copied"))
            })
        }
        return menu
    }

    /// A picture in the book. A drawing is drawn as the page draws it: macOS's own drawing of an SVG knows nothing of
    /// the book's fonts, loses arrowheads and shows what the drawing hides.
    private func picture(_ path: String, in epub: EPUBBook) async -> NSImage? {
        if let drawn = drawings[path] { return drawn }
        guard BookDrawing.isDrawing(path), let scheme, let drawn = await BookDrawing().draw(path, scheme: scheme) else {
            return epub.data(path).flatMap(NSImage.init(data:))
        }
        drawings[path] = drawn
        return drawn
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
    func figurePNG(_ h: Highlight) async -> Data? {
        guard let ref = h.figure else { return nil }
        var image: NSImage?
        if let epub, !ref.hasPrefix("pdf ") {
            image = await picture(ref, in: epub)
        } else if let pdf, let page = pdf.page(at: h.spine) {
            guard let saved = Self.pdfArea(h) else { return nil }
            if let f = pdfFigures(on: page).first(where: { $0.area.intersects(saved) }) { image = pdfFigure(f, on: page)?.image }
        }
        return image.flatMap(Self.png)
    }

    /// A picture on white, at its own size up to 1,568 pixels a side; a drawing, which has none, at that size.
    private static func png(_ image: NSImage) -> Data? {
        var area = CGRect(origin: .zero, size: image.size)
        if image.isDrawing {
            let k = 1568 / max(area.width, area.height, 1)
            area.size = CGSize(width: area.width * k, height: area.height * k)
        }
        guard let cg = image.cgImage(forProposedRect: &area, context: nil, hints: nil) else { return nil }
        let k = min(1, 1568 / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * k)), h = max(1, Int(Double(cg.height) * k))
        guard let ctx = CGContext.white(width: w, height: h) else { return nil }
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
    private static let pdfZooms: [Double] = [1, 1.25, 1.5, 2, 2.5, 3, 4]

    /// One size bigger (`d` 1) or smaller (-1), from the View menu or the Aa popover: a book's type, or a PDF's pages.
    func resize(_ d: Int) { if pdf != nil { zoomPDF(d) } else { settings.step(d) } }

    func canResize(_ d: Int) -> Bool {
        if pdf != nil { return d > 0 ? pdfZoom < Self.pdfZooms.last! - 0.01 : pdfZoom > 1.01 }
        return d > 0 ? settings.size < ReaderSettings.sizes.last! : settings.size > ReaderSettings.sizes.first!
    }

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
        clearLight()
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

    /// A guess still waiting for its answer is saved once the answer comes.
    private func saveHoles() {
        let done = holes.map { h in var h = h; h.turns.removeAll { $0.answer.isEmpty && !$0.failed }; return h }
        kept.save(done, .holes)
    }

    /// Every finished exchange; a question still waiting for its answer is saved once the answer comes.
    private func saveTalks() {
        let done = talks.mapValues { $0.filter { !$0.answer.isEmpty || $0.failed } }.filter { !$0.value.isEmpty }
        kept.save(done, .talks)
    }

    private func saveBookmarks() { kept.save(bookmarks, .bookmarks) }

    /// The highlights kept inside another, which the sidebar lists under it.
    private(set) var nested: Set<UUID> = []
    private func nest() { nested = Set(marks.filter { h in marks.contains { $0.holds(h) } }.map(\.id)) }

    private func saveMarks(redraw: Bool = true) {
        marks.sort(by: Highlight.inBook)
        nest()
        kept.save(marks, .highlights)
        if redraw { call("highlights", marksJSON); drawPDFMarks() }
    }

    private var marksJSON: [[String: Any]] {
        marks.filter { $0.spine == spine }.map {
            ["id": $0.id.uuidString, "start": $0.start, "end": $0.end, "color": $0.meaning.rawValue, "text": $0.text,
             "prefix": $0.prefix ?? NSNull(), "suffix": $0.suffix ?? NSNull(), "note": !$0.note.isEmpty,
             "page": $0.page ?? NSNull(), "figure": ($0.wordless ? $0.figure : nil) ?? NSNull(),
             "asked": !(talks[$0.id]?.isEmpty ?? true)]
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

private extension PDFView {
    /// A box in this view, counted from its top left as the page layer over it counts.
    func fromTop(_ r: CGRect) -> CGRect {
        isFlipped ? r : CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
    }
}

private extension CGContext {
    /// A white sRGB picture to draw in.
    static func white(width: Int, height: Int) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx
    }
}
