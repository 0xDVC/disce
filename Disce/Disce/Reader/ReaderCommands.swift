import SwiftUI

extension FocusedValues {
    @Entry var sidebarPane: Binding<SidebarPane>?
    @Entry var sidebarColumns: Binding<NavigationSplitViewVisibility>?
    /// The book in front. Every menu action takes it weakly: SwiftUI keeps the menu's last actions after a window closes,
    /// and one holding the book kept the whole book, a PDF's pages and all, in memory until another book opened.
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
            Toggle(l.label, isOn: Binding(get: { [weak model] in model?.settings.layout == l }, set: { [weak model] in if $0 { model?.settings.layout = l } }))
                .keyboardShortcut(KeyEquivalent(Character(key)), modifiers: .command)
                .disabled(model == nil)
        }
        Divider()
        // As in Books, the type grows and shrinks from the menu wherever focus is, not only with Aa open. A PDF zooms.
        // ⌘= is the same key as ⌘+ without Shift, so both make it bigger.
        Button(model?.pdf != nil ? "Zoom In" : "Bigger") { [weak model] in model?.resize(1) }
            .keyboardShortcut("+", modifiers: .command).disabled(!can(1))
        Button("Bigger") { [weak model] in model?.resize(1) }
            .keyboardShortcut("=", modifiers: .command).disabled(!can(1)).hidden()
        Button(model?.pdf != nil ? "Zoom Out" : "Smaller") { [weak model] in model?.resize(-1) }
            .keyboardShortcut("-", modifiers: .command).disabled(!can(-1))
        Divider()
    }

    private func can(_ d: Int) -> Bool { model?.canResize(d) == true }
}

/// Edit menu: Highlight, a submenu naming each meaning, as Books' names each colour; ⌃⌘H sits on the meaning last
/// given, so it repeats it. Then Add Note (⌃⌘N), for the words selected, as in Books.
struct HighlightCommands: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        // The submenu keeps its content, so the content is given only what it needs, not the book.
        let last = model?.lastMeaning
        let mark: (Meaning) -> Void = { [weak model] m in model?.mark(m) }
        Divider()
        Menu("Highlight") {
            ForEach(Meaning.allCases) { m in
                Button { mark(m) } label: {
                    Label { Text(m.name) } icon: { Image(nsImage: .dot(m, size: 12)) }
                }
                .labelStyle(.titleAndIcon)
                .keyboardShortcut(m == last ? KeyboardShortcut("h", modifiers: [.control, .command]) : nil)
            }
        }
        .disabled(model?.selection == nil)
        Button("Add Note") { [weak model] in model?.mark(model?.lastMeaning ?? .key, openNote: true) }
            .keyboardShortcut("n", modifiers: [.control, .command])
            .disabled(model?.selection == nil)
    }
}

/// Edit menu: Find in Book (⌘F) and stepping through matches (⌘G, ⇧⌘G), in place of the system Find submenu.
struct FindCommands: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        Button("Find in Book\u{2026}") { [weak model] in model?.beginSearch() }.keyboardShortcut("f").disabled(model == nil)
        Button("Find Next") { [weak model] in model?.nextHit(1) }.keyboardShortcut("g").disabled(model?.hits.isEmpty ?? true)
        Button("Find Previous") { [weak model] in model?.nextHit(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(model?.hits.isEmpty ?? true)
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

/// View menu: Back to the page you jumped from (⌘[), then Add or Remove Bookmark (⌘D), each named for what it will do.
struct BookmarkCommand: View {
    @FocusedValue(\.reader) private var model

    var body: some View {
        Button(model?.backName ?? "Back") { [weak model] in model?.goBack() }
            .keyboardShortcut("[").disabled(model?.back == nil)
        Button(model?.currentBookmark != nil ? "Remove Bookmark" : "Add Bookmark") { [weak model] in model?.toggleBookmark() }
            // Practice or what he saved covers the page, as the toolbar's ribbon knows: there's no page to mark.
            .keyboardShortcut("d").disabled(model == nil || model?.covered == true)
    }
}
