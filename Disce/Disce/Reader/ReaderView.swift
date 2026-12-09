import SwiftUI

/// One book's window: the Contents sidebar (system Liquid Glass, inset, holding the window controls) and the page.
struct ReaderView: View {
    @Bindable var model: ReaderModel
    @State private var showType = false
    @State private var pane: SidebarPane = .contents
    @State private var columns: NavigationSplitViewVisibility = .all
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var active

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(model: model, pane: $pane)
                // The system's plain toggle gives way to the view button below, which also holds the layouts.
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 380)
        } detail: {
            PageArea(model: model)
                .scaleEffect(model.receded ? 0.96 : 1)
                .blur(radius: model.receded ? 8 : 0)
                .navigationTitle(model.chapterTitle)
                .quietTitle(Text(model.chapterTitle))
                // Practice takes over the page, not the window: the Contents sidebar stays live beside it, and
                // choosing anything there gives the page back at that place.
                .overlay {
                    if model.practicing { PracticeSpace(model: model).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.2), value: model.practicing)
                .toolbar {
                    // As in Books: one button for the sidebar, and beside it a chevron for how the book is shown.
                    ToolbarItem(placement: .navigation) { viewButton }
                    // The toolbar holds only what reading needs right now. Library lives in the Window menu
                    // (⇧⌘L) and the sidebar's views in the View menu (⌥⌘1–2). Back appears only after a jump,
                    // as Books does it, and leaves again once you're back.
                    if model.back != nil && !model.practicing {
                        ToolbarItem(placement: .navigation) {
                            Button { model.goBack() } label: { Image(systemName: "chevron.backward") }
                                .help(model.backLabel.map { "Back to Page \($0)" } ?? "Back")
                                .accessibilityLabel(model.backLabel.map { "Back to Page \($0)" } ?? "Back")
                        }
                    }
                    // With the title drawn over the page, the page's own controls keep to the right edge.
                    ToolbarSpacer(.flexible)
                    // The ribbon, as in Books: an outline until this page is marked, then red.
                    if !model.practicing { ToolbarItem(placement: .primaryAction) {
                        let marked = model.currentBookmark != nil
                        Button { model.toggleBookmark() } label: {
                            Image(systemName: marked ? "bookmark.fill" : "bookmark")
                                .foregroundStyle(marked ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .help(marked ? "Remove Bookmark" : "Add Bookmark")
                        .accessibilityLabel(marked ? "Remove Bookmark" : "Add Bookmark")
                    } }
                    if !model.practicing { ToolbarItem(placement: .primaryAction) {
                        Button { showType.toggle() } label: {
                            Text("A").font(.system(size: 11, weight: .semibold)) + Text("A").font(.system(size: 16, weight: .semibold))
                        }
                        .help("Page and Type")
                        .popover(isPresented: $showType, arrowEdge: .bottom) { TypePopover(settings: $model.settings) }
                    } }
                }
        }
        .background(model.settings.theme.background)
        // At a chapter's end the check takes over the whole window, sidebar and all.
        .overlay {
            if let check = model.check { ChapterCheckView(model: model, check: check).id(check.id) }
        }
        // The window buttons live in the open sidebar, so they stay while it's open and fade with it closed.
        .boundless(pinned: columns != .detailOnly && model.check == nil, away: model.check != nil)
        .preferredColorScheme(model.settings.theme == .night ? .dark : .light)
        .focusedSceneValue(\.reader, model)
        // ⌘F opens the sidebar if it was hidden, since that is where search lives.
        .onChange(of: model.searchRequest) { columns = .all }
        .onAppear { Library.shared.opener = { openWindow(value: $0) } }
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

    private var showingResults: Bool { model.searching && !model.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    if showingResults {
                        results
                    } else {
                    // Clicking the highlighter crossfades the lists; the View menu's ⌥⌘1–2 switch at once.
                    VStack(alignment: .leading, spacing: 0) {
                    switch pane {
                    case .contents:
                        ForEach(model.contents) { e in
                            ContentsRow(entry: e, indent: model.indents[e.id] ?? 0, current: e.id == model.currentEntry)
                                .id(e.id)
                                .onTapGesture { model.go(entry: e.id) }
                        }
                    case .marks:
                        if model.marks.isEmpty && model.bookmarks.isEmpty {
                            ContentUnavailableView("No Highlights or Bookmarks", systemImage: "highlighter",
                                                   description: Text("Select words and pick a colour, or press \u{2318}D to mark a page."))
                                .padding(.top, 40)
                        }
                        // Bookmarks first, in reading order: a red ribbon where a highlight has its colour bar.
                        ForEach(model.bookmarks) { b in
                            BookmarkRow(bookmark: b, current: b.id == model.currentBookmark?.id)
                                .onTapGesture { model.go(bookmark: b) }
                                .contextMenu { Button("Remove Bookmark", role: .destructive) { model.removeBookmark(b.id) } }
                        }
                        if !model.bookmarks.isEmpty && !model.marks.isEmpty { Color.clear.frame(height: 10) }
                        ForEach(model.marks) { h in MarkRow(mark: h, lost: model.lost.contains(h.id)).onTapGesture { model.go(mark: h) } }
                    }
                    }
                    .id(pane)
                    .transition(.opacity)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .contentMargins(.bottom, 44, for: .scrollContent)
            // The list fades out just above the two symbols at the foot, so no text ever sits under them.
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
            .onAppear { if let c = model.currentEntry { proxy.scrollTo(c, anchor: .center) } }
            // Each view opens at its own top (Contents at the current chapter), not at the last list's scroll position.
            .onChange(of: pane) {
                if pane == .contents, let c = model.currentEntry { proxy.scrollTo(c, anchor: .center) } else { proxy.scrollTo("top", anchor: .top) }
            }
            .onChange(of: model.currentHit) { if let h = model.currentHit { proxy.scrollTo("hit\(h)") } }
            .safeAreaInset(edge: .top, spacing: 0) { if model.searching { field } }
        }
        .focusedSceneValue(\.sidebarPane, $pane)
        .onChange(of: model.searchRequest) { findFocused = true }
    }

    /// Search lives at the top of the sidebar only while you're searching: a quiet filled capsule, no border.
    /// Return goes to the next match, Esc closes it; leaving it empty and clicking away closes it too.
    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField("Search in Book", text: $model.query)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($findFocused)
                .onSubmit { model.nextHit(1) }
                .onExitCommand { model.endSearch() }
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.fill.tertiary, in: Capsule())
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .onAppear { findFocused = true }
        .onChange(of: findFocused) { if !findFocused && model.query.isEmpty { model.endSearch() } }
    }

    /// Matches in reading order, under the chapter they're in; the words you typed are set in bold.
    @ViewBuilder private var results: some View {
        if let j = model.pageJump {
            HitShell(current: false) {
                Label("Go to Page \(j.label)", systemImage: "arrow.turn.down.right").font(.system(size: 13, weight: .medium))
            }
            .onTapGesture { model.go(jump: j) }
        }
        if model.hits.isEmpty && model.pageJump == nil && model.searched == model.query.trimmingCharacters(in: .whitespaces) {
            ContentUnavailableView.search(text: model.query).padding(.top, 40)
        }
        if let c = model.correction, !model.hits.isEmpty {
            Text("Showing results for \(Text(c).foregroundStyle(.primary).fontWeight(.medium))")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 6)
        }
        // Each row knows up front whether it opens a chapter, so a row never reads a list that has since changed.
        let hits = model.hits
        let rows = hits.indices.map { i in (hit: hits[i], first: i == 0, opens: i == 0 || hits[i - 1].chapter != hits[i].chapter) }
        ForEach(rows, id: \.hit.id) { row in
            let h = row.hit
            if row.opens {
                Text(h.chapter)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.top, row.first && model.pageJump == nil ? 4 : 14).padding(.bottom, 2)
            }
            HitShell(current: model.currentHit == h.id) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    h.snippet.reduce(Text(verbatim: "")) { t, r in
                        t + (r.bold ? Text(r.text).fontWeight(.semibold) : Text(r.text).foregroundStyle(.secondary))
                    }
                        .font(.system(size: 13)).lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let p = h.page {
                        Text(p).font(.system(size: 12)).monospacedDigit().foregroundStyle(.primary.opacity(0.42)).padding(.leading, 10)
                    }
                }
            }
            .id("hit\(h.id)")
            .onTapGesture { model.go(hit: h) }
        }
    }
}

