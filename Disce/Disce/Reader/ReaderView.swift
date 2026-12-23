import SwiftUI

/// One book's window: the Contents sidebar (system Liquid Glass, inset, holding the window controls) and the page.
struct ReaderView: View {
    @Bindable var model: ReaderModel
    @State private var showType = false
    @State private var pane: SidebarPane = .contents
    @State private var columns: NavigationSplitViewVisibility = .all
    /// The sidebar folded away to give an open Show Me figure the room, and comes back when it closes.
    @State private var foldedForShowMe = false
    @State private var fullScreen = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var active

    /// The book's name as the library has it now, so a rename reaches a window already open.
    private var title: String { Library.shared.record(model.record.id)?.title ?? model.record.title }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(model: model, pane: $pane)
                // The system's plain toggle gives way to the view button below, which also holds the layouts.
                .toolbar(removing: .sidebarToggle)
                // The button belongs to the sidebar: it sits in the sidebar's own strip, beside the window buttons.
                .toolbar {
                    ToolbarSpacer(.flexible)
                    ToolbarItem(placement: .automatic) { viewButton }
                }
                .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 380)
        } detail: {
            PageArea(model: model, fullScreen: fullScreen)
                // The book's title, as in Books, so the Window menu and Mission Control name books, not chapters.
                .navigationTitle(title)
                // With the sidebar hidden, the window buttons and the sidebar button sit over the page, so the title
                // keeps clear of them on both sides and stays centred. In full screen the bar is a window of its own
                // that slides down over the page, so the title goes in it, as Books' does.
                .quietTitle(Text(title), shown: !fullScreen, clear: columns == .detailOnly ? 200 : 140)
                // Practice takes over the page, not the window: the Contents sidebar stays live beside it, and
                // choosing anything there gives the page back at that place.
                .overlay {
                    if model.practicing { PracticeSpace(model: model).transition(.opacity) }
                    if model.digging { RabbitHoleSpace(model: model).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.2), value: model.practicing)
                .animation(.easeOut(duration: 0.2), value: model.digging)
                // Show Me opens beside the page, as Books' notes do, and can be widened.
                .inspector(isPresented: Binding(get: { model.showing != nil }, set: { if !$0 { model.closeShowMe() } })) {
                    // The figure runs up under the title bar as the page does, and fades out beneath its buttons.
                    ShowMePane(model: model)
                        .ignoresSafeArea(edges: .top)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.stage.fit($0) }
                        .overlay(alignment: .top) { BarFade(paper: model.paper).ignoresSafeArea(edges: .top) }
                        .background(model.paper)
                        .inspectorColumnWidth(min: 380, ideal: 460, max: 760)
                        // An X at the toolbar's trailing end over the pane closes it, only while it's open. The pane
                        // opens from a figure's mark, so a pane-shaped button here would offer to open what is open.
                        .toolbar {
                            if model.showing != nil {
                                ToolbarItem(placement: .primaryAction) {
                                    Button { model.closeShowMe() } label: { Image(systemName: "xmark") }
                                        .help("Close Show Me")
                                        .accessibilityLabel("Close Show Me")
                                }
                            }
                        }
                }
                .toolbar {
                    // As in Books: one button for the sidebar, and beside it a chevron for how the book is shown.
                    // The toolbar holds only what reading needs right now. Library lives in the Window menu
                    // (⇧⌘L) and the sidebar's views in the View menu (⌥⌘1–2). Back sits at the page's foot, as in Books.
                    // With the title drawn over the page, the page's own controls keep to the right edge.
                    ToolbarSpacer(.flexible)
                    // In full screen the title rides in the bar, between the spacers and on no platter, as Books' does.
                    if fullScreen {
                        ToolbarItem {
                            Text(title).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 360)
                        }
                        .sharedBackgroundVisibility(.hidden)
                        ToolbarSpacer(.flexible)
                    }
                    // Search, as in Books: a magnifier on the page's side, opening the sidebar's field as ⌘F does.
                    if !model.covered { ToolbarItem(placement: .primaryAction) {
                        Button { model.beginSearch() } label: { Image(systemName: "magnifyingglass") }
                            .help("Find in Book (\u{2318}F)")
                            .accessibilityLabel("Find in Book")
                    } }
                    // The ribbon, as in Books: an outline until this page is marked, then red.
                    if !model.covered { ToolbarItem(placement: .primaryAction) {
                        let marked = model.currentBookmark != nil
                        Button { model.toggleBookmark() } label: {
                            Image(systemName: marked ? "bookmark.fill" : "bookmark")
                                .foregroundStyle(marked ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .help(marked ? "Remove Bookmark" : "Add Bookmark")
                        .accessibilityLabel(marked ? "Remove Bookmark" : "Add Bookmark")
                    } }
                    if !model.covered { ToolbarItem(placement: .primaryAction) {
                        Button { showType.toggle() } label: {
                            Text("A").font(.system(size: 11, weight: .semibold)) + Text("A").font(.system(size: 16, weight: .semibold))
                        }
                        .help("Page and Type")
                        .popover(isPresented: $showType, arrowEdge: .bottom) { TypePopover(settings: $model.settings, systemDark: model.systemDark, pdf: model.pdf != nil ? model : nil) }
                    } }
                }
        }
        .background(model.paper)
        // Narrowed past room for both, the page keeps the window: the sidebar folds away, as Books does. Only on the
        // way down, so opening it again in a narrow window sticks.
        .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { if $0 { columns = .detailOnly } }
        // The window buttons live in the open sidebar, so they stay while it's open and fade with it closed. An open
        // Show Me pane holds them too, so its X is always there to close it.
        .boundless(pinned: columns != .detailOnly || model.showing != nil, fullScreen: fullScreen)
        // In full screen the page takes the whole screen, as in Books: the toolbar slides down with the menu bar
        // when the pointer reaches the top, instead of holding a strip of its own (and the line under it) above the page.
        .windowToolbarFullScreenVisibility(.onHover)
        .onFullScreen { fullScreen = $0 }
        .preferredColorScheme(model.dark ? .dark : .light)
        .focusedSceneValue(\.reader, model)
        .focusedSceneValue(\.sidebarColumns, $columns)
        // ⌘F opens the sidebar if it was hidden, since that is where search lives.
        .onChange(of: model.searchRequest) { columns = .all }
        // A figure needs the room more than Contents does while it's open. The sidebar goes and comes back with the
        // pane's own spring, so the window makes one motion.
        .onChange(of: model.showing == nil) { _, closed in
            if !closed, columns != .detailOnly { foldedForShowMe = true; withAnimation(ReaderModel.paneIn) { columns = .detailOnly } }
            else if closed, foldedForShowMe { foldedForShowMe = false; withAnimation(ReaderModel.paneOut) { columns = .all } }
        }
        .onAppear {
            // Only the action: holding the whole view would keep this book open in memory after its window closes.
            let open = openWindow
            Library.shared.opener = { open(value: $0) }
        }
        // Reading time counts only while this window is the one in front.
        .onChange(of: active, initial: true) { model.setActive(active == .key) }
        .onDisappear { model.close() }
    }
}

extension ReaderView {
    /// One button, as in Books: a click opens the menu of whether the sidebar shows, what it shows, and how the pages are laid out.
    var viewButton: some View {
        Menu {
            Button(columns == .detailOnly ? "Show Sidebar" : "Hide Sidebar") { toggleSidebar() }
            Divider()
            // Two checked groups with no headings over them: the choices name themselves.
            ForEach([SidebarPane.contents, .marks], id: \.self) { p in
                Toggle(p == .contents ? "Contents" : "Highlights & Bookmarks",
                       isOn: Binding(get: { pane == p }, set: { if $0 { pane = p; columns = .all } }))
            }
            Divider()
            ForEach([ReaderSettings.Layout.one, .two, .scroll], id: \.self) { l in
                Toggle(l.label, isOn: Binding(get: { model.settings.layout == l }, set: { if $0 { model.settings.layout = l } }))
            }
        } label: {
            Image(systemName: "sidebar.left")
        }
        .menuIndicator(.visible)
        .help("Sidebar and Layout")
        .accessibilityLabel("Sidebar and Layout")
    }

    private func toggleSidebar() {
        withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
    }
}

