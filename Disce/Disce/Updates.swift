import Combine
import Sparkle
import SwiftUI

/// Test builds reach testers through their own feed, named by the link in their invite. On first launch Disce asks
/// for that link once; Disce › Check for Updates… asks again until it has one. With the feed kept, Sparkle checks it
/// once a day and offers each new build with its notes, and Check for Updates… asks now. In a build without the update
/// key (a developer's own), Disce never asks or checks, so it can't offer an update it couldn't verify.
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()
    private nonisolated static let feedKey = "UpdateFeed"
    private static let askedKey = "UpdateFeedAsked"

    private(set) var controller: SPUStandardUpdaterController!
    @Published private(set) var canCheck = false
    /// The invite sheet is up.
    @Published var asking = false

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        guard Self.signed else { return }
        if Self.feed != nil { start() } else if !UserDefaults.standard.bool(forKey: Self.askedKey) { asking = true }
    }

    static var signed: Bool {
        !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
    }

    private static var feed: String? { UserDefaults.standard.string(forKey: feedKey) }
    var hasFeed: Bool { Self.feed != nil }

    private func start() {
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    /// Check for Updates…: look now, or, with no feed yet, ask for the invite.
    func check() {
        if Self.feed == nil { asking = true } else { controller.checkForUpdates(nil) }
    }

    /// Asked once on launch: closing the sheet, either way, means not asking on launch again.
    func asked() { UserDefaults.standard.set(true, forKey: Self.askedKey) }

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

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: Self.feedKey)
    }
}

/// The invite sheet, laid out like a system alert: the app's icon, what it's for in a line, the link, two buttons.
/// The server is asked before the sheet says yes, so a mistyped link is caught here and not a day later.
struct InviteSheet: View {
    @ObservedObject private var updates = Updates.shared
    @State private var link = ""
    @State private var checking = false
    @State private var failure: String?
    @State private var on = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text(on ? "Updates Are On" : "Get Test Builds")
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 12)
            Text(on ? "Disce looks for a new build once a day. Check for Updates\u{2026} in the Disce menu looks now."
                    : "Paste the link from your invite, and Disce will offer each new build as it\u{2019}s ready.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if !on {
                TextField("Invite link", text: $link, prompt: Text(verbatim: "https://\u{2026}/t/\u{2026}"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    // Never disabled while checking: that takes the caret away, and a wrong link should be one retype.
                    .onSubmit(turnOn)
                    .onChange(of: link) { failure = nil }
                    .padding(.top, 16)
                Text(failure ?? " ")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 22, alignment: .top)
                    .padding(.top, 6)
            }
            HStack(spacing: 8) {
                if on {
                    Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button { dismiss() } label: { Text("Not Now").frame(maxWidth: .infinity) }
                        .keyboardShortcut(.cancelAction)
                    Button(action: turnOn) {
                        // The label keeps its width while the spinner stands in, so the buttons don't shift.
                        Text("Turn On").opacity(checking ? 0 : 1)
                            .overlay { if checking { ProgressView().controlSize(.small) } }
                            .frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                }
            }
            .controlSize(.large)
            .padding(.top, on ? 20 : 4)
        }
        .padding(20)
        .frame(width: 300)
        .onDisappear { updates.asked() }
    }

    private func turnOn() {
        guard !checking, !link.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        checking = true
        Task {
            do {
                try await updates.turnOn(link)
                withAnimation(.easeOut(duration: 0.2)) { on = true }
            } catch {
                failure = error.localizedDescription
            }
            checking = false
        }
    }
}

/// Disce menu: Check for Updates…, under About Disce.
struct CheckForUpdatesCommand: View {
    @ObservedObject private var updates = Updates.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Updates\u{2026}") {
            // The invite sheet hangs from the library, so bring it forward first.
            if !updates.hasFeed { openWindow(id: "library") }
            updates.check()
        }
            // With a feed, it waits while Sparkle is already looking.
            .disabled(!Updates.signed || (updates.hasFeed && !updates.canCheck))
    }
}
