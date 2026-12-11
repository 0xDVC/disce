import Combine
import Sparkle
import SwiftUI

/// Sparkle checks the feed once a day and offers each new version with its notes; Disce › Check for Updates… asks
/// now. A build without the update key (a developer's own) never checks, so it can't offer an update it couldn't verify.
final class Updates: ObservableObject {
    static let shared = Updates()

    let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    @Published private(set) var canCheck = false

    private init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        guard !key.isEmpty else { return }
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }
}

/// Disce menu: Check for Updates…, under About Disce.
struct CheckForUpdatesCommand: View {
    @ObservedObject private var updates = Updates.shared

    var body: some View {
        Button("Check for Updates\u{2026}") { updates.controller.checkForUpdates(nil) }
            .disabled(!updates.canCheck)
    }
}
