import Foundation

/// What he has left in one book, kept in the library's notes folder: a JSON file for each kind.
nonisolated struct BookNotes: Sendable {
    /// Each kind's file, by what follows the book's id in its name.
    enum Kind: String {
        case highlights = "json"
        case bookmarks = "bookmarks.json"
        /// Ask's questions and answers, by highlight.
        case talks = "talks.json"
        /// What he saved for later.
        case holes = "holes.json"
    }

    private let folder: URL
    private let book: String

    init(in folder: URL, book: String) {
        self.folder = folder
        self.book = book
    }

    /// Nil when nothing of the kind has been saved, or its file can't be read.
    func load<Value: Decodable>(_ kind: Kind) -> Value? {
        (try? Data(contentsOf: file(kind))).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    func save(_ value: some Encodable, _ kind: Kind) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(value) { try? data.write(to: file(kind), options: .atomic) }
    }

    private func file(_ kind: Kind) -> URL { folder.appending(path: "\(book).\(kind.rawValue)") }
}
