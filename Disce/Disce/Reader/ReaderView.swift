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