enum SidebarPane: String, CaseIterable {
    case contents = "Contents", marks = "Highlights & Bookmarks"
}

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
                                            serif: model.settings.serif, rule: h.id != model.marks.first?.id)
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

    /// No highlights or bookmarks yet, as an empty Apple Music folder says it: no title, a faint highlighter, one
    /// line on how to highlight, and ⌘D as a keycap for bookmarks.
    /// A PDF made without an outline: say so, rather than leave the sidebar blank, and point to search.
    private var noContents: some View {
        VStack(spacing: 10) {
            Image(systemName: "list.bullet").font(.system(size: 24)).foregroundStyle(.tertiary)
            Text("This book has no contents.").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Text("\u{2318}F").font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                Text("finds a page or a passage").font(.caption)
            }
            .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var noMarks: some View {
        VStack(spacing: 10) {
            Image(systemName: "highlighter").font(.system(size: 24)).foregroundStyle(.tertiary)
            Text("Select words to highlight them.").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Text("\u{2318}D").font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                Text("bookmarks this page").font(.caption)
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
private struct QuietSelection: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Quiet() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Quiet: NSView {
        private var watch: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch = nil
            var v = superview
            while let x = v, !(x is NSTableRowView) { v = x.superview }
            guard window != nil, let row = v as? NSTableRowView else { return }
            watch = row.observe(\.isEmphasized, options: .initial) { row, _ in
                MainActor.assumeIsolated { if row.isEmphasized { row.isEmphasized = false } }
            }
        }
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

extension FocusedValues {
    @Entry var sidebarPane: Binding<SidebarPane>?
    @Entry var sidebarColumns: Binding<NavigationSplitViewVisibility>?
    @Entry var reader: ReaderModel?
}

/// View menu: Show or Hide Sidebar, as the book's window has it. The system's own item said Show Sidebar either way
/// over a book. Elsewhere, as in Settings, it hands the toggle to whatever split view is in front.
struct SidebarToggleCommand: View {
    @FocusedValue(\.sidebarColumns) private var columns

    var body: some View {
        let hidden = columns?.wrappedValue == .detailOnly
        Button(columns == nil || hidden ? "Show Sidebar" : "Hide Sidebar") {
            if let columns { withAnimation { columns.wrappedValue = hidden ? .all : .detailOnly } }
            else { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) }
        }
        .keyboardShortcut("s", modifiers: [.control, .command])
    }
}

/// View menu: the page layout, checked, with ⌘1–⌘3, as Mac apps put their view modes.
struct LayoutCommands: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        ForEach([(ReaderSettings.Layout.one, "1"), (.two, "2"), (.scroll, "3")], id: \.0) { l, key in
            Toggle(l.label, isOn: Binding(get: { model?.settings.layout == l }, set: { if $0 { model?.settings.layout = l } }))
                .keyboardShortcut(KeyEquivalent(Character(key)), modifiers: .command)
                .disabled(model == nil)
        }
        Divider()
        // As in Books, the type grows and shrinks from the menu wherever focus is, not only with Aa open. A PDF zooms.
        // ⌘= is the same key as ⌘+ without Shift, so both make it bigger.
        Button(model?.pdf != nil ? "Zoom In" : "Bigger") { size(1) }
            .keyboardShortcut("+", modifiers: .command).disabled(!can(1))
        Button("Bigger") { size(1) }
            .keyboardShortcut("=", modifiers: .command).disabled(!can(1)).hidden()
        Button(model?.pdf != nil ? "Zoom Out" : "Smaller") { size(-1) }
            .keyboardShortcut("-", modifiers: .command).disabled(!can(-1))
        Divider()
    }

    private func size(_ d: Int) {
        guard let model else { return }
        if model.pdf != nil { model.zoomPDF(d) } else { model.settings.step(d) }
    }

    private func can(_ d: Int) -> Bool {
        guard let model else { return false }
        if model.pdf != nil {
            return d > 0 ? model.pdfZoom < ReaderModel.pdfZooms.last! - 0.01 : model.pdfZoom > 1.01
        }
        return d > 0 ? model.settings.size < ReaderSettings.sizes.last! : model.settings.size > ReaderSettings.sizes.first!
    }
}

/// Edit menu: Highlight, a submenu naming each meaning, as Books' names each colour; ⌃⌘H sits on the meaning last
/// given, so it repeats it. Then Add Note (⌃⌘N), for the words selected, as in Books.
struct HighlightCommands: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        Divider()
        Menu("Highlight") {
            ForEach(Meaning.allCases) { m in
                Button { model?.mark(m) } label: {
                    Label { Text(m.name) } icon: { Image(nsImage: .dot(m, size: 12)) }
                }
                .labelStyle(.titleAndIcon)
                .keyboardShortcut(m == model?.lastMeaning ? KeyboardShortcut("h", modifiers: [.control, .command]) : nil)
            }
        }
        .disabled(model?.selection == nil)
        Button("Add Note") { model?.mark(model?.lastMeaning ?? .key, openNote: true) }
            .keyboardShortcut("n", modifiers: [.control, .command])
            .disabled(model?.selection == nil)
    }
}

/// Edit menu: Find in Book (⌘F) and stepping through matches (⌘G, ⇧⌘G), in place of the system Find submenu.
struct FindCommands: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        Button("Find in Book\u{2026}") { model?.beginSearch() }.keyboardShortcut("f").disabled(model == nil)
        Button("Find Next") { model?.nextHit(1) }.keyboardShortcut("g").disabled(model?.hits.isEmpty ?? true)
        Button("Find Previous") { model?.nextHit(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(model?.hits.isEmpty ?? true)
    }
}

/// View menu: the sidebar's two views, where a Mac keeps them, instead of another toolbar button.
struct SidebarPaneCommands: View {
    @FocusedValue(\.sidebarPane) private var pane
    @FocusedValue(\.sidebarColumns) private var columns

    var body: some View {
        Button("Contents") { show(.contents) }
            .keyboardShortcut("1", modifiers: [.command, .option]).disabled(pane == nil)
        Button("Highlights & Bookmarks") { show(.marks) }
            .keyboardShortcut("2", modifiers: [.command, .option]).disabled(pane == nil)
        Divider()
        BookmarkCommand()
        Divider()
    }

    /// The pane, with the sidebar it is in: folded away, it changed panes out of sight and seemed to do nothing.
    private func show(_ p: SidebarPane) {
        pane?.wrappedValue = p
        if let columns, columns.wrappedValue == .detailOnly { withAnimation { columns.wrappedValue = .all } }
    }
}


/// A contents row, after Books: one size, depth shown by indent and weight. The chapter number shares its title's
/// weight so they read as one phrase; wrapped lines hang under the title; the page sits on the first line.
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
            let title = entry.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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

