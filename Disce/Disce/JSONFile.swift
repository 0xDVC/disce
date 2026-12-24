import Foundation

/// What Disce keeps as one JSON file. A file that's missing or can't be read counts as nothing saved.
nonisolated enum JSONFile {
    static func load<Value: Decodable>(_ url: URL) -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    /// Written whole or not at all, so quitting part way never leaves half a file.
    static func save(_ value: some Encodable, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
