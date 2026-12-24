// swift-tools-version: 6.2
import PackageDescription

/// Reads books: an EPUB's or a PDF's text, contents, pages, notes and figures, and a full-text index over them.
/// Knows nothing of Disce, and nothing in it touches the network.
let package = Package(
    name: "BookKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BookKit", targets: ["BookKit"])],
    targets: [
        .target(name: "BookKit", swiftSettings: [
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
        ]),
    ]
)