/// View menu: Back to the page you jumped from (⌘[), then Add or Remove Bookmark (⌘D), each named for what it will do.
struct BookmarkCommand: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        Button(model?.backLabel.map { "Back to Page \($0)" } ?? "Back") { model?.goBack() }
            .keyboardShortcut("[").disabled(model?.back == nil)
        Button(model?.currentBookmark != nil ? "Remove Bookmark" : "Add Bookmark") { model?.toggleBookmark() }
            // Practice or what he saved covers the page, as the toolbar's ribbon knows: there's no page to mark.
            .keyboardShortcut("d").disabled(model == nil || model?.covered == true)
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
    var lost = false
    var page: String?
    var serif = true
    /// A hairline above it, between it and the passage before, as Books' list has.
    var rule = false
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
        let (lead, trail) = Self.sentence(around: mark)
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
    static func sentence(around mark: Highlight) -> (lead: String, trail: String) {
        // A figure highlighted itself has no sentence.
        if mark.wordless { return ("", "") }
        let before = (mark.prefix ?? "").replacing(/\s+/, with: " ")
        let after = (mark.suffix ?? "").replacing(/\s+/, with: " ")
        let end = /[.!?\u{2026}]["\u{201D}\u{2019})\]]*\s/
        var lead = ""
        if let m = before.matches(of: end).last { lead = String(before[m.range.upperBound...]) }
        else if let space = before.firstIndex(of: " ") { lead = "\u{2026}" + String(before[space...]) }
        // Words that end their own sentence need nothing after them.
        if mark.text.contains(/[.!?\u{2026}]["\u{201D}\u{2019})\]]*$/) { return (lead.replacing(/^ +/, with: ""), "") }
        var trail = ""
        if let m = after.firstMatch(of: end) { trail = String(after[..<m.range.upperBound]) }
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

// MARK: - Page

/// Where scrolling words pass under the title bar: solid paper under the buttons so no line shows through them, then
/// a short fade into the page.
struct BarFade: View {
    let paper: Color

    var body: some View {
        let bar = PageArea.bar
        LinearGradient(stops: [.init(color: paper, location: bar / (bar + 24)), .init(color: paper.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: bar + 24)
            .allowsHitTesting(false)
    }
}

struct PageArea: View {
    @Bindable var model: ReaderModel
    /// In full screen the toolbar slides down over the page only when the pointer reaches the top, so a scrolling
    /// page needs no band of paper kept clear for it.
    var fullScreen = false
    /// The title bar's height: the page, and the Show Me pane beside it, run up under it.
    nonisolated static let bar: CGFloat = 52
    /// Why Show Me just stopped on this book, said for a few seconds each time it tries and is refused.
    @State private var stopped: ShowMeStatus.Stop?
    /// What came of the figure he last asked for, said for a few seconds.
    @State private var asked: ShowMeStatus.Asked?
    /// He just saved words for later, said for a moment.
    @State private var savedLater = false
    /// The pointer is moving over the page.
    @State private var pointing = false
    @State private var rest = Rest()

    var body: some View {
        GeometryReader { geo in
            let paged = model.settings.layout != .scroll && model.pdf == nil
            let side = paged ? max(40, geo.size.width * 0.085) : 0
            // The page runs up under the title bar: a page of text starts just below its buttons, and a scrolling
            // book passes beneath them and fades out into the paper.
            let bar = Self.bar
            ZStack(alignment: .topLeading) {
                model.paper.ignoresSafeArea()
                Group {
                    if model.pdf != nil { PDFPageView(model: model, top: bar) } else { BookWebView(model: model) }
                }
                // Each column keeps a strip at its right for note marks (STRIP in the page's script), so the page
                // moves right by half of it to keep the text centred.
                .padding(.leading, side + (paged ? 12 : 0))
                .padding(.trailing, side - (paged ? 12 : 0))
                .padding(.top, paged ? max(0, bar - 4) : 0)
                // PDFKit sets a two-page spread on its view's bottom edge with nothing under it, where it would stand
                // on the window's rounded edge and look cut off; lifted, it keeps a few points of paper below.
                // A page of text ends high enough for the notices at its foot to float clear of the window's edge
                // without covering the last line; it nearly matches the margin above.
                .padding(.bottom, paged ? 44 : model.pdf != nil && model.settings.layout == .two ? 12 : 0)

                // A zoomed PDF page scrolls under the bar too, in every layout.
                if (model.settings.layout == .scroll || (model.pdf != nil && model.pdfZoom > 1.01)) && !fullScreen {
                    BarFade(paper: model.paper)
                }

                if paged {
                    TurnZone(dir: -1, model: model, shown: pointing && (model.spine > 0 || model.page > 0))
                        .frame(width: side, height: geo.size.height)
                    // Turned past the last page, the book is finished, so this arrow is always there.
                    // It stops where the page does, so a note's mark at the page's right edge takes its own clicks.
                    TurnZone(dir: 1, model: model, shown: pointing)
                        .frame(width: side - 12, height: geo.size.height).offset(x: geo.size.width - side + 12)
                }
                if paged, model.invite == nil, model.said == nil, model.endAt == nil, stopped == nil, asked == nil, !savedLater, !model.offersHoles {
                    PageFoot(model: model, detail: pointing)
                        .frame(width: geo.size.width - side * 2).offset(x: side, y: geo.size.height - 30)
                }
                if paged, model.stops.count > 1 {
                    PageSlider(model: model, shown: pointing)
                        .frame(width: geo.size.width - side * 2).offset(x: side, y: geo.size.height - PageSlider.height)
                }
                // After a jump, the way back to where he was stays in view at the foot's left, as in Books, with the
                // page it returns to, until he's back or reading on from where he landed.
                if model.back != nil, !model.covered {
                    BackButton(model: model)
                        .position(x: max(side, 24) + 6, y: geo.size.height - 23)
                        .transition(.opacity)
                }
                // After a section: an offer, never a takeover. It sits at the page's foot until taken or put off,
                // and comes and goes by itself. It takes the page number's place, on the line every notice at the
                // page's foot stands on: off the window's edge, and in the margin under the words.
                CheckOffer(model: model)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                // Turned on past the last page: the book is finished. It stays while he's on that page, so it takes
                // the page number's place, as the offer to check does. Still Reading is the way back, for a look at
                // the end that wasn't the end.
                if model.endAt != nil, model.invite == nil, model.removed == nil, model.said == nil {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Color.coral)
                        Text("You\u{2019}ve finished the book").font(.system(size: 13, weight: .medium))
                        Button("Still Reading") { model.keepReading() }
                            .buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                            .padding(.leading, 4)
                        if !model.holes.isEmpty {
                            Button("What You Saved") { model.openHoles() }
                                .buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                                .padding(.leading, 4)
                        }
                    }
                    .padding(.horizontal, 14).frame(height: 30)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 10)).combined(with: .scale(scale: 0.96)))
                }
                if savedLater {
                    Text("Saved for the end of this section").font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14).frame(height: 34)
                        .glassEffect(.regular, in: .capsule)
                        .position(x: geo.size.width / 2, y: geo.size.height - 40)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                // A section is done, and he saved things on the way: offered here, opened only when he takes it.
                if model.offersHoles, !savedLater, asked == nil, stopped == nil, model.endAt == nil, model.removed == nil, model.said == nil {
                    HStack(spacing: 6) {
                        Button { model.openHoles() } label: {
                            Text(model.holes.count == 1 ? "Look into what you saved" : "Look into one of \(model.holes.count) things you saved")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 18).frame(height: 40).contentShape(Capsule())
                                .glassEffect(.regular, in: .capsule)
                        }
                        .buttonStyle(Pressed(scale: 0.97))
                        Button { model.closeHoles() } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                .frame(width: 40, height: 40).contentShape(Circle())
                                .glassEffect(.regular, in: .circle)
                        }
                        .buttonStyle(Pressed()).help("Next Section").accessibilityLabel("Next Section")
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if model.removed != nil {
                    HStack(spacing: 10) {
                        Text("Highlight removed").font(.system(size: 13))
                        Button("Undo") { model.undoRemove() }.buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 16).frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let s = model.said, model.removed == nil, model.invite == nil {
                    // What the new highlight told the tutor, or that a copy was made, in the same place as Highlight
                    // Removed. One that follows another closely changes it where it is.
                    HStack(spacing: 8) {
                        if let m = s.meaning { MeaningDot(meaning: m, size: 16).modifier(Beat(on: s.id)) }
                        Text(s.text).font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 14).frame(height: 34)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let a = asked, model.said == nil, model.removed == nil, model.invite == nil, model.endAt == nil {
                    askedNotice(a)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .frame(maxWidth: min(520, geo.size.width - 32))
                        .position(x: geo.size.width / 2, y: geo.size.height - 40)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                if let s = stopped, asked == nil, model.said == nil, model.removed == nil, model.invite == nil, model.endAt == nil {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(.secondary)
                        Text("Show Me stopped: \(s.brief)").font(.system(size: 13, weight: .medium))
                        SettingsButton { Text("Settings") }
                            .buttonStyle(.coralLink).font(.system(size: 13, weight: .semibold))
                            .padding(.leading, 4)
                    }
                    .padding(.horizontal, 14).frame(height: 30)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            // The page falls back as practice frosts over it. Inside the reader, not around it: around it, the
            // transform keeps the page from reaching up under the title bar, so the book lays out again 52 points
            // shorter beneath practice and comes back a page earlier.
            .scaleEffect(model.receded ? 0.96 : 1)
            .blur(radius: model.receded ? 8 : 0)
        }
        // As in Books, moving the pointer over the page brings out the arrows at its sides and the rest of its foot,
        // and they go once it rests.
        .onContinuousHover { phase in
            switch phase {
            case .active:
                if !pointing { pointing = true }
                rest.after(2) { pointing = false }
            case .ended:
                rest.cancel()
                pointing = false
            }
        }
        .animation(.easeOut(duration: 0.25), value: pointing)
        .onChange(of: ShowMeStatus.shared.stop) { _, stop in
            guard let stop, stop.book == model.record.id, FigureWriter.on else { return }
            stopped = stop
        }
        .task(id: stopped?.at) {
            guard stopped != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            stopped = nil
        }
        .animation(.smooth(duration: 0.25), value: stopped)
        .onChange(of: ShowMeStatus.shared.asked[model.record.id]) { _, a in asked = a }
        .task(id: asked) {
            guard let a = asked else { return }
            let ready = if case .ready = a { true } else { false }
            try? await Task.sleep(for: .seconds(ready ? 15 : 6))
            if !Task.isCancelled { asked = nil }
        }
        .animation(.smooth(duration: 0.25), value: asked)
        .task(id: model.savedLater) {
            guard model.savedLater > 0 else { return }
            savedLater = true
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { savedLater = false }
        }
        .animation(.smooth(duration: 0.2), value: savedLater)
        .animation(.smooth(duration: 0.3), value: model.offersHoles)
        // Left alone, the offer goes and he is reading; the next section's end brings it back.
        .task(id: model.offersHoles) {
            guard model.offersHoles else { return }
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { model.closeHoles() }
        }
        .ignoresSafeArea(edges: .top)
        .animation(.smooth(duration: 0.2), value: model.removed?.id)
        .animation(.smooth(duration: 0.2), value: model.said)
        .animation(.smooth(duration: 0.3), value: model.invite)
        .animation(.smooth(duration: 0.3), value: model.endAt)
        .animation(.smooth(duration: 0.2), value: model.back == nil)
        .animation(.smooth(duration: 0.22), value: model.openMark)
    }

    /// A figure takes a minute or more, so the notice says so and goes; it comes back when the figure is ready to open.
    private func askedNotice(_ a: ShowMeStatus.Asked) -> some View {
        HStack(spacing: 8) {
            switch a {
            case .drawing:
                ProgressView().controlSize(.mini)
                Text("Drawing it. Read on, it takes about a minute")
            case .ready(let id):
                Text("Your figure is ready")
                Button("Show Me") { asked = nil; model.openShowMe(id) }
                    .buttonStyle(.coralLink).fontWeight(.semibold).padding(.leading, 4)
            case .nothing(let why):
                Text(why.isEmpty ? "Nothing here to set in motion" : why).lineLimit(2)
            case .failed(let why):
                Text(why.map { "Couldn\u{2019}t draw it: \($0)" } ?? "Couldn\u{2019}t draw that one")
                if why != nil {
                    SettingsButton { Text("Settings") }.buttonStyle(.coralLink).fontWeight(.semibold).padding(.leading, 4)
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// A margin beside the page that turns it when clicked. While the pointer moves over the page it shows its arrow, as
/// Books does, and the arrow darkens under the pointer.
private struct TurnZone: View {
    let dir: Int
    let model: ReaderModel
    let shown: Bool
    @State private var over = false

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .overlay {
                Image(systemName: dir > 0 ? "chevron.compact.right" : "chevron.compact.left")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(over ? .primary : .secondary)
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onHover { over = $0 }
            .onTapGesture { dir > 0 ? model.next() : model.previous() }
            .accessibilityElement()
            .accessibilityLabel(dir > 0 ? "Next Page" : "Previous Page")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { dir > 0 ? model.next() : model.previous() }
    }
}

/// The foot of a book's page, as Books has it: the printed page under each page, and while the pointer moves, where
/// that is in the book and how many pages are left in this section. A spread that starts and ends on the same printed
/// page shows its number once, in the middle.
private struct PageFoot: View {
    let model: ReaderModel
    let detail: Bool
    /// The gap between pages side by side; the page script's own.
    private static let gap: CGFloat = 64

    var body: some View {
        GeometryReader { geo in
            let first = model.pageLabel, last = model.lastPageLabel
            let pageWidth = (geo.size.width - Self.gap) / 2
            ZStack(alignment: .topLeading) {
                if model.sideBySide == 2, let first, let last, last != first {
                    number(first).frame(width: pageWidth)
                    number(last).frame(width: pageWidth).offset(x: pageWidth + Self.gap)
                } else if let first {
                    number(first).frame(width: geo.size.width)
                }
                if detail, let left = model.pagesLeftInSection {
                    Text(left == 0 ? "Last page in chapter" : left == 1 ? "1 page left in chapter" : "\(left) pages left in chapter")
                        .frame(width: geo.size.width, alignment: .trailing)
                        .transition(.opacity)
                }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .frame(height: 14)
        .allowsHitTesting(false)
    }

    /// A printed page number, given the book's length while the pointer moves, as in "12 of 240". It changes at once:
    /// centred, a fade from "12" to "12 of 240" would lay the two over each other.
    private func number(_ label: String) -> some View {
        let total = detail && Int(label) != nil ? model.printedPages : nil
        return Text(total.map { "\(label) of \($0)" } ?? label).contentTransition(.identity).transaction { $0.animation = nil }
    }
}

/// Back to the place a jump left, named by its page: "↺ 36".
private struct BackButton: View {
    let model: ReaderModel
    @State private var over = false

    var body: some View {
        let name = model.backLabel.map { "Back to Page \($0)" } ?? "Back"
        Button { model.goBack() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.system(size: 14))
                if let l = model.backLabel { Text(l).font(.system(size: 12)).monospacedDigit() }
            }
            .foregroundStyle(over ? .primary : .secondary)
            .padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(Pressed())
        .fixedSize()
        .onHover { over = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Moving through the book, as Books does along its window's foot: a thumb where this page sits in the whole book,
/// out while the pointer moves. Dragging it names the chapter and page it would open, and letting go opens it. The
/// page loads only then, so a long drag through the book costs nothing on the way.
private struct PageSlider: View {
    let model: ReaderModel
    let shown: Bool
    static let height: CGFloat = 16
    private static let thumb: CGFloat = 22
    /// The stop under the thumb while it's dragged.
    @State private var drag: Int?
    /// The stop let go at, held until the page gets there, so the thumb doesn't spring back meanwhile.
    @State private var landing: Int?
    @State private var over = false

    var body: some View {
        GeometryReader { geo in
            let n = model.stops.count
            let run = geo.size.width - Self.thumb
            let at = drag ?? landing ?? model.stopIndex ?? 0
            let x = CGFloat(at) / CGFloat(max(1, n - 1)) * run
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08)).frame(height: 2)
                Capsule().fill(.primary.opacity(drag != nil || over ? 0.5 : 0.28))
                    .frame(width: Self.thumb, height: 6).offset(x: x)
                if let d = drag {
                    bubble(model.stops[d])
                        // Above the page numbers, which stay in view to say where he is now.
                        .position(x: min(max(x + Self.thumb / 2, 110), geo.size.width - 110), y: -44)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    drag = Int(((v.location.x - Self.thumb / 2) / max(1, run) * CGFloat(n - 1)).rounded())
                        .clamped(0, n - 1)
                }
                .onEnded { _ in
                    if let d = drag { landing = d; model.go(stop: d) }
                    drag = nil
                })
            .accessibilityElement()
            .accessibilityLabel("Place in Book")
            .accessibilityValue(label(model.stops[min(at, n - 1)]))
            .accessibilityAdjustableAction { dir in
                model.go(stop: (at + (dir == .increment ? 1 : -1)).clamped(0, n - 1))
            }
        }
        .frame(height: Self.height)
        .opacity(shown || drag != nil ? 1 : 0)
        .allowsHitTesting(shown || drag != nil)
        .onHover { over = $0 }
        .onChange(of: model.stopIndex) { landing = nil }
        .animation(.easeOut(duration: 0.15), value: drag != nil)
    }

    /// The chapter a stop is in, and its printed page.
    private func bubble(_ stop: PageJump) -> some View {
        VStack(spacing: 1) {
            if let title = model.chapter(of: stop) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            if !stop.label.isEmpty {
                Text(label(stop)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        .frame(maxWidth: 220)
        .fixedSize(horizontal: false, vertical: true)
        .allowsHitTesting(false)
    }

    private func label(_ stop: PageJump) -> String {
        guard !stop.label.isEmpty else { return model.chapter(of: stop) ?? "" }
        return Int(stop.label) != nil ? model.printedPages.map { "\(stop.label) of \($0)" } ?? stop.label : stop.label
    }
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.max(lo, Swift.min(hi, self)) }
}

/// Runs something once the pointer has rested for a while; each move puts it off again. A task, not a
/// DispatchWorkItem: a cancelled work item stays queued holding its action, and with it the page and its book, so a
/// closed reader window would never let go of its book.
@MainActor private final class Rest {
    private var work: Task<Void, Never>?

    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        work?.cancel()
        work = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { action() }
        }
    }

    func cancel() { work?.cancel(); work = nil }
}

/* ─────────────────────────────────────────────────────────
 * CHECK OFFER STORYBOARD (the page's foot, after a section)
 *
 * Read top-to-bottom. Each value is ms after the offer is made.
 *
 *    0ms   the page lands; the page number gives way
 *  250ms   the pill arrives                     y 10 → 0, scale 0.96 → 1, opacity 0 → 1
 *  330ms   Later buds out of its right end      the glass morphs out of the pill
 *  400ms   the speech bubble bounces once
 *
 * Hover   the pill takes the reader's hover fill and its bubble turns coral;
 *         Later's × darkens from grey and fills (in 120ms, out 200ms)
 * Press   the pill gives to 0.97 and Later to 0.9, as the reader's buttons do
 * Later   the × dissolves into its glass; 140ms on, the pill sinks 8 and fades
 * Check   the pill lifts 6 and grows to 1.04 as it fades, coming forward as
 *         the page falls back behind practice
 * Reduce Motion keeps only the fades.
 *
 * It stays mounted and plays its own way out before it goes: Liquid Glass
 * taken out of the view tree vanishes in a frame, whatever its transition.
 * ───────────────────────────────────────────────────────── */

/// The offer to check what he just read: easy to see arrive, easy to read past, and plainly taken or put off.
struct CheckOffer: View {
    let model: ReaderModel

    private enum TIMING {
        static let pill = 250     // the pill arrives
        static let later = 330    // Later buds out of it
        static let bounce = 400   // the bubble bounces once
        static let melt = 140     // Later dissolves before the pill goes
        static let leave = 220    // the way out has played
    }

    private enum PILL {
        static let rise = 10.0
        static let fromScale = 0.96
        static let spring = Animation.spring(duration: 0.4, bounce: 0.15)
        static let pressed = 0.97
    }

    private enum LATER {
        static let melt = Animation.spring(duration: 0.25, bounce: 0)
    }

    private enum HOVER {
        static let fill = 0.06
        static let into = Animation.easeOut(duration: 0.12)
        static let out = Animation.easeOut(duration: 0.2)
    }

    private enum LEAVE {
        static let sink = 8.0     // Later: down and away
        static let lift = -6.0    // Check: up and towards him
        static let grow = 1.04
        static let animation = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
    }

    /// Where the offer is in its life on the page, in order.
    private enum Phase { case away, pill, whole, melted, sunk, taken }
    nonisolated private enum Part { case pill, later }

    /// The offer on screen, kept through its way out after the model has let it go.
    @State private var shown: Practice.Stretch?
    @State private var phase = Phase.away
    @State private var bounce = 0
    @State private var overPill = false
    @State private var overLater = false
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// The offer the page has now: none while Highlight Removed holds the page's foot.
    private var offer: Practice.Stretch? { model.removed == nil ? model.invite : nil }

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if let shown { capsule(shown) }
        }
        .task(id: offer) {
            if let offer { await arrive(offer) } else if shown != nil { await leave() }
        }
    }

    private func capsule(_ offer: Practice.Stretch) -> some View {
        let moving = !reduce
        return GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button { model.acceptCheck() } label: { pill(offer) }
                    .buttonStyle(Pressed(scale: PILL.pressed))
                    .onHover { on in withAnimation(on ? HOVER.into : HOVER.out) { overPill = on } }
                // Later's place is kept while it's away, so the pill stays where it arrived. Taken out of the
                // container, its glass dissolves, as it budded out of the pill's on the way in.
                ZStack {
                    if phase == .whole || phase == .taken || (reduce && phase == .sunk) { later }
                }
                .frame(width: 40, height: 40)
            }
        }
        .opacity([.pill, .whole, .melted].contains(phase) ? 1 : 0)
        .offset(y: !moving ? 0 : phase == .away ? PILL.rise : phase == .sunk ? LEAVE.sink : phase == .taken ? LEAVE.lift : 0)
        .scaleEffect(!moving ? 1 : phase == .away ? PILL.fromScale : phase == .taken ? LEAVE.grow : 1)
        .allowsHitTesting(phase == .pill || phase == .whole)
    }

    private func pill(_ offer: Practice.Stretch) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "text.bubble")
                // Named colours, not .primary: SwiftUI can't blend coral into .primary and fades through clear.
                .foregroundStyle(overPill ? Color.coral : Color(nsColor: .labelColor))
                .symbolEffect(.bounce, value: bounce)
            Text(offer.again ? "Answer what you missed" : offer.latest ? "Recall where you left off" : "Check what you just read")
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 18).frame(height: 40)
        .background(Capsule().fill(Color.primary.opacity(overPill ? HOVER.fill : 0)))
        .contentShape(Capsule())
        .glassEffect(.regular, in: .capsule)
        .glassEffectID(Part.pill, in: glass)
    }

    private var later: some View {
        Button { model.declineCheck() } label: {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: overLater ? .labelColor : .secondaryLabelColor))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.primary.opacity(overLater ? HOVER.fill : 0)))
                .contentShape(Circle())
                .glassEffect(.regular, in: .circle)
                .glassEffectID(Part.later, in: glass)
        }
        .buttonStyle(Pressed())
        .onHover { on in withAnimation(on ? HOVER.into : HOVER.out) { overLater = on } }
        .help("Later")
        .accessibilityLabel("Later")
    }

    private func arrive(_ offer: Practice.Stretch) async {
        // Already on the page, or on its way out: it comes straight back rather than starting over.
        if shown != nil {
            shown = offer
            withAnimation(PILL.spring) { phase = .whole }
            return
        }
        shown = offer
        guard await wait(TIMING.pill) else { return }
        guard !reduce else { withAnimation(.easeOut(duration: 0.2)) { phase = .whole }; return }
        withAnimation(PILL.spring) { phase = .pill }
        guard await wait(TIMING.later - TIMING.pill) else { return }
        withAnimation(PILL.spring) { phase = .whole }
        guard await wait(TIMING.bounce - TIMING.later) else { return }
        bounce += 1
    }

    /// Taken, it comes forward as practice takes the page; otherwise Later dissolves and it sinks away.
    private func leave() async {
        if reduce {
            withAnimation(.easeOut(duration: 0.2)) { phase = .sunk }
        } else if model.practicing {
            withAnimation(LEAVE.animation) { phase = .taken }
        } else {
            withAnimation(LATER.melt) { phase = .melted }
            guard await wait(TIMING.melt) else { return }
            withAnimation(LEAVE.animation) { phase = .sunk }
        }
        guard await wait(TIMING.leave) else { return }
        shown = nil
        phase = .away
    }

    private func wait(_ ms: Int) async -> Bool { (try? await Task.sleep(for: .milliseconds(ms))) != nil }
}

