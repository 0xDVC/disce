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
            CommandGroup(replacing: .newItem) { OpenCommand() }
            SidebarCommands()
            CommandGroup(before: .sidebar) { LayoutCommands(); SidebarPaneCommands() }
            CommandGroup(replacing: .textEditing) { FindCommands() }
        }

        Window("Practice", id: "practice") {
            PracticeView()
        }
        .defaultSize(width: 640, height: 560)
        .keyboardShortcut("p", modifiers: [.command, .shift])

        Settings { PracticeSettings() }

        WindowGroup("Book", for: String.self) { $id in
            if let id, let record = Library.shared.record(id) {
                ReaderWindow(record: record)
            }
        }
        .defaultSize(width: 1180, height: 800)
    }
}

/// Finder's Open With and double-click arrive here.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Library.shared.add(urls)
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
                ProgressView()
            }
        }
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
