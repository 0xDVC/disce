import SwiftUI

@main
struct DisceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Library", id: "library") {
            LibraryView()
        }
        .defaultSize(width: 860, height: 600)
        .keyboardShortcut("l", modifiers: [.command, .shift])
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesCommand() }
            CommandGroup(replacing: .appSettings) { SettingsCommand() }
            CommandGroup(replacing: .newItem) { OpenCommand() }
            CommandGroup(replacing: .sidebar) { LayoutCommands(); SidebarPaneCommands(); SidebarToggleCommand() }
            CommandGroup(replacing: .textEditing) { FindCommands() }
            CommandGroup(after: .pasteboard) { HighlightCommands() }
            CommandGroup(after: .windowList) { PracticeCommand() }
        }

        WindowGroup("Book", for: String.self) { $id in
            if let id, let record = Library.shared.record(id) {
                ReaderWindow(record: record)
            } else {
                Gone()
            }
        }
        .defaultSize(width: 1180, height: 800)

        Window("Settings", id: SettingsWindow.id) { SettingsWindow() }
            .windowResizability(.contentSize)
            // Like System Settings: not reopened at launch, and not listed in the Window menu.
            .restorationBehavior(.disabled)
            .commandsRemoved()
    }
}

/// A window macOS restored for a book no longer in the library: it closes, and the library opens in its place.
private struct Gone: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.onAppear { openWindow(id: "library"); dismiss() }
    }
}

/// Finder's Open With and double-click arrive here, and so does a tester page's Open in Disce link.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = Updates.shared
        // Subscribed at launch, so macOS can hand over a crash or a hang from last time.
        _ = Reports.shared
        Reports.shared.flush()
        BookWebView.warmUp()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "disce" { Updates.shared.offer(url) }
        Library.shared.add(urls.filter { $0.isFileURL })
    }
}

struct ReaderWindow: View {
    let record: BookRecord
    @State private var model: ReaderModel?
    @State private var failure: String?

    var body: some View {
        Group {
            if let model {
                ReaderView(model: model)
            } else if let failure {
                ContentUnavailableView("Can\u{2019}t Open Book", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                // Blank paper while the book is read, so the page arrives into the window rather than after a spinner.
                ReaderSettings.saved.theme.background(dark: ReaderSettings.saved.theme == .night || NSApp.effectiveAppearance.isDark)
            }
        }
        // Unanimated: a fade in here also grew the page from nothing to its size, and its words were laid out for a
        // narrow page, blinked out, and laid out again.
        .frame(minWidth: 640, minHeight: 480)
        .task {
            do {
                model = try ReaderModel(record: record)
                Library.shared.markOpened(record.id)
            } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? "The file is damaged."
            }
        }
    }
}

/// Window menu: Practice (⇧⌘P) takes over the book in front, or opens the book read last into it.
struct PracticeCommand: View {
    @FocusedValue(\.reader) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Practice") { [weak model, openWindow] in
            if let model { model.startPractice() } else { Practice.begin { openWindow(value: $0) } }
        }
        .keyboardShortcut("p", modifiers: [.command, .shift])
        .disabled(Library.shared.books.isEmpty)
    }
}