/// The small glass bar above selected words, as quiet as Books' own menu row: four plain ink dots, the meaning they'd
/// give named beside them, then Note, Ask and More. Every part of it takes the click, the gaps between controls
/// included, so a click that misses a control never falls through and drops the selection.
struct SelectionCapsule: View {
    let model: ReaderModel
    let selection: PageSelection
    nonisolated static let height: CGFloat = 32
    /// The colour under the pointer. Its name takes the place of the last one given, at once, with no tooltip wait:
    /// the colours mean something here, and the colour alone doesn't say what.
    @State private var hovered: Meaning?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Meaning.allCases) { m in
                Button { model.mark(m) } label: {
                    MeaningDot(meaning: m, size: 15)
                        .scaleEffect(hovered == m ? 1.15 : 1)
                        .animation(.easeOut(duration: 0.12), value: hovered)
                        .frame(width: 22, height: Self.height).contentShape(Rectangle())
                }
                .buttonStyle(Pressed()).accessibilityLabel(m.name)
                .onHover { hovered = $0 ? m : (hovered == m ? nil : hovered) }
            }
            Text((hovered ?? model.lastMeaning).name)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading).padding(.leading, 6).padding(.trailing, 2)
                .allowsHitTesting(false)
            Button { model.mark(model.lastMeaning, openNote: true) } label: {
                Text("Note").padding(.horizontal, 7).frame(height: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(Pressed())
            // Asking marks the words as a question: they come back in practice tomorrow.
            Button { model.mark(.question, ask: true) } label: {
                Label("Ask", systemImage: "text.bubble").padding(.horizontal, 7).frame(height: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(Pressed())
            MoreMenu(model: model, text: selection.text, rect: selection.rect, showMe: { model.showMe(selection) }, later: { model.saveForLater(selection) }, remove: nil, height: Self.height)
        }
        .font(.system(size: 13))
        .padding(.leading, 6).padding(.trailing, 2)
        .frame(height: Self.height)
        .glassEffect(.regular.interactive(), in: .capsule)
        // The page's own paper under the glass, so the glass bends a blank page and the line the bar sits on doesn't
        // show through behind its words: Books' menus hide what's under them.
        .background { Capsule().fill(model.paper).contentShape(Capsule()).onTapGesture {} }
        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        .fixedSize()
    }
}

/// A meaning's ink as a plain dot, as Books shows its colours: its name goes beside it in words, not a symbol in it.
struct MeaningDot: View {
    let meaning: Meaning
    let size: CGFloat

    var body: some View {
        Circle().fill(meaning.color).frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
    }
}

/// The notice's dot beats once when another highlight is made while it's still up.
private struct Beat: ViewModifier {
    let on: UUID
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content.phaseAnimator([1, 1.25], trigger: on) { dot, scale in
            dot.scaleEffect(reduce ? 1 : scale)
        } animation: { _ in .easeOut(duration: 0.1) }
    }
}

