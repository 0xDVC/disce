import BookKit
import SwiftUI

// MARK: - Sidebar

struct SidebarView: View {
    @Bindable var model: ReaderModel
    @Binding var pane: SidebarPane
    @FocusState private var findFocused: Bool
    /// The pointer is over the list: it holds still under him rather than following the page.
    @State private var pointerIn = false
    /// Full screen, where the window buttons only slide in over the list's top when the pointer asks for them.
    @State private var barless = false

    private var showingResults: Bool { model.searching && !model.query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// What the sidebar's one selection can be. The selected row is always where the reader is: the current
    /// section, the highlight whose card is open or the bookmark on this page, the match being shown. Choosing a row
    /// goes there.
    enum Item: Hashable { case entry(Int), bookmark(UUID), mark(UUID), hit(Int), jump }

    private var selection: Binding<Item?> {
        Binding(get: {
            if showingResults { return model.currentHit.map(Item.hit) }
            switch pane {
            case .contents: return model.currentEntry.map(Item.entry)
            case .marks: return model.openMark.map { Item.mark($0.id) } ?? model.currentBookmark.map { Item.bookmark($0.id) }
            }
        }, set: { item in
            switch item {
            case .entry(let id)?: model.go(entry: id)
            case .bookmark(let id)?: if let b = model.bookmarks.first(where: { $0.id == id }) { model.go(bookmark: b) }
            case .mark(let id)?: if let h = model.marks.first(where: { $0.id == id }) { model.go(mark: h) }
            case .hit(let id)?: if let h = model.hits.first(where: { $0.id == id }) { model.go(hit: h) }
            case .jump?: if let j = model.pageJump { model.go(jump: j) }
            case nil: break
            }
        })
    }

    var body: some View {
        ScrollViewReader { proxy in
            // The system's own sidebar list: it draws the rows' selection, the scroll bar and the fade under the
            // title bar from the same material as the sidebar, so they always match it, as in Preview.
            List(selection: selection) {
                if showingResults {
                    results
                } else {
                    switch pane {
                    case .contents:
                        ForEach(model.contents) { e in
                            ContentsRow(entry: e, indent: model.indents[e.id] ?? 0, current: e.id == model.currentEntry)
                                .background(QuietSelection())
                                .tag(Item.entry(e.id))
                                .id(Item.entry(e.id))
                                .contextMenu {
                                    Button("Practise This \(e.number == nil ? "Section" : "Chapter")") { model.practise(entry: e.id) }
                                    // Not for a whole chapter: each figure costs, and it can have a dozen.
                                    if e.number == nil, e.depth > 0 || !e.hasChildren {
                                        Button("Show Me This Section") { model.showMe(entry: e.id) }
                                    }
                                }
                        }
                    case .marks:
                        if !model.bookmarks.isEmpty {
                            Section {
                                ForEach(model.bookmarks) { b in
                                    BookmarkRow(bookmark: b)
                                        .background(QuietSelection())
                                        .tag(Item.bookmark(b.id))
                                        .contextMenu { Button("Remove Bookmark", role: .destructive) { model.removeBookmark(b.id) } }
                                }
                            }
                        }
                        if !model.marks.isEmpty {
                            Section {
                                ForEach(model.marks) { h in
                                    MarkRow(mark: h, lost: model.lost.contains(h.id), page: model.page(of: h),
                                            serif: model.settings.serif, rule: h.id != model.marks.first?.id,
                                            paragraph: model.paragraph(of: h))
                                        // A highlight inside another is listed under it, set in.
                                        .padding(.leading, model.nested.contains(h.id) ? 16 : 0)
                                        .background(QuietSelection())
                                        .tag(Item.mark(h.id))
                                        .contextMenu { Button("Remove Highlight", role: .destructive) { model.remove(h.id) } }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            // Clicking the highlighter crossfades the lists; the View menu's ⌥⌘1–2 switch at once.
            .id(showingResults ? "results" : pane.rawValue)
            .transition(.opacity)
            .overlay {
                if !showingResults && pane == .marks && model.marks.isEmpty && model.bookmarks.isEmpty {
                    noMarks
                } else if !showingResults && pane == .contents && model.contents.isEmpty {
                    noContents
                } else if showingResults && model.hits.isEmpty && model.pageJump == nil
                            && model.searched == model.query.trimmingCharacters(in: .whitespaces) {
                    ContentUnavailableView.search(text: model.query)
                }
            }
            .contentMargins(.bottom, 44, for: .scrollContent)
            // In full screen the title bar's band still belongs to the list, as in a window: rows start below it and
            // fade out as they scroll up into it, so nothing is readable behind the buttons when they slide in.
            .safeAreaPadding(.top, barless ? 52 : 0)
            // The list fades out just above the symbol at the foot, so no text ever sits under it.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                    Color.clear.frame(height: 42)
                }
            }
            // The quiet way into Highlights: one highlighter at the foot, grey while you're in Contents,
            // in ink on a soft circle while Highlights is showing. Clicking it again goes back to Contents.
            .overlay(alignment: .bottom) {
                HStack(spacing: 2) {
                    PaneButton(symbol: "highlighter",
                               name: pane == .marks ? "Show Contents" : "Show Highlights & Bookmarks",
                               on: pane == .marks) { withAnimation(.easeOut(duration: 0.15)) { pane = pane == .marks ? .contents : .marks } }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .onAppear { if let c = model.currentEntry { proxy.scrollTo(Item.entry(c), anchor: .center) } }
            // Contents opens at the current chapter, not at the last list's scroll position, also when a search closes.
            .onChange(of: pane) {
                if pane == .contents, let c = model.currentEntry { proxy.scrollTo(Item.entry(c), anchor: .center) }
            }
            .onChange(of: showingResults) {
                guard !showingResults, pane == .contents, let c = model.currentEntry else { return }
                // The list is rebuilt for its new id; its rows exist on the next turn of the run loop.
                DispatchQueue.main.async { proxy.scrollTo(Item.entry(c), anchor: .center) }
            }
            .onChange(of: model.currentHit) { if let h = model.currentHit { proxy.scrollTo(Item.hit(h)) } }
            // Reading on into the next section brings its row into view, as Preview does: only as far as needed,
            // only if it's off screen, and at once, never while the pointer is over the list.
            .onChange(of: model.currentEntry) {
                guard pane == .contents, !showingResults, !pointerIn, let c = model.currentEntry else { return }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { proxy.scrollTo(Item.entry(c)) }
            }
            .onHover { pointerIn = $0 }
            .safeAreaInset(edge: .top, spacing: 0) { if model.searching { field } }
        }
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.top == 0 } action: { barless = $0 }
        .focusedSceneValue(\.sidebarPane, $pane)
        .onChange(of: model.searchRequest) { findFocused = true }
    }

    /// A PDF made without an outline: say so, rather than leave the sidebar blank, and point to search.
    private var noContents: some View {
        empty("list.bullet", "This book has no contents.", key: "\u{2318}F", does: "finds a page or a passage")
    }

    /// No highlights or bookmarks yet: how to highlight, and ⌘D for bookmarks.
    private var noMarks: some View {
        empty("highlighter", "Select words to highlight them.", key: "\u{2318}D", does: "bookmarks this page")
    }

    /// An empty list, as an empty Apple Music folder says it: no title, a faint symbol, one line, and a key as a keycap.
    private func empty(_ symbol: String, _ line: String, key: String, does: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(.tertiary)
            Text(line).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Text(key).font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                Text(does).font(.caption)
            }
            .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Search lives at the top of the sidebar only while you're searching: a quiet filled capsule, no border.
    /// Return goes to the next match, Esc closes it; leaving it empty and clicking away closes it too.
    private var field: some View {
        SidebarField(text: $model.query) {
            TextField("Search in Book", text: $model.query)
                .focused($findFocused)
                .onSubmit { model.nextHit(1) }
                .onExitCommand { model.endSearch() }
        }
        .onAppear { findFocused = true }
        .onChange(of: findFocused) { if !findFocused && model.query.isEmpty { model.endSearch() } }
    }

    /// Matches in reading order, under the chapter they're in; the words you typed are set in bold.
    @ViewBuilder private var results: some View {
        if let j = model.pageJump {
            Label("Go to Page \(j.label)", systemImage: "arrow.turn.down.right").font(.system(size: 13, weight: .medium))
                .background(QuietSelection())
                .tag(Item.jump)
        }
        if let c = model.correction, !model.hits.isEmpty {
            Text("Showing results for \(Text(c).foregroundStyle(.primary).fontWeight(.medium))")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .selectionDisabled()
        }
        let hits = model.hits
        let chapters = hits.indices.filter { $0 == 0 || hits[$0 - 1].chapter != hits[$0].chapter }
        ForEach(chapters, id: \.self) { start in
            let end = chapters.first { $0 > start } ?? hits.count
            Section(hits[start].chapter) {
                ForEach(hits[start..<end]) { h in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        h.snippet.reduce(Text(verbatim: "")) { t, r in
                            t + (r.bold ? Text(r.text).fontWeight(.semibold) : Text(r.text).foregroundStyle(.secondary))
                        }
                            .font(.system(size: 13)).lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let p = h.page {
                            Text(p).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).padding(.leading, 10)
                        }
                    }
                    .padding(.vertical, 3)
                    .background(QuietSelection())
                    .tag(Item.hit(h.id))
                    .id(Item.hit(h.id))
                }
            }
        }
    }
}

/// Keeps the row it lies behind grey when selected. Once a click focuses the list, the system fills the row with the
/// accent colour and turns its words white, which on a highlight's own ink can't be read. SwiftUI has no way to ask for
/// the grey, so this holds the table's row to its unfocused look; the arrow keys still move through the list.
/// It also lights the row under the pointer, as Mail's and Notes' sidebars do, in the selection's shape and fainter.
private struct QuietSelection: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Quiet() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Quiet: NSView {
        private var watch: NSKeyValueObservation?
        private var picked: NSKeyValueObservation?
        private weak var row: NSTableRowView?
        private var tracking: NSTrackingArea?
        private let glow = Glow()
        private var inside = false { didSet { show() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch = nil
            picked = nil
            if let tracking { row?.removeTrackingArea(tracking) }
            tracking = nil
            glow.removeFromSuperview()
            inside = false
            var v = superview
            while let x = v, !(x is NSTableRowView) { v = x.superview }
            guard window != nil, let row = v as? NSTableRowView else { return }
            self.row = row
            watch = row.observe(\.isEmphasized, options: .initial) { row, _ in
                MainActor.assumeIsolated { if row.isEmphasized { row.isEmphasized = false } }
            }
            // The system's sidebar selection: the row's full height, 10 points in from each side.
            glow.frame = row.bounds.insetBy(dx: 10, dy: 0)
            glow.autoresizingMask = [.width, .height]
            row.addSubview(glow, positioned: .below, relativeTo: nil)
            picked = row.observe(\.isSelected) { [weak self] _, _ in MainActor.assumeIsolated { self?.show() } }
            let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                   owner: self, userInfo: nil)
            row.addTrackingArea(t)
            tracking = t
        }

        override func mouseEntered(with event: NSEvent) { inside = true }
        override func mouseExited(with event: NSEvent) { inside = false }

        private func show() { glow.isHidden = !inside || row?.isSelected != false }
    }

    /// The hover fill: drawn in the label colour, so it follows the reader's theme.
    private final class Glow: NSView {
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            layer?.cornerRadius = 9
            layer?.cornerCurve = .continuous
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct PaneButton: View {
    let symbol: String
    let name: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                // Easy to find at a glance: grey like the page numbers, not faded into the glass.
                .font(.system(size: 14, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 28, height: 28)
                .background(Circle().fill(.primary.opacity(on ? 0.1 : hover ? 0.06 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The search field at the top of a sidebar, a book's or Settings': a quiet filled capsule with no border, a magnifier
/// before the words and, once there are some, a button to clear them.
struct SidebarField<Field: View>: View {
    @Binding var text: String
    @ViewBuilder var field: Field

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            field.textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.fill.tertiary, in: Capsule())
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }
}

/// A contents row, after Books: one size, depth shown by indent and weight. The chapter number shares its title's
/// weight so they read as one phrase; wrapped lines hang under the title; the page sits on the first line.
struct ContentsRow: View {
    let entry: ContentsEntry
    let indent: CGFloat
    let current: Bool

    private var heading: Bool { entry.number != nil || (entry.hasChildren && !entry.detected) }
    private var weight: Font.Weight { heading ? .semibold : (entry.depth == 0 ? .medium : .regular) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let n = entry.number {
                Text(n).monospacedDigit().frame(width: 22, alignment: .leading)
            }
            // As in Preview: one line per section, cut off at the end, the whole title on hover. Widening the
            // sidebar shows more. Line breaks and runs of spaces from the book's own contents become one space.
            let title = squash(entry.title)
            Text(title)
                .foregroundStyle(entry.depth > 0 && !heading && !current ? AnyShapeStyle(.primary.opacity(0.8)) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(title)
            if let p = entry.page {
                Text(p)
                    .font(.system(size: 12, weight: heading ? .medium : .regular))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(current ? 0.62 : heading ? 0.52 : 0.42))
                    .padding(.leading, 10)
            }
        }
        .font(.system(size: 13, weight: weight))
        .tracking(-0.08)
        .lineSpacing(1)
        .padding(.leading, indent)
        .padding(.vertical, 4)
        .accessibilityValue(current ? "Current" : "")
    }
}

/// A bookmark in the list: its ribbon, the chapter it's in, and its page in the same right column as Contents.
struct BookmarkRow: View {
    let bookmark: Bookmark

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "bookmark.fill").font(.system(size: 11)).foregroundStyle(.red)
            // The chapter, then the page's first words: two marks in one long chapter still read apart.
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.chapter).font(.system(size: 13)).lineLimit(1)
                if let q = bookmark.opening {
                    Text(q).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let p = bookmark.page {
                Text(p).font(.system(size: 12)).monospacedDigit().foregroundStyle(.primary.opacity(0.42))
            }
        }
        .padding(.vertical, 4)
    }
}

/// A highlight in the list, as Books lists them: its words as they look on the page, upright in the book's type with
/// the meaning's ink behind each line; the page on the right; the note under them in his own voice; and the meaning
/// named in grey where Books puts the date.
struct MarkRow: View {
    let mark: Highlight
    /// Its words can't be found in the book any more, so it isn't drawn; it stays listed, faded, with its note.
    let lost: Bool
    let page: String?
    let serif: Bool
    /// A hairline above it, between it and the passage before, as Books' list has.
    let rule: Bool
    /// How far its paragraph reaches before and after it, when the book says.
    var paragraph: (before: Int, after: Int)? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The sidebar's own paper, light or dark, whatever the page's theme: Paper's ink.
        let ink = mark.meaning.ink(.paper, dark: scheme == .dark).hex
        VStack(alignment: .leading, spacing: 0) {
            if rule { Rectangle().fill(.separator).frame(height: 0.5).padding(.bottom, 9) }
            details(ink)
        }
        .opacity(lost ? 0.5 : 1)
        .padding(.top, rule ? 0 : 6).padding(.bottom, 6)
    }

    private func details(_ ink: UInt32) -> some View {
        let (lead, trail) = Self.sentence(around: mark, paragraph: paragraph)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                // The whole sentence, as Books lists it, with only the highlighted words in ink. Ten lines hold any
                // passage; only a whole code listing runs longer.
                Text("\(lead)\(Text(mark.text).customAttribute(Inked()))\(trail)")
                    .font(.system(size: 13.5, design: serif ? .serif : .default))
                    .lineSpacing(2.5).lineLimit(10)
                    .textRenderer(InkedLines(ink: Color(hex: ink)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let page {
                    Text(page).font(.system(size: 12)).monospacedDigit().foregroundStyle(.primary.opacity(0.42))
                }
            }
            // The note in bold under its passage, as in Books: what he wrote stands out from what he read.
            if !mark.note.isEmpty {
                // The sidebar holds a row's text to one line unless it's told otherwise.
                Text(mark.note).font(.system(size: 13, weight: .semibold)).lineLimit(8)
            }
            Text(lost ? "Not found in this book" : mark.meaning.name)
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
    }
}

extension MarkRow {
    /// The rest of the sentence a highlight sits in, as far as the words saved around it reach: what comes before
    /// it since its sentence began, and what follows to its end. An ellipsis stands for the part that wasn't saved.
    /// The sentence stays in its paragraph, `paragraph` long on each side when the book says: a heading has no full
    /// stop, and the words before a chapter's first sentence ran on into its heading (\u{201C}1.1.1Expressions One\u{201D}).
    static func sentence(around mark: Highlight, paragraph: (before: Int, after: Int)? = nil) -> (lead: String, trail: String) {
        // A figure highlighted itself has no sentence.
        if mark.wordless { return ("", "") }
        var before = mark.prefix ?? "", after = mark.suffix ?? ""
        let starts = paragraph.map { $0.before <= before.utf16.count } ?? false
        let ends = paragraph.map { $0.after <= after.utf16.count } ?? false
        if starts, let n = paragraph?.before { before = String(before.utf16.suffix(n)) ?? before }
        if ends, let n = paragraph?.after { after = String(after.utf16.prefix(n)) ?? after }
        before = before.replacing(/\s+/, with: " ")
        after = after.replacing(/\s+/, with: " ")
        let end = /[.!?\u{2026}]["\u{201D}\u{2019})\]]*\s/
        var lead = ""
        if let m = before.matches(of: end).last { lead = String(before[m.range.upperBound...]) }
        else if starts { lead = before }
        else if let space = before.firstIndex(of: " ") { lead = "\u{2026}" + String(before[space...]) }
        // Words that end their own sentence need nothing after them.
        if mark.text.contains(/[.!?\u{2026}]["\u{201D}\u{2019})\]]*$/) { return (lead.replacing(/^ +/, with: ""), "") }
        var trail = ""
        if let m = after.firstMatch(of: end) { trail = String(after[..<m.range.upperBound]) }
        else if ends { trail = after }
        else if let space = after.lastIndex(of: " "), space > after.startIndex { trail = String(after[..<space]) + " \u{2026}" }
        return (lead.replacing(/^ +/, with: ""), trail.replacing(/\ +$/, with: ""))
    }
}

/// Marks the words in a line of text that a highlight covers, for `InkedLines`.
struct Inked: TextAttribute {}

/// Words as a highlight lays them on the page: each line of the words marked `Inked` on a band of its ink, rounded at
/// the ends, with a hairline of paper between lines. The words around them stay on the paper.
struct InkedLines: TextRenderer {
    let ink: Color

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line where run[Inked.self] != nil {
                ctx.fill(Path(roundedRect: run.typographicBounds.rect.insetBy(dx: -1.5, dy: -0.75), cornerRadius: 2.5),
                         with: .color(ink))
            }
        }
        for line in layout { ctx.draw(line) }
    }
}