/// A result row: the same 10pt-radius grey selection and hover as a contents row.
private struct HitShell<Content: View>: View {
    let current: Bool
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        content
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(current ? 0.1 : hover ? 0.045 : 0)))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .accessibilityAddTraits(.isButton)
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
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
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
    @Entry var reader: ReaderModel?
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

    var body: some View {
        Button("Contents") { pane?.wrappedValue = .contents }
            .keyboardShortcut("1", modifiers: [.command, .option]).disabled(pane == nil)
        Button("Highlights & Bookmarks") { pane?.wrappedValue = .marks }
            .keyboardShortcut("2", modifiers: [.command, .option]).disabled(pane == nil)
        Divider()
        BookmarkCommand()
        Divider()
    }
}


/// A contents row, after Books: one size, depth shown by indent and weight. The chapter number shares its title's
/// weight so they read as one phrase; wrapped lines hang under the title; the page sits on the first line.
struct ContentsRow: View {
    let entry: ContentsEntry
    let indent: CGFloat
    let current: Bool
    @State private var hover = false

    private var heading: Bool { entry.number != nil || (entry.hasChildren && !entry.detected) }
    private var weight: Font.Weight { heading ? .semibold : (entry.depth == 0 ? .medium : .regular) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let n = entry.number {
                Text(n).monospacedDigit().frame(width: 22, alignment: .leading)
            }
            Text(entry.title)
                .foregroundStyle(entry.depth > 0 && !heading && !current ? AnyShapeStyle(.primary.opacity(0.8)) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .frame(minHeight: 32)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.primary.opacity(current ? 0.1 : hover ? 0.045 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityAddTraits(.isButton)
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
            .keyboardShortcut("d").disabled(model == nil)
        Button("Check This Chapter") { model?.checkChapter() }
            .keyboardShortcut("p", modifiers: [.command, .option]).disabled(model == nil || model?.check != nil || model?.practicing == true)
    }
}

/// A bookmark in the list: its ribbon, the chapter it's in, and its page in the same right column as Contents.
struct BookmarkRow: View {
    let bookmark: Bookmark
    let current: Bool
    @State private var hover = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "bookmark.fill").font(.system(size: 11)).foregroundStyle(.red)
            Text(bookmark.chapter).font(.system(size: 13)).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let p = bookmark.page {
                Text(p).font(.system(size: 12)).monospacedDigit().foregroundStyle(.primary.opacity(0.42))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(current ? 0.1 : hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityAddTraits(.isButton)
    }
}

struct MarkRow: View {
    let mark: Highlight
    /// Its words can't be found in the book any more, so it isn't drawn; it stays listed, faded, with its note.
    var lost = false
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(mark.meaning.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text("\u{201C}\(mark.text)\u{201D}").font(.system(size: 13.5, design: .serif).italic()).lineLimit(2)
                Text(lost ? "Not found in this book" : mark.note.isEmpty ? mark.meaning.name : mark.note)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .opacity(lost ? 0.5 : 1)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

// MARK: - Page

struct PageArea: View {
    @Bindable var model: ReaderModel

    var body: some View {
        GeometryReader { geo in
            let paged = model.settings.layout != .scroll && model.pdf == nil
            let side = paged ? max(40, geo.size.width * 0.085) : 0
            ZStack(alignment: .topLeading) {
                model.settings.theme.background.ignoresSafeArea()
                Group {
                    if model.pdf != nil { PDFPageView(model: model) } else { BookWebView(model: model) }
                }
                .padding(.horizontal, side)
                .padding(.top, paged ? 12 : 0)
                .padding(.bottom, paged ? 36 : 0)

                if paged {
                    turnZone(-1).frame(width: side, height: geo.size.height)
                    turnZone(1).frame(width: side, height: geo.size.height).offset(x: geo.size.width - side)
                }
                if let label = model.pageLabel, paged {
                    Text(label).font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                        .frame(width: geo.size.width).offset(y: geo.size.height - 24)
                }
                if model.removed != nil {
                    HStack(spacing: 10) {
                        Text("Highlight removed").font(.system(size: 13))
                        Button("Undo") { model.undoRemove() }.buttonStyle(.borderless).font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 16).frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .position(x: geo.size.width / 2, y: geo.size.height - 40)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
        }
        .animation(.smooth(duration: 0.2), value: model.removed?.id)
        .animation(.smooth(duration: 0.22), value: model.openMark)
    }

    private func turnZone(_ dir: Int) -> some View {
        Color.clear.contentShape(Rectangle()).onTapGesture { dir > 0 ? model.next() : model.previous() }
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// The glass capsule above selected words: four meanings, then Note and More. Ask joins them with the AI layer.
struct SelectionCapsule: View {
    let model: ReaderModel
    let selection: PageSelection

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Meaning.allCases) { m in
                Button { model.mark(m) } label: {
                    Circle().fill(m.color).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
                        .frame(width: 26, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(m.name).accessibilityLabel(m.name)
            }
            Divider().frame(height: 18).padding(.horizontal, 4)
            Button("Note") { model.mark(.key, openNote: true) }.buttonStyle(.plain).padding(.horizontal, 6)
            MoreMenu(model: model, text: selection.text, rect: selection.rect, remove: nil)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 10)
        .frame(height: 38)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
    }
}

struct MoreMenu: View {
    let model: ReaderModel
    let text: String
    let rect: CGRect
    let remove: (() -> Void)?

    var body: some View {
        Menu {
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
            Image(systemName: "ellipsis").frame(width: 26, height: 30)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More")
    }
}

/// A highlight's card: the passage hanging from its meaning colour, the note under it in the reader's own voice.
/// It saves as you type; there is no Save.
struct NoteCard: View {
    let model: ReaderModel
    let mark: Highlight
    @State private var note = ""
    @FocusState private var editing: Bool
    @Namespace private var swatches

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(mark.meaning.color).frame(width: 3)
                    .animation(.easeOut(duration: 0.16), value: mark.meaning)
                Text(mark.text).font(.system(size: 14, design: .serif).italic()).lineLimit(4)
            }
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(.quaternary).frame(width: 3)
                TextField(mark.meaning.prompt, text: $note, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...6)
                    .focused($editing)
                    .onChange(of: note) { model.setNote(mark.id, note) }
                    .onSubmit { model.openMark = nil }
            }
            HStack(spacing: 6) {
                ForEach(Meaning.allCases) { m in
                    // The ring slides to the meaning picked, as the colour changes on the page beside it.
                    Button { withAnimation(.spring(duration: 0.25, bounce: 0)) { model.recolor(mark.id, m) } } label: {
                        Circle().fill(m.color).frame(width: 14, height: 14)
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
                Spacer()
                MoreMenu(model: model, text: mark.text, rect: model.markRect) { model.remove(mark.id) }
                Button("Done") { model.openMark = nil }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(14)
        // Heavily frosted, so the book's words never ghost through behind the note.
        .background(model.settings.theme.background.opacity(0.9), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 10)
        .onAppear { note = mark.note }
        .onExitCommand { model.openMark = nil }
    }
}


/// A note opened in place: its words in the book's type, the marker in link blue, and a quiet way to the notes.
struct FootnoteCard: View {
    let model: ReaderModel
    let note: Footnote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                (Text(note.marker).foregroundStyle(Color.accentColor).fontWeight(.medium) + Text("  ") + Text(note.text))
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
                        .buttonStyle(.link).font(.system(size: 12))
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
            .animation(.smooth(duration: 0.22), value: model.openMark)
                }

    @ViewBuilder func layer(_ size: CGSize) -> some View {
        if let s = model.selection {
            let above = s.rect.minY > 48
            // It grows a little out of the words (above them or below) and fades in; it leaves with a plain fade.
            // Kept barely there, as it shows on every selection. A new selection is a new capsule, not a slide.
            SelectionCapsule(model: model, selection: s)
                .hitFrame(hits, "capsule")
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.97, anchor: above ? .bottom : .top).combined(with: .opacity)
                        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.14)),
                    removal: .opacity.animation(.easeOut(duration: 0.1))))
                .id(PageSelectionKey(s))
                .position(x: clamp(s.rect.midX, 150, size.width - 150),
                          y: above ? s.rect.minY - 29 : s.rect.maxY + 29)
        }
        if let ref = model.openMark, let h = model.mark(ref.id) {
            let r = model.markRect
            let below = r.maxY + 250 < size.height || r.minY < 250
            NoteCard(model: model, mark: h)
                .frame(width: 340)
                .fixedSize(horizontal: false, vertical: true)
                .hitFrame(hits, "card")
                .id(h.id)
                .offset(x: clamp(r.midX, 170, size.width - 170) - 170,
                        y: below ? r.maxY + 10 : -(size.height - r.minY + 10))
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
        // A figure sits above everything else on the page while it's open.
        if let f = model.figure {
            FigureZoom(model: model, figure: f, size: size)
                .hitFrame(hits, "figure")
                .id(f.id)
        }
    }


    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(max(lo, hi), v)) }
}

/// Which words a capsule belongs to, so a different selection brings a new capsule.
struct PageSelectionKey: Hashable {
    let spine: Int?, start: Int, end: Int
    init(_ s: PageSelection) { spine = s.spine; start = s.start; end = s.end }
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

    /// As large as the window allows, up to twice the image's own size, centred with room for the caption.
    private var target: CGRect {
        let w = max(figure.image.size.width, 1), h = max(figure.image.size.height, 1)
        let captionRoom: CGFloat = figure.caption.isEmpty ? 0 : 64
        let scale = min((size.width - 96) / w, (size.height - 96 - captionRoom) / h, 2)
        let fw = w * scale, fh = h * scale
        return CGRect(x: (size.width - fw) / 2, y: (size.height - fh - captionRoom) / 2, width: fw, height: fh)
    }

    var body: some View {
        let open = model.figureOpen
        let r = open || reduceMotion ? target : figure.from
        let captionWidth = min(size.width - 96, max(target.width, 360))
        ZStack(alignment: .topLeading) {
            Rectangle().fill(model.settings.theme.background)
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