/// Answers the press as it happens: the control gives a little under the pointer and comes back as it lifts. A wide
/// control gives less, so its ends don't travel further than a small one's.
struct Pressed: ButtonStyle {
    var scale: CGFloat = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(duration: 0.2, bounce: 0), value: configuration.isPressed)
    }
}

struct MoreMenu: View {
    let model: ReaderModel
    let text: String
    let rect: CGRect
    let showMe: (() -> Void)?
    let later: (() -> Void)?
    let remove: (() -> Void)?
    var height: CGFloat = 40
    /// He just copied from it: the dots give way to a tick for a moment.
    @State private var copied: Int?

    var body: some View {
        Menu {
            if let showMe {
                Button("Show Me", systemImage: "play.circle", action: showMe)
                if let later { Button("Save for Later", systemImage: "clock", action: later) }
                Divider()
            }
            Button("Look Up \u{201C}\(text.prefix(24))\(text.count > 24 ? "\u{2026}" : "")\u{201D}", systemImage: "character.book.closed") {
                model.lookUp(text, at: rect)
            }
            .keyboardShortcut("d", modifiers: [.control, .command])
            Button("Copy", systemImage: "doc.on.doc") { model.copy(text, cite: false) }
            Button("Copy with Citation", systemImage: "quote.opening") { model.copy(text, cite: true) }
            if let remove {
                Divider()
                Button("Remove Highlight", systemImage: "trash", role: .destructive, action: remove)
            }
        } label: {
            // The whole slot takes the click, not just the three dots' pixels.
            Image(systemName: copied != nil ? "checkmark" : "ellipsis").font(.system(size: 14, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: height).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More")
        .animation(.easeOut(duration: 0.18), value: copied != nil)
        .onChange(of: model.copies) { _, n in copied = n }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.1))
            if !Task.isCancelled { copied = nil }
        }
    }
}

