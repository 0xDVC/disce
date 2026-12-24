import SwiftUI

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
