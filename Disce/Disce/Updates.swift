import Combine
import Sparkle
import SwiftUI

/// Test builds reach testers through their own feed, named by the link in their invite. On first launch the library
/// asks for that link once, in a card that leaves the shelf usable, or offers it with one button when the tester page
/// opened Disce; Disce › Check for Updates… asks again until it has one. With the feed kept, Sparkle checks it
/// once an hour while it runs. A build an hourly check finds waits in a card at the foot of the library instead of a window
/// in front of the reader, and Update there, or Check for Updates…, shows its notes and installs it. In a build without the
/// update key (a developer's own), Disce never asks or checks, so it can't offer an update it couldn't verify.
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = Updates()
    private nonisolated static let feedKey = "UpdateFeed"
    private static let askedKey = "UpdateFeedAsked"

    private(set) var controller: SPUStandardUpdaterController!
    @Published private(set) var canCheck = false
    /// The library's invite card is up.
    @Published var asking = false
    /// An invite link that arrived by opening a `disce://invite?link=…` link from the tester's page: the card offers
    /// it with one button instead of a field to paste into. Never turned on unasked, since any page can open the link.
    @Published private(set) var offered: String?
    /// A new build the hourly check found, such as "Disce v0.5~preview.12+273", until he updates or sets it aside.
    @Published private(set) var waiting: String?

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        guard Self.signed else { return }
        if Self.feed != nil { start() } else if !UserDefaults.standard.bool(forKey: Self.askedKey) { asking = true }
    }

    static var signed: Bool {
        !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
    }

    /// The feed his invite gave, kept once the server knew it.
    static var feed: String? { UserDefaults.standard.string(forKey: feedKey) }
    var hasFeed: Bool { Self.feed != nil }

    private func start() {
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    /// Check for Updates…: look now, or, with no feed yet, ask for the invite.
    func check() {
        if Self.feed == nil { asking = true } else { controller.checkForUpdates(nil) }
    }

    /// Asked once on launch: closing the card, either way, means not asking on launch again.
    func asked() {
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        asking = false
        offered = nil
    }

    /// The tester page's \u{201C}Open in Disce\u{201D}: `disce://invite?link=<their page>`. The library comes forward with
    /// the invite in its card.
    func offer(_ url: URL) {
        guard Self.signed, url.host == "invite",
              let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "link" })?.value,
              Self.feed(from: link) != nil else { return }
        offered = link
        asking = true
        NSApp.activate()
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("library") == true }?.makeKeyAndOrderFront(nil)
    }

    enum LinkError: LocalizedError {
        case notInvite, unknown, offline
        var errorDescription: String? {
            switch self {
            case .notInvite: "That isn\u{2019}t an invite link. It looks like https://\u{2026}/t/\u{2026}"
            case .unknown: "That invite doesn\u{2019}t work any more. Ask for a new one."
            case .offline: "Disce can\u{2019}t reach the update server. Check your connection and try again."
            }
        }
    }

    /// An invite is a tester's page, `https://…/t/<key>`: their feed sits under it. Any link under the page will do,
    /// such as a download link, and so does the feed itself.
    nonisolated static func feed(from link: String) -> URL? {
        guard var parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https" || (parts.scheme == "http" && parts.host == "localhost"), parts.host != nil else { return nil }
        let path = parts.path.split(separator: "/")
        guard let t = path.firstIndex(of: "t"), t + 1 < path.count else { return nil }
        parts.path = "/" + (path[...(t + 1)] + ["appcast.xml"]).joined(separator: "/")
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// Keep the invite's feed once the server knows it, then look in the background: Sparkle speaks up only when
    /// there's a newer build.
    func turnOn(_ link: String) async throws {
        guard Self.signed, let feed = Self.feed(from: link) else { throw LinkError.notInvite }
        let response: URLResponse
        do { (_, response) = try await URLSession.shared.data(from: feed) } catch { throw LinkError.offline }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LinkError.unknown }
        let first = Self.feed == nil
        UserDefaults.standard.set(feed.absoluteString, forKey: Self.feedKey)
        if first { start() }
        controller.updater.checkForUpdatesInBackground()
    }

    /// Update on the card: Sparkle's window, with the build's notes and Install Update.
    func install() { controller.checkForUpdates(nil) }
    /// Later on the card: it goes until Disce next opens and finds the build again.
    func later() { waiting = nil }

    // Gentle reminders: Sparkle leaves a build its hourly check found to the library's card, and keeps its own window
    // for when he asks.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        // A preview goes by its build too, as in v0.5~preview.12+273; a release is plain v0.5.
        let version = update.displayVersionString
        waiting = "Disce v\(version)" + (version.contains("~") ? "+\(update.versionString)" : "")
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) { waiting = nil }

    func standardUserDriverWillFinishUpdateSession() { waiting = nil }

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: Self.feedKey)
    }
}

/// Disce menu: Check for Updates…, under About Disce.
struct CheckForUpdatesCommand: View {
    @ObservedObject private var updates = Updates.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Updates\u{2026}") {
            // The invite card stands in the library, so bring it forward first.
            if !updates.hasFeed { openWindow(id: "library") }
            updates.check()
        }
            // With a feed, it waits while Sparkle is already looking.
            .disabled(!Updates.signed || (updates.hasFeed && !updates.canCheck))
    }
}