/// A highlight's card: the passage in the book's type hanging from its meaning's ink, as Books' note sheet hangs it,
/// and the note under it in the reader's own voice.
/// It saves as you type; there is no Save.
struct NoteCard: View {
    let model: ReaderModel
    let mark: Highlight
    /// The height there is for the card on the side of the passage it opens on.
    let room: CGFloat
    @State private var note = ""
    @FocusState private var editing: Bool
    @State private var placed = false
    @Namespace private var swatches

    /// Note lines that fit beside the passage: the rest of the card (four lines of passage at most, the colours, the
    /// padding) takes about 160 points, and a line of the note about 16.
    private var lines: Int { min(14, max(3, Int((room - 160) / 16))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(mark.meaning.color).frame(width: 3)
                    .animation(.easeOut(duration: 0.16), value: mark.meaning)
                Text(mark.text).font(.system(size: 14, design: model.settings.serif ? .serif : .default)).lineSpacing(1).lineLimit(4)
            }
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                // A note is his own words, so it shows whole as far as the room beside the passage allows, and
                // scrolls past that.
                TextField(mark.meaning.prompt, text: $note, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...lines)
                    .focused($editing)
                    // Given focus, a field selects all it holds, and typing would replace the note: the first time,
                    // the cursor goes to its end instead. Later a click puts it where he clicks.
                    .onChange(of: editing) {
                        guard editing, !placed else { return }
                        placed = true
                        DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
                    }
                    .onChange(of: note) { model.setNote(mark.id, note) }
                    .onSubmit { model.openMark = nil }
            }
            HStack(spacing: 6) {
                ForEach(Meaning.allCases) { m in
                    // The ring slides to the meaning picked, as the colour changes on the page beside it.
                    Button { withAnimation(.spring(duration: 0.25, bounce: 0)) { model.recolor(mark.id, m) } } label: {
                        MeaningDot(meaning: m, size: 16)
                            .overlay {
                                if m == mark.meaning {
                                    Circle().strokeBorder(.primary, lineWidth: 1.5).padding(-3)
                                        .matchedGeometryEffect(id: "ring", in: swatches)
                                }
                            }
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(m.name)
                }
                Text(mark.meaning.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 2)
                    .lineLimit(1).fixedSize()
                Spacer()
                // Ask and More as one quiet control, split in two: a fill, never glass on glass.
                HStack(spacing: 0) {
                    Button { model.asking = true } label: {
                        HStack(spacing: 5) { Image(systemName: "text.bubble"); Text("Ask") }.font(.system(size: 13, weight: .medium))
                            .fixedSize()
                            .padding(.leading, 10).padding(.trailing, 8).frame(height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(.separator).frame(width: 0.5, height: 14)
                    MoreMenu(model: model, text: mark.text, rect: model.markRect, showMe: { model.showMe(mark) },
                             later: mark.wordless ? nil : { model.saveForLater(mark) }) { model.remove(mark.id) }
                        .padding(.horizontal, 3)
                }
                .background(.quaternary.opacity(0.7), in: Capsule())
                Button("Done") { model.openMark = nil }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(14)
        // Heavily frosted, so the book's words never ghost through behind the note.
        .background(model.paper.opacity(0.9), in: RoundedRectangle(cornerRadius: Corner.panel, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Corner.panel, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
        .onAppear {
            note = mark.note
            // The cursor waits in the note, as in Books, so typing adds to it instead of reaching the page.
            DispatchQueue.main.async { editing = true }
        }
        .onExitCommand { model.openMark = nil }
    }
}


/// Ask, grown out of a passage's card. The book answers: every answer rests on its words, with their page, and
/// anything from beyond the book is kept apart and labelled. Hints before answers, and he chooses how far: a simple
/// case, a hint, the explanation. Or he says what he understood and is told what he has right and what he missed;
/// those words he can keep as the passage's note.
struct AskCard: View {
    let model: ReaderModel
    let mark: Highlight
    /// The height there is beside the words: the exchange scrolls inside what's left after the passage and composer.
    var room: CGFloat = 480
    @State private var text = ""
    @State private var wider: Set<UUID> = []
    @FocusState private var typing: Bool

    private var turns: [AskTurn] { model.talks[mark.id] ?? [] }
    private var busy: Bool { model.thinking == mark.id }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Corner.panel, style: .continuous) }

    /// The passage stays pinned at the top and the composer at the bottom, as a conversation in Messages does; the
    /// exchange scrolls between them and softens under each edge instead of being cut off by a line.
    var body: some View {
        VStack(spacing: 0) {
        passage
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if turns.isEmpty { starters }
                    ForEach(turns) { t in
                        turn(t, last: t.id == turns.last?.id).padding(.top, t.id == turns.first?.id ? 2 : 18).id(t.id)
                            .transition(.opacity.combined(with: .offset(y: 6)))
                    }
                }
                // Clear of the fade at the foot, or the last line sits half faded.
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
            // The words soften as they pass under the passage and the field, instead of stopping at a line.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
                }
            }
            .frame(maxHeight: max(110, min(400, room - 130)))
            .fixedSize(horizontal: false, vertical: true)
            // Back to an earlier conversation, it opens at the last question, where he left off.
            .onAppear { if let last = turns.last?.id { proxy.scrollTo(last, anchor: .top) } }
            .onChange(of: turns) {
                // Each new question settles at the top, with its answer arriving under it.
                // After this layout pass, so the scroll knows how tall the exchange has become.
                let last = turns.last?.id
                DispatchQueue.main.async { withAnimation(.spring(duration: 0.4, bounce: 0)) { proxy.scrollTo(last, anchor: .top) } }
            }
        }
        composer
        }
        .background(model.paper.opacity(0.9), in: shape)
        .glassEffect(.regular, in: shape)
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.3), value: turns)
        .onAppear { Task { try? await Task.sleep(for: .milliseconds(120)); typing = true } }
        .onExitCommand { model.openMark = nil }
    }

    private var passage: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(mark.meaning.color).frame(width: 3)
            Text(mark.text).font(.system(size: 14, design: model.settings.serif ? .serif : .default)).foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Before any question: how far to go, from least help to most.
    private var starters: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach([Depth.simpler, .hint, .explain], id: \.self) { d in
                Row { model.ask(d, d.asked) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        Text(d.asked).font(.system(size: 13.5))
                    }
                }
            }
        }
        .padding(.horizontal, -8)
    }

    @ViewBuilder private func turn(_ t: AskTurn, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t.question)
                .font(.system(size: 13.5)).lineSpacing(2)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Corner.panel - 8, style: .continuous))
                .frame(maxWidth: 300, alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if t.failed && !ModelConfig.hasKey {
                SettingsButton { Text("Add a key in Settings to ask the book.") }
                    .buttonStyle(.link).font(.system(size: 13)).padding(.top, 10)
            } else if t.failed, let why = t.why {
                VStack(alignment: .leading, spacing: 4) {
                    Text(why).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    SettingsButton { Text("Open Settings") }.buttonStyle(.link).font(.system(size: 13))
                }
                .padding(.top, 10)
            } else if t.failed {
                HStack(spacing: 8) {
                    Text(t.trouble ?? "Couldn\u{2019}t answer this from the book just now.").foregroundStyle(.secondary)
                    if last, !busy {
                        Button("Try Again") { model.ask(t.depth, t.question) }.buttonStyle(.coralLink).fontWeight(.medium)
                    }
                }
                .font(.system(size: 13)).padding(.top, 10)
            } else if t.answer.isEmpty {
                Text("Reading the section\u{2026}")
                    .font(.system(size: 12)).foregroundStyle(.tertiary).modifier(Shimmer()).padding(.top, 10)
            } else {
                Text(answer(t))
                    .font(.system(size: 15.5, design: .serif)).lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Rising())
                    .padding(.top, 10)
                // Where it stands in the book: a page for each of the book's words it rests on.
                HStack(spacing: 12) {
                    // One link per page: two quotes from the same page go to the first.
                    ForEach(t.cites.filter { c in t.cites.first { $0.page == c.page && $0.chapter == c.chapter } == c }, id: \.self) { c in
                        Button { model.go(c) } label: {
                            // Words from an earlier chapter say which: that's where he read them.
                            let where_ = [c.chapter, c.page.map { "Page \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
                            Text(where_.isEmpty ? "In the Book" : where_)
                                .font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.coralLink).help(c.quote)
                    }
                }
                .padding(.top, 6)
                // Where the book takes the question up later: a pointer, never a preview.
                if let a = t.ahead {
                    Button { model.go(a) } label: {
                        Label("Comes back in \(a.chapter)\(a.page.map { ", page \($0)" } ?? "")", systemImage: "arrow.turn.down.right")
                            .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("The book returns to this later. Ask won\u{2019}t say what it says there.")
                    .padding(.top, 4)
                }
                if !t.beyond.isEmpty, t.depth == .deeper || wider.contains(t.id) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Beyond the book \u{00B7} general knowledge").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        Text(t.beyond).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Corner.panel - 8, style: .continuous))
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                }
                if let idea = t.show { offer(idea).padding(.top, 8) }
                if last, !busy { actions(t).padding(.top, t.show == nil ? 10 : 2) }
            }
        }
    }

    /// An idea in the answer that's easier to see: drawn only when he takes it up, and opened if it already was.
    private func offer(_ idea: String) -> some View {
        let drawing = model.isDrawing(idea, on: mark)
        return Row { model.showMe(mark, idea: idea) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "play.circle").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.coral)
                Text(drawing ? "Drawing \(idea)" : "Show me \(idea)").font(.system(size: 13.5))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(drawing)
        .opacity(drawing ? 0.5 : 1)
        .padding(.horizontal, -8)
    }

    private func actions(_ t: AskTurn) -> some View {
        HStack(spacing: 2) {
            // A case or a hint leaves the passage itself unexplained, so that is offered beside going under it.
            if [.simpler, .hint].contains(t.depth) {
                Chip(title: "Explain It", symbol: "text.alignleft") { model.ask(.explain, Depth.explain.asked) }
            }
            Chip(title: "Go Deeper", symbol: "arrow.down") { model.ask(.deeper, Depth.deeper.asked) }
            // Asked to go deeper, what the book leaves out is the answer he wants, so it's already open.
            if !t.beyond.isEmpty, t.depth != .deeper {
                Chip(title: "Beyond the Book", symbol: "globe", on: wider.contains(t.id)) {
                    withAnimation(.easeOut(duration: 0.2)) { if wider.contains(t.id) { wider.remove(t.id) } else { wider.insert(t.id) } }
                }
            }
            Spacer(minLength: 0)
            if t.depth == .check {
                let kept = mark.note.contains(t.question)
                Chip(title: kept ? "In Your Note" : "Keep as Note", symbol: kept ? "bookmark.fill" : "bookmark", on: kept) {
                    if !kept { model.keep(t.question) }
                }
                .help(kept ? "Your words are in this passage\u{2019}s note" : "Add your words to this passage\u{2019}s note")
            }
        }
        .padding(.horizontal, -9)
    }

    /// The answer with the book's words lit where it quotes them, in Key Idea yellow, as the page does: whatever it
    /// puts in quotation marks that one of its checked quotes covers, whole or in part.
    private func answer(_ t: AskTurn) -> AttributedString {
        var a = AttributedString(t.answer)
        let book = t.cites.map { Grounding.normalize($0.quote) }
        for m in t.answer.matches(of: /\u{201C}([^\u{201D}]{6,})\u{201D}/) {
            let inner = String(m.1)
            let key = Grounding.normalize(inner).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!? "))
            guard book.contains(where: { $0.contains(key) }), let r = a.range(of: inner) else { continue }
            a[r].backgroundColor = Meaning.key.color.opacity(0.38)
        }
        return a
    }

    /// A field set into the card's foot, a soft fill rather than a box or a rule above it. The send disc is always
    /// there, muted until there are words to send.
    private var composer: some View {
        // One question at a time, whichever passage it's about: it lights again once the answer is in.
        let ready = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.thinking == nil
        return HStack(alignment: .bottom, spacing: 10) {
            TextField(!turns.isEmpty ? "Ask, or say it in your own words" : mark.figure == nil ? "Ask about this passage" : "Ask about this figure", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14.5)).lineLimit(1...4)
                .focused($typing)
                .onSubmit(send)
                .padding(.vertical, 5)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(ready ? 1 : 0.9))
                    .frame(width: 28, height: 28)
                    .background(ready ? AnyShapeStyle(Color.coralFill) : AnyShapeStyle(.gray.opacity(0.32)), in: Circle())
            }
            .buttonStyle(Pressed())
            .help("Ask")
            .animation(.easeOut(duration: 0.15), value: ready)
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        // Concentric with the card: its 22pt corner less the 8pt it sits in.
        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: Corner.panel - 8, style: .continuous))
        .padding(8)
    }

    private func send() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Words that couldn't be sent stay in the field.
        if model.ask(.question, words) { text = "" }
    }
}

