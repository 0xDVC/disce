import Combine
import Sparkle
import SwiftUI

/// Test builds reach testers through their own feed: the Turn On Updates button on their tester page opens
/// `disce://updates?feed=<their feed>`, Disce keeps the feed, and from then on Sparkle checks it once a day and offers
/// each new build with its notes; Disce › Check for Updates… asks now. Until then, and in a build without the update
/// key (a developer's own), Disce never checks, so it can't offer an update it couldn't verify.
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()
    private static let feedKey = "UpdateFeed"

    private(set) var controller: SPUStandardUpdaterController!
    @Published private(set) var canCheck = false

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        if Self.signed, UserDefaults.standard.string(forKey: Self.feedKey) != nil { start() }
    }

    private static var signed: Bool {
        !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
    }

    private func start() {
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    /// `disce://updates?feed=https://…/appcast.xml`, from a tester's page: keep the feed and look for a build now,
    /// so the tester sees at once that it worked.
    func connect(_ url: URL) {
        guard Self.signed, url.host() == "updates",
              let feed = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "feed" })?.value,
              let feedURL = URL(string: feed),
              feedURL.scheme == "https" || (feedURL.scheme == "http" && feedURL.host() == "localhost") else { return }
        let first = UserDefaults.standard.string(forKey: Self.feedKey) == nil
        UserDefaults.standard.set(feedURL.absoluteString, forKey: Self.feedKey)
        if first { start() }
        controller.checkForUpdates(nil)
    }

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: Self.feedKey)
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