/// A row of the card that lights on hover, as a menu's rows do.
private struct Row<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var over = false

    var body: some View {
        Button(action: action) {
            label.padding(.horizontal, 8).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(over ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: Corner.row, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(Pressed(scale: 0.98))
        .onHover { over = $0 }
    }
}

/// A quiet action under an answer: grey until hovered or on.
private struct Chip: View {
    let title: String
    let symbol: String
    var on = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Label { Text(title) } icon: { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(on || over ? .primary : .secondary)
                .padding(.horizontal, 9).frame(height: 28)
                .background(on || over ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(Pressed(scale: 0.97))
        .animation(.easeOut(duration: 0.18), value: on)
        .onHover { over = $0 }
    }
}

/// A note opened in place: its words in the book's type, the marker in link blue, and a quiet way to the notes.
struct FootnoteCard: View {
    let model: ReaderModel
    let note: Footnote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                (Text(note.marker).foregroundStyle(Color.coral).fontWeight(.medium) + Text("  ") + Text(note.text))
                    .font(.system(size: 14, design: .serif))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 240)
            .fixedSize(horizontal: false, vertical: true)
            if note.spine != nil {
                HStack {
                    Spacer()
                    Button("Go to Note") { model.goTo(note) }
                        .buttonStyle(.coralLink).font(.system(size: 12))
                        .focusEffectDisabled()
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
        .frame(width: 320)
    }
}

/// What floats over the page: the selection capsule and a highlight's card, in the page's own coordinates.
struct PageLayer: View {
    let model: ReaderModel
    let hits: HitFrames

    var body: some View {
        GeometryReader { g in layer(g.size) }
            .coordinateSpace(.named("layer"))
            // Hosted by AppKit, so it doesn't inherit the reader's color scheme; it takes the reader's own.
            .environment(\.colorScheme, model.dark ? .dark : .light)
            .animation(.smooth(duration: 0.22), value: model.openMark)
            .animation(.smooth(duration: 0.24), value: model.asking)
    }

    @ViewBuilder func layer(_ size: CGSize) -> some View {
        if let s = model.selection {
            // Above the words unless that would put it in the title bar, as over a PDF page's first line.
            let h = SelectionCapsule.height, above = s.rect.minY - 8 - h > PageArea.bar
            // It grows a little out of the words (above them or below) and fades in; it leaves with a plain fade.
            // Kept barely there, as it shows on every selection. A new selection is a new capsule, not a slide; words
            // growing or shrinking under the arrow keys keep the one they have.
            SelectionCapsule(model: model, selection: s)
                .hitFrame(hits, "capsule")
                // The glass arrives as a material: growing out of the words, coming into focus as it does.
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.92, anchor: above ? .bottom : .top).combined(with: .opacity)
                        .combined(with: .modifier(active: Blurred(radius: 4), identity: Blurred(radius: 0)))
                        .animation(.spring(duration: 0.22, bounce: 0)),
                    removal: .scale(scale: 0.97, anchor: above ? .bottom : .top).combined(with: .opacity)
                        .animation(.easeOut(duration: 0.1))))
                .id(PageSelectionKey(s))
                // Kept inside the layer: past its edge it would still draw, but take no clicks. Words that fill the
                // page from top to foot get it over their last line.
                .position(x: clamp(model.capsuleX, 150, size.width - 150),
                          y: above ? s.rect.minY - 8 - h / 2 : min(s.rect.maxY + 8 + h / 2, size.height - h / 2 - 4))
        }
        if let ref = model.openMark, let h = model.mark(ref.id) {
            let r = model.markRect
            let w: CGFloat = model.asking ? 400 : 364, need: CGFloat = model.asking ? 320 : 250
            // Below the words when the card fits there, else on whichever side has more room; Ask and the note fit
            // themselves to it.
            // Above, it stops short of the title bar, which would cover its first lines.
            // Words that run from near the top to near the foot, as across two pages of a spread, leave room on
            // neither side: then the card stands at the foot of the page, over the words, rather than past the window.
            let under = size.height - r.maxY - 20, over = r.minY - 20 - PageArea.bar
            let fits = under >= need || over >= need
            let below = fits && (under >= need || under >= over)
            let room = fits ? (below ? under : over) : size.height - PageArea.bar - 20
            Group {
                if model.asking { AskCard(model: model, mark: h, room: room) } else { NoteCard(model: model, mark: h, room: room) }
            }
                .frame(width: w)
                .fixedSize(horizontal: false, vertical: true)
                .hitFrame(hits, "card")
                .id(h.id)
                .offset(x: clamp(r.midX, w / 2, size.width - w / 2) - w / 2,
                        y: below ? r.maxY + 10 : fits ? -(size.height - r.minY + 10) : -10)
                .frame(width: size.width, height: size.height, alignment: below ? .topLeading : .bottomLeading)
                .transition(.scale(scale: 0.96, anchor: below ? .top : .bottom).combined(with: .opacity))
        }
        // A note is a system popover pointing at its marker, as in Books: it grows from the marker, flips above
        // when there's no room below, and closes on Esc or a click anywhere else.
        let r = model.footnoteRect
        Color.clear
            .frame(width: max(r.width, 1), height: max(r.height, 1))
            .popover(isPresented: Binding(get: { model.footnote != nil }, set: { if !$0 { model.footnote = nil } }),
                     arrowEdge: .bottom) {
                if let note = model.footnote { FootnoteCard(model: model, note: note) }
            }
            .allowsHitTesting(false)
            .position(x: r.midX, y: r.midY)
        if let a = model.noteArrival {
            NoteArrivalMark(arrival: a).id(a.id)
        }
        // Show Me marks in a PDF page's margin, out of the way while a swipe slides pictures of the pages.
        if !model.sliding {
            ForEach(model.showMarks) { m in
                ShowMeMark(mark: m, paper: model.paper) { model.openShowMe(m.id) }
                    .hitFrame(hits, "show \(m.id)")
                    .position(m.at)
                    .transition(.scale(scale: 0.5).combined(with: .opacity).animation(.spring(duration: 0.32, bounce: 0.2)))
            }
        }
        if let f = model.figure {
            FigureZoom(model: model, figure: f, size: size)
                .hitFrame(hits, "figure")
                .id(f.id)
        }
    }


    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// A note's mark growing into a PDF page's margin with the note's first letter, drawn as the page paints it
/// (`MarkAnnotation.paint`).
private struct NoteArrivalMark: View {
    let arrival: ReaderModel.NoteArrival
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let w = arrival.rect.width
        Circle().fill(arrival.color)
            .overlay { RoundedRectangle(cornerRadius: w * 0.1).fill(.white).frame(width: w * 0.32, height: w * 0.32) }
            .frame(width: w, height: w)
            .scaleEffect(here || reduce ? 1 : 0.6)
            .opacity(here ? 1 : 0)
            .position(x: arrival.rect.midX, y: arrival.rect.midY)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)) { here = true } }
    }
}

/// Which words a capsule belongs to, by where they start, so a selection somewhere else brings a new capsule.
struct PageSelectionKey: Hashable {
    let spine: Int?, start: Int
    init(_ s: PageSelection) { spine = s.spine; start = s.start }
}

/// Frames of the floating controls, so the layer above the web view takes clicks only on them.
final class HitFrames {
    var frames: [String: CGRect] = [:]
}

extension View {
    func hitFrame(_ hits: HitFrames, _ key: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("layer")) } action: { hits.frames[key] = $0 }
            .onDisappear { hits.frames[key] = nil }
    }
}

/// A figure opened large: it grows out of its own place on the page over a quiet wash of the page colour,
/// with its caption under it, and shrinks back to the same place on a click, Esc or a page turn.
struct FigureZoom: View {
    let model: ReaderModel
    let figure: Figure
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Centred with room for the caption, at twice the image's own size or as large as the window allows if that is
    /// less. A figure sharp at any size that is a thumbnail's size on the page or more (100 points across) fills the
    /// window; one of 40 points or less, an icon, still opens at twice its size, and one between opens part of the
    /// way from that to the window, so figures of like size open alike.
    private var target: CGRect {
        let w = max(figure.image.size.width, 1), h = max(figure.image.size.height, 1)
        let captionRoom: CGFloat = figure.caption.isEmpty ? 0 : 64
        let fit = min((size.width - 96) / w, (size.height - 96 - captionRoom) / h)
        let reasonable = figure.scalable ? min(max((max(w, h) - 40) / 60, 0), 1) : 0
        let scale = fit > 2 ? 2 + (fit - 2) * reasonable : fit
        let fw = w * scale, fh = h * scale
        return CGRect(x: (size.width - fw) / 2, y: (size.height - fh - captionRoom) / 2, width: fw, height: fh)
    }

    var body: some View {
        let open = model.figureOpen
        let r = open || reduceMotion ? target : figure.from
        let captionWidth = min(size.width - 96, max(target.width, 360))
        ZStack(alignment: .topLeading) {
            Rectangle().fill(model.paper)
                .opacity(open ? 1 : 0)
            Image(nsImage: figure.image)
                .resizable().interpolation(.high)
                .frame(width: r.width, height: r.height)
                .shadow(color: .black.opacity(open ? 0.1 : 0), radius: 24, y: 10)
                .offset(x: r.minX, y: r.minY)
                .opacity(reduceMotion && !open ? 0 : 1)
            if !figure.caption.isEmpty {
                Text(figure.caption)
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(3)
                    .frame(width: captionWidth)
                    .offset(x: (size.width - captionWidth) / 2, y: target.maxY + 16)
                    .opacity(open ? 1 : 0)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { model.closeFigure() }
        .onAppear { withAnimation(.spring(duration: 0.36, bounce: 0)) { model.figureOpen = true } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(figure.caption.isEmpty ? "Figure" : figure.caption)
        .accessibilityAddTraits(.isImage)
    }
}
